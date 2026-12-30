// c++ -std=c++17 -pthread tools/protect_gate_test.cpp -o build/protect_gate_test
#include "../entry/src/main/cpp/protect_gate.h"
#include <cassert>
#include <future>
#include <sys/socket.h>
#include <vector>

using namespace std::chrono_literals;

int main() {
  ProtectGate gate;
  int pair[2];
  assert(socketpair(AF_UNIX, SOCK_STREAM, 0, pair) == 0);
  auto launch = [&](std::promise<uint32_t>& queued, std::chrono::milliseconds duration) {
    return std::async(std::launch::async, [&, duration] {
      return gate.Run(pair[0], [&](uint32_t id) { queued.set_value(id); return true; }, duration);
    });
  };

  // Approval is never implied by successful enqueue or dispatch.
  for (bool approved : {true, false}) {
    std::promise<uint32_t> queued;
    auto result = launch(queued, 2s);
    const auto id = queued.get_future().get();
    const int fd = gate.Dispatch(id);
    assert(fd >= 0 && fd != pair[0]);
    assert(result.wait_for(1ms) == std::future_status::timeout);
    gate.Finish(id, approved);
    assert(result.get() == approved);
    assert(fcntl(fd, F_GETFD) < 0);
  }
  assert(!gate.Run(pair[0], [](uint32_t) { return false; }));
  std::promise<uint32_t> stale;
  assert(!launch(stale, 15ms).get());
  assert(gate.Dispatch(stale.get_future().get()) < 0);

  std::promise<uint32_t> slow;
  auto timeout = launch(slow, 150ms);
  const auto id = slow.get_future().get();
  const int retained = gate.Dispatch(id);
  assert(retained >= 0);
  assert(!timeout.get());
  assert(gate.Failures(true) == 2);
  // The SDK may still be using this fd after Rust drops and reuses its own.
  close(pair[0]);
  assert(write(retained, "x", 1) == 1);
  char byte;
  assert(read(pair[1], &byte, 1) == 1 && byte == 'x');
  gate.Finish(id, true);
  assert(fcntl(retained, F_GETFD) < 0);
  gate.Finish(id, true);
  close(pair[1]);

  assert(socketpair(AF_UNIX, SOCK_STREAM, 0, pair) == 0);
  std::vector<uint32_t> held;
  std::vector<int> copies;
  for (size_t i = 0; i < gate.kLimit; ++i) {
    std::promise<uint32_t> queued;
    auto result = launch(queued, 2s);
    auto key = queued.get_future().get();
    copies.push_back(gate.Dispatch(key));
    assert(copies.back() >= 0);
    gate.Cancel();
    assert(!result.get());
    held.push_back(key);
  }
  assert(!gate.Run(pair[0], [](uint32_t) { assert(false); return true; }));
  // A full quarantine cannot recycle descriptors still borrowed by the SDK.
  for (int fd : copies) assert(fcntl(fd, F_GETFD) >= 0);
  gate.Finish(held.front(), false);
  assert(fcntl(copies.front(), F_GETFD) < 0);
  // Just one late callback restores one slot, even if the other 63 never settle.
  std::promise<uint32_t> fresh;
  auto result = launch(fresh, 2s);
  auto key = fresh.get_future().get();
  assert(gate.Dispatch(key) >= 0);
  gate.Finish(key, true);
  assert(result.get());
  for (size_t i = 1; i < held.size(); ++i) {
    assert(fcntl(copies[i], F_GETFD) >= 0);
    gate.Finish(held[i], false);
    assert(fcntl(copies[i], F_GETFD) < 0);
  }
  close(pair[0]);
  close(pair[1]);
}
