// NAPI bridge between the ArkTS app and the Concord core (libconcord.so).
//
// Exposes the C ABI of bins/ohos (concord-ohos):
//   concord_start, concord_set_platform_host        (bins/ohos/src/abi.rs)
//   concord_listen, concord_listen_stop             (crates/ffi/src/listen.rs, `listen` feature)
//   concord_adopt_fd                                (crates/ffi/src/abi.rs)
//
// The protect callback registered from ArkTS is invoked from core worker
// threads through a threadsafe function; the worker blocks until the JS thread
// answers (concord's CHost::protect already runs it inside block_in_place).

#include <napi/native_api.h>
#include <hilog/log.h>

#include "protect_gate.h"
#include "fd_sample.h"
#include <atomic>
#include <cerrno>
#include <cstring>
#include <mutex>
#include <string>
#include <sys/stat.h>

#ifdef FLCLASH_HAVE_CONCORD
#include <cstdint>
extern "C" {
char *flclash_profile(const char *);
void flclash_profile_free(char *);
int32_t concord_start(void);
int32_t concord_set_platform_host(const void *host);
int32_t concord_listen(const char *path, const char *token);
void concord_listen_stop(void);
uint64_t concord_adopt_fd(int32_t fd);
}

// Mirrors `ConcordOhosHost` in bins/ohos/src/platform.rs (#[repr(C)]).
struct ConcordOhosHost {
  void *context;
  bool (*protect)(void *context, int32_t fd);
  void (*release)(void *context);
};
#endif

#undef LOG_TAG
#define LOG_TAG "FlClashConcord"
#define LOGI(...) OH_LOG_INFO(LOG_APP, __VA_ARGS__)
#define LOGE(...) OH_LOG_ERROR(LOG_APP, __VA_ARGS__)

namespace {

std::string g_last_error;
napi_threadsafe_function g_protect_tsfn = nullptr;

ProtectGate gate;
std::mutex fdSampleMutex;
FdSample lastFdSample;
bool hasFdSample = false;
#ifdef FLCLASH_HAVE_CONCORD
// Concord's SocketFile::drop unlinks by name. A delayed stop must not
// remove a new process's listener after the same path has been rebound.
std::string listenerPath;
struct stat listenerFile{};
std::mutex protectMutex;
uintptr_t hostGeneration = 0;
napi_env protectEnv = nullptr;

void CallJsProtect(napi_env env, napi_value js_cb, void *, void *data) {
  const auto id = static_cast<uint32_t>(reinterpret_cast<uintptr_t>(data));
  const int fd = gate.Dispatch(id);
  napi_value args[2], global, ret;
  if (fd < 0 || !env || !js_cb ||
      napi_create_int32(env, fd, &args[0]) != napi_ok ||
      napi_create_uint32(env, id, &args[1]) != napi_ok ||
      napi_get_global(env, &global) != napi_ok ||
      napi_call_function(env, global, js_cb, 2, args, &ret) != napi_ok) {
    gate.Finish(id, false);
    if (env) {
      bool pending = false;
      if (napi_is_exception_pending(env, &pending) == napi_ok && pending) {
        napi_get_and_clear_last_exception(env, &ret);
      }
    }
  }
}

bool ProtectThunk(void *generation, int32_t fd) {
  return gate.Run(fd, [generation](uint32_t id) {
    std::lock_guard<std::mutex> lock(protectMutex);
    return g_protect_tsfn && reinterpret_cast<uintptr_t>(generation) == hostGeneration &&
      napi_call_threadsafe_function(g_protect_tsfn, reinterpret_cast<void *>(static_cast<uintptr_t>(id)),
                                    napi_tsfn_nonblocking) == napi_ok;
  });
}

// Detach before cancelling. Never acquire the gate while holding protectMutex.
void DetachProtect(napi_env closing = nullptr) {
  napi_threadsafe_function old;
  {
    std::lock_guard<std::mutex> lock(protectMutex);
    if (closing && closing != protectEnv) return;
    protectEnv = nullptr;
    old = g_protect_tsfn;
    g_protect_tsfn = nullptr;
    ++hostGeneration;
  }
  gate.Cancel();
  if (old) napi_release_threadsafe_function(old, napi_tsfn_release);
}
#endif

napi_value FinishProtect(napi_env env, napi_callback_info info) {
  size_t argc = 2;
  napi_value args[2], undef;
  uint32_t id = 0;
  bool ok = false;
  if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) == napi_ok && argc == 2 &&
      napi_get_value_uint32(env, args[0], &id) == napi_ok) {
    gate.Finish(id, napi_get_value_bool(env, args[1], &ok) == napi_ok && ok);
  }
  napi_get_undefined(env, &undef);
  return undef;
}

