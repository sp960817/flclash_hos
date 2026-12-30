#include "../entry/src/main/cpp/fd_sample.h"
#include "../entry/src/main/cpp/protect_gate.h"
#include <cassert>
#include <cstdio>
#include <future>
#include <vector>

#ifdef __APPLE__
constexpr auto path = "/dev/fd";
#else
constexpr auto path = "/proc/self/fd";
#endif

int main() {
  ProtectGate gate;
  assert(SampleFds("/nonexistent/fd").total == -1);
  const auto base = SampleFds(path);
  assert(base.total >= 3);
  for (int round = 0; round < 4; ++round) {
    for (int wave = 0; wave < 16; ++wave) {
      std::vector<int> sockets;
      std::vector<std::future<bool>> jobs;
      std::vector<uint32_t> ids;
      for (int i = 0; i < 16; ++i) {
        int fd = socket(AF_INET, i % 2 ? SOCK_DGRAM : SOCK_STREAM, 0);
        assert(fd >= 0);
        sockets.push_back(fd);
        std::promise<uint32_t> queued;
        auto id = queued.get_future();
        jobs.push_back(std::async(std::launch::async, [&, fd, q = std::move(queued)]() mutable {
          return gate.Run(fd, [&](uint32_t key) { q.set_value(key); return true; });
        }));
        ids.push_back(id.get());
        assert(gate.Dispatch(ids.back()) >= 0);
      }
      const auto live = SampleFds(path);
      assert(live.streams == base.streams + 16 && live.datagrams == base.datagrams + 16);
      if (wave % 2) gate.Cancel();
      for (int i = 15; i >= 0; --i) {
        gate.Finish(ids[i], i % 3 != 0);
        assert(jobs[i].get() == (wave % 2 == 0 && i % 3 != 0));
        assert(fcntl(sockets[i], F_GETFD) >= 0);
        close(sockets[i]);
        int reused = socket(AF_INET, SOCK_DGRAM, 0);
        gate.Finish(ids[i], false);
        assert(reused >= 0 && fcntl(reused, F_GETFD) >= 0);
        close(reused);
      }
    }
    const auto after = SampleFds(path);
    printf("round %d: %d/%d -> %d/%d\n", round + 1, base.total, base.sockets, after.total, after.sockets);
    assert(base.total == after.total && base.sockets == after.sockets);
  }
}
