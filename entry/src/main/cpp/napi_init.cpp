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

#include <condition_variable>
#include <cstring>
#include <mutex>
#include <string>
#include <thread>

#ifdef FLCLASH_HAVE_CONCORD
#include <cstdint>
extern "C" {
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

struct ProtectRequest {
  int32_t fd;
  bool result;
  std::mutex mutex;
  std::condition_variable cv;
  bool done = false;
};

void CallJsProtect(napi_env env, napi_value js_cb, void *context, void *data) {
  auto *req = static_cast<ProtectRequest *>(data);
  req->result = false;
  if (env != nullptr && js_cb != nullptr) {
    napi_value arg;
    napi_create_int32(env, req->fd, &arg);
    napi_value global;
    napi_get_global(env, &global);
    napi_value argv[1] = {arg};
    napi_value ret;
    if (napi_call_function(env, global, js_cb, 1, argv, &ret) == napi_ok) {
      napi_valuetype type = napi_undefined;
      napi_typeof(env, ret, &type);
      if (type == napi_boolean) {
        bool value = false;
        napi_get_value_bool(env, ret, &value);
        req->result = value;
      }
    }
  }
  std::lock_guard<std::mutex> lock(req->mutex);
  req->done = true;
  req->cv.notify_one();
}

#ifdef FLCLASH_HAVE_CONCORD
bool ProtectThunk(void *, int32_t fd) {
  if (g_protect_tsfn == nullptr) {
    return false;
  }
  ProtectRequest req;
  req.fd = fd;
  req.result = false;
  napi_status status = napi_call_threadsafe_function(g_protect_tsfn, &req, napi_tsfn_blocking);
  if (status != napi_ok) {
    return false;
  }
  std::unique_lock<std::mutex> lock(req.mutex);
  req.cv.wait(lock, [&req] { return req.done; });
  return req.result;
}
#endif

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

napi_value ListenStop(napi_env env, napi_callback_info) {
#ifdef FLCLASH_HAVE_CONCORD
  concord_listen_stop();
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
  if (g_protect_tsfn != nullptr) {
    napi_release_threadsafe_function(g_protect_tsfn, napi_tsfn_release);
    g_protect_tsfn = nullptr;
  }
  napi_value resource_name;
  napi_create_string_utf8(env, "concordProtect", NAPI_AUTO_LENGTH, &resource_name);
  napi_status status = napi_create_threadsafe_function(env, argv[0], nullptr, resource_name, 0, 1, nullptr, nullptr,
                                                       nullptr, CallJsProtect, &g_protect_tsfn);
  if (status != napi_ok || g_protect_tsfn == nullptr) {
    g_last_error = "napi_create_threadsafe_function failed";
    return MakeInt(env, -1);
  }
  static ConcordOhosHost host = {nullptr, &ProtectThunk, nullptr};
  int32_t ret = concord_set_platform_host(&host);
  LOGI("concord_set_platform_host -> %{public}d", ret);
  if (ret != 0) {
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
  if (g_protect_tsfn != nullptr) {
    napi_release_threadsafe_function(g_protect_tsfn, napi_tsfn_release);
    g_protect_tsfn = nullptr;
  }
#endif
  napi_value undef;
  napi_get_undefined(env, &undef);
  return undef;
}

napi_value BridgeVersion(napi_env env, napi_callback_info) {
#ifdef FLCLASH_HAVE_CONCORD
  return MakeString(env, "concord-ohos b9e7 (pin 75f4014)");
#else
  return MakeString(env, "stub (libconcord.so absent)");
#endif
}

napi_value LastError(napi_env env, napi_callback_info) {
  return MakeString(env, g_last_error);
}

napi_value Init(napi_env env, napi_value exports) {
  napi_property_descriptor methods[] = {
      {"startCore", nullptr, StartCore, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"isCoreRunning", nullptr, IsCoreRunning, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"listenStart", nullptr, ListenStart, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"listenStop", nullptr, ListenStop, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"adoptFd", nullptr, AdoptFd, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"setProtectCallback", nullptr, SetProtectCallback, nullptr, nullptr, nullptr, napi_default, nullptr},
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