// Piggyback on the existing VPN health audit. Never scan on the JS thread
// that acknowledges protect, and do not add a timer that wakes the process.
void MaybeSampleFds(napi_env env) {
  using namespace std::chrono;
  static std::atomic<int64_t> next{0};
  const auto now = duration_cast<seconds>(steady_clock::now().time_since_epoch()).count();
  auto due = next.load();
  if (now < due || !next.compare_exchange_strong(due, now + 300)) return;
  napi_value name;
  if (napi_create_string_utf8(env, "vpnFdSample", NAPI_AUTO_LENGTH, &name) != napi_ok) return;
  auto work = new napi_async_work{};
  auto execute = [](napi_env, void *) {
    auto s = SampleFds();
    {
      std::lock_guard<std::mutex> lock(fdSampleMutex);
      lastFdSample = s;
      hasFdSample = true;
    }
    LOGI("fdSample total=%{public}d sockets=%{public}d stream=%{public}d dgram=%{public}d missed=%{public}d "
         "tcp=%{public}d udp=%{public}d unix=%{public}d netlink=%{public}d other=%{public}d",
         s.total, s.sockets, s.streams, s.datagrams, s.missed,
         s.tcp, s.udp, s.unixs, s.netlink, s.other);
  };
  auto complete = [](napi_env env, napi_status, void *data) {
    auto pending = static_cast<napi_async_work *>(data);
    napi_delete_async_work(env, *pending);
    delete pending;
  };
  if (napi_create_async_work(env, nullptr, name, execute, complete, work, work) != napi_ok) {
    delete work;
  } else if (napi_queue_async_work(env, *work) != napi_ok) {
    complete(env, napi_cancelled, work);
  }
}

napi_value FdSampleValue(napi_env env, napi_callback_info) {
  FdSample s;
  bool ready = false;
  {
    std::lock_guard<std::mutex> lock(fdSampleMutex);
    ready = hasFdSample;
    s = lastFdSample;
    hasFdSample = false;
  }
  napi_value out;
  if (napi_create_array_with_length(env, ready ? 15 : 0, &out) != napi_ok) {
    napi_get_undefined(env, &out);
    return out;
  }
  if (!ready) return out;
  const int values[15] = {
      s.total, s.sockets, s.streams, s.datagrams, s.missed,
      s.tcp, s.udp, s.unixs, s.netlink, s.other,
      s.tcpEstablished, s.tcpCloseWait, s.tcpFinWait, s.tcpTimeWait, s.tcpOther,
  };
  for (int i = 0; i < 15; ++i) {
    napi_value value;
    if (napi_create_int32(env, values[i], &value) == napi_ok) {
      napi_set_element(env, out, static_cast<uint32_t>(i), value);
    }
  }
  return out;
}

napi_value ProtectFailures(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value arg, out;
  bool timeouts = false;
  napi_get_cb_info(env, info, &argc, &arg, nullptr, nullptr);
  if (argc) napi_get_value_bool(env, arg, &timeouts);
  if (!timeouts) MaybeSampleFds(env);
  napi_create_uint32(env, gate.Failures(timeouts), &out);
  return out;
}

std::string TakeString(napi_env env, napi_value value, bool *ok) {
  size_t len = 0;
  *ok = false;
  if (napi_get_value_string_utf8(env, value, nullptr, 0, &len) != napi_ok) {
    return {};
  }
  std::string out(len + 1, '\0');
  size_t copied = 0;
  if (napi_get_value_string_utf8(env, value, out.data(), out.size(), &copied) != napi_ok) {
    return {};
  }
  out.resize(copied);
  *ok = true;
  return out;
}

napi_value MakeInt(napi_env env, int32_t value) {
  napi_value out;
  napi_create_int32(env, value, &out);
  return out;
}

napi_value MakeBool(napi_env env, bool value) {
  napi_value out;
  napi_get_boolean(env, value, &out);
  return out;
}

napi_value MakeString(napi_env env, const std::string &value) {
  napi_value out;
  napi_create_string_utf8(env, value.c_str(), value.size(), &out);
  return out;
}

napi_value StartCore(napi_env env, napi_callback_info) {
#ifdef FLCLASH_HAVE_CONCORD
  int32_t ret = concord_start();
  if (ret != 0) {
    g_last_error = "concord_start() returned -1";
  }
  LOGI("concord_start -> %{public}d", ret);
  return MakeInt(env, ret);
#else
  g_last_error = "libconcord.so was not built into this app (run scripts/build-concord-ohos.sh)";
  return MakeInt(env, -1);
#endif
}

