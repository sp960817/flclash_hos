#pragma once

#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <fcntl.h>
#include <memory>
#include <mutex>
#include <unordered_map>
#include <unistd.h>

// Concord borrows the original fd only until protect returns. Keep a duplicate
// of the same socket until the SDK settles, even when the worker times out.
// Quarantine at most kLimit descriptors if the SDK never calls back.
class ProtectGate {
  using Clock = std::chrono::steady_clock;
  struct Request {
    explicit Request(int fd) : socket(fd) {}
    ~Request() { close(socket); }
    int socket;
    bool dispatched = false;
    bool done = false;
    bool ok = false;
    Clock::time_point deadline;
    std::condition_variable cv;
  };
  std::mutex mutex_;
  std::unordered_map<uint32_t, std::shared_ptr<Request>> pending_;
  uint32_t next_ = 0;
  uint32_t timeouts_ = 0;
  uint32_t refusals_ = 0;

public:
  static constexpr size_t kLimit = 64;

  // enqueue must be nonblocking and cannot run JS inline.
  template<class Enqueue>
  bool Run(int fd, Enqueue enqueue, std::chrono::milliseconds budget = std::chrono::seconds(3)) {
    std::unique_lock<std::mutex> lock(mutex_);
    if (pending_.size() >= kLimit) {
      ++refusals_;
      return false;
    }
    int copy = fcntl(fd, F_DUPFD_CLOEXEC, 3);
    if (copy < 0) {
      ++refusals_;
      return false;
    }
    auto req = std::make_shared<Request>(copy);
    req->deadline = Clock::now() + budget;
    do { ++next_; } while (next_ == 0 || pending_.count(next_));
    const uint32_t id = next_;
    pending_[id] = req;
    if (!enqueue(id)) {
      pending_.erase(id);
      ++refusals_;
      return false;
    }
    if (!req->cv.wait_until(lock, req->deadline, [&] { return req->done; })) {
      req->done = true;
      if (!req->dispatched) pending_.erase(id);
      ++timeouts_;
    }
    if (!req->ok) ++refusals_;
    return req->ok;
  }

  int Dispatch(uint32_t id) {
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = pending_.find(id);
    if (it == pending_.end() || it->second->done || Clock::now() >= it->second->deadline) return -1;
    it->second->dispatched = true;
    return it->second->socket;
  }

  void Finish(uint32_t id, bool ok) {
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = pending_.find(id);
    if (it == pending_.end()) return;
    auto req = it->second;
    pending_.erase(it);
    if (!req->done) {
      req->done = true;
      if (Clock::now() >= req->deadline) ++timeouts_;
      else req->ok = ok;
      req->cv.notify_one();
    }
  }

  void Cancel() {
    std::lock_guard<std::mutex> lock(mutex_);
    for (auto it = pending_.begin(); it != pending_.end();) {
      auto req = it->second;
      req->done = true;
      req->cv.notify_one();
      if (req->dispatched) ++it;
      else it = pending_.erase(it);
    }
  }

  uint32_t Failures(bool timeouts) {
    std::lock_guard<std::mutex> lock(mutex_);
    return timeouts ? timeouts_ : refusals_;
  }
};