napi_value IsCoreRunning(napi_env env, napi_callback_info) {
#ifdef FLCLASH_HAVE_CONCORD
  // concord_start is idempotent: 0 means the core runs.
  return MakeBool(env, concord_start() == 0);
#else
  return MakeBool(env, false);
#endif
}

struct ProfileJob {
  napi_async_work work{};
  napi_deferred deferred{};
  std::string input;
  std::string output;
};

void ProcessProfile(napi_env, void *data) {
  auto *job = static_cast<ProfileJob *>(data);
#ifdef FLCLASH_HAVE_CONCORD
  char *out = flclash_profile(job->input.c_str());
  if (out) {
    job->output.assign(out);
    flclash_profile_free(out);
  }
#endif
}

void FinishProfile(napi_env env, napi_status status, void *data) {
  auto *job = static_cast<ProfileJob *>(data);
  if (status == napi_ok && !job->output.empty()) {
    napi_resolve_deferred(env, job->deferred, MakeString(env, job->output));
  } else {
    napi_value err;
    napi_create_error(env, nullptr, MakeString(env, "Concord profile host unavailable"), &err);
    napi_reject_deferred(env, job->deferred, err);
  }
  if (job->work) napi_delete_async_work(env, job->work);
  delete job;
}

napi_value Profile(napi_env env, napi_callback_info info) {
  size_t count = 1;
  napi_value arg, promise;
  bool ok = false;
  napi_get_cb_info(env, info, &count, &arg, nullptr, nullptr);
  auto *job = new ProfileJob();
  if (count) job->input = TakeString(env, arg, &ok);
  if (napi_create_promise(env, &job->deferred, &promise) != napi_ok) {
    delete job;
    return nullptr;
  }
  if (!ok || napi_create_async_work(env, nullptr, MakeString(env, "profile"),
        ProcessProfile, FinishProfile, job, &job->work) != napi_ok ||
      napi_queue_async_work(env, job->work) != napi_ok) {
    FinishProfile(env, napi_generic_failure, job);
  }
  return promise;
}

napi_value ListenStart(napi_env env, napi_callback_info info) {
  size_t argc = 2;
  napi_value argv[2] = {nullptr, nullptr};
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  if (argc < 2) {
    g_last_error = "listenStart(path, token) needs two strings";
    return MakeInt(env, -2);
  }
  bool ok1 = false, ok2 = false;
  std::string path = TakeString(env, argv[0], &ok1);
  std::string token = TakeString(env, argv[1], &ok2);
  if (!ok1 || !ok2) {
    g_last_error = "listenStart: arguments must be strings";
    return MakeInt(env, -2);
  }
#ifdef FLCLASH_HAVE_CONCORD
  int32_t ret = concord_listen(path.c_str(), token.c_str());
  if (ret == 0) {
    listenerPath = path;
    if (lstat(path.c_str(), &listenerFile) != 0) listenerFile = {};
  }
  LOGI("concord_listen(%{public}s) -> %{public}d", path.c_str(), ret);
  if (ret != 0) {
    g_last_error = "concord_listen returned " + std::to_string(ret);
  }
  return MakeInt(env, ret);
#else
  g_last_error = "Concord core unavailable";
  return MakeInt(env, -1);
#endif
}

#ifdef FLCLASH_HAVE_CONCORD
bool OwnsListenerPath(bool allowMissing) {
  if (listenerPath.empty()) return false;
  struct stat current{};
  if (lstat(listenerPath.c_str(), &current) != 0) return allowMissing && errno == ENOENT;
  return current.st_dev == listenerFile.st_dev && current.st_ino == listenerFile.st_ino;
}
#endif

napi_value OwnsListener(napi_env env, napi_callback_info) {
#ifdef FLCLASH_HAVE_CONCORD
  return MakeBool(env, OwnsListenerPath(false));
#else
  return MakeBool(env, false);
#endif
}

napi_value ListenStop(napi_env env, napi_callback_info) {
#ifdef FLCLASH_HAVE_CONCORD
  if (OwnsListenerPath(true)) {
    concord_listen_stop();
  }
  listenerPath.clear();
#endif
  napi_value undef;
  napi_get_undefined(env, &undef);
  return undef;
}

napi_value AdoptFd(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value argv[1] = {nullptr};
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  int32_t fd = -1;
  if (argc < 1 || napi_get_value_int32(env, argv[0], &fd) != napi_ok || fd < 0) {
    g_last_error = "adoptFd(fd): fd must be a non-negative integer";
    return MakeString(env, "");
  }
#ifdef FLCLASH_HAVE_CONCORD
  uint64_t session = concord_adopt_fd(fd);
  LOGI("concord_adopt_fd(%{public}d) -> %{public}llu", fd, static_cast<unsigned long long>(session));
  return MakeString(env, session == 0 ? "" : std::to_string(session));
#else
  g_last_error = "Concord core unavailable";
  return MakeString(env, "");
#endif
}

napi_value SetProtectCallback(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value argv[1] = {nullptr};
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  if (argc < 1) {
    g_last_error = "setProtectCallback(cb) needs a function";
    return MakeInt(env, -1);
  }
  napi_valuetype type = napi_undefined;
  napi_typeof(env, argv[0], &type);
  if (type != napi_function) {
    g_last_error = "setProtectCallback: argument is not a function";
    return MakeInt(env, -1);
  }
#ifdef FLCLASH_HAVE_CONCORD
  DetachProtect();
  napi_threadsafe_function tsfn = nullptr;
  napi_value resource_name;
  napi_create_string_utf8(env, "concordProtect", NAPI_AUTO_LENGTH, &resource_name);
  napi_status status = napi_create_threadsafe_function(env, argv[0], nullptr, resource_name, ProtectGate::kLimit, 1, nullptr, nullptr,
                                                       nullptr, CallJsProtect, &tsfn);
  if (status != napi_ok || tsfn == nullptr) {
    g_last_error = "napi_create_threadsafe_function failed";
    return MakeInt(env, -1);
  }
  ConcordOhosHost host = {nullptr, &ProtectThunk, nullptr};
  {
    std::lock_guard<std::mutex> lock(protectMutex);
    host.context = reinterpret_cast<void *>(hostGeneration);
    protectEnv = env;
    g_protect_tsfn = tsfn;
  }
  int32_t ret = concord_set_platform_host(&host);
  LOGI("concord_set_platform_host -> %{public}d", ret);
  if (ret != 0) {
    DetachProtect();
    g_last_error = "concord_set_platform_host returned -1 (core not started?)";
  }
  return MakeInt(env, ret);
#else
  g_last_error = "Concord core unavailable";
  return MakeInt(env, -1);
#endif
}

napi_value ClearProtectCallback(napi_env env, napi_callback_info) {
#ifdef FLCLASH_HAVE_CONCORD
  concord_set_platform_host(nullptr);
  DetachProtect();
#endif
  napi_value undef;
  napi_get_undefined(env, &undef);
  return undef;
}

napi_value BridgeVersion(napi_env env, napi_callback_info) {
#ifdef FLCLASH_HAVE_CONCORD
  return MakeString(env, "concord-ohos bridge @ c6d556a");
#else
  return MakeString(env, "stub (libconcord.so absent)");
#endif
}

napi_value LastError(napi_env env, napi_callback_info) {
  return MakeString(env, g_last_error);
}

napi_value Init(napi_env env, napi_value exports) {
#ifdef FLCLASH_HAVE_CONCORD
  // onDestroy is not guaranteed during environment shutdown.
  napi_add_env_cleanup_hook(env, [](void *arg) { DetachProtect(static_cast<napi_env>(arg)); }, env);
#endif
  napi_property_descriptor methods[] = {
      {"startCore", nullptr, StartCore, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"isCoreRunning", nullptr, IsCoreRunning, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"profile", nullptr, Profile, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"listenStart", nullptr, ListenStart, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"ownsListener", nullptr, OwnsListener, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"listenStop", nullptr, ListenStop, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"adoptFd", nullptr, AdoptFd, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"setProtectCallback", nullptr, SetProtectCallback, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"finishProtect", nullptr, FinishProtect, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"protectFailures", nullptr, ProtectFailures, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"fdSample", nullptr, FdSampleValue, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"clearProtectCallback", nullptr, ClearProtectCallback, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"bridgeVersion", nullptr, BridgeVersion, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"lastError", nullptr, LastError, nullptr, nullptr, nullptr, napi_default, nullptr},
  };
  napi_define_properties(env, exports, sizeof(methods) / sizeof(methods[0]), methods);
  return exports;
}

}  // namespace

static napi_module g_module = {1, 0, nullptr, Init, "concordbridge", nullptr, {0}};

extern "C" __attribute__((constructor)) void RegisterConcordModule(void) {
  napi_module_register(&g_module);
}
