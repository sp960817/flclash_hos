#pragma once

#include <cerrno>
#include <cstdlib>
#include <dirent.h>
#include <sys/socket.h>
#include <sys/stat.h>

struct FdSample {
  int total = 0;
  int sockets = 0;
  int streams = 0;
  int datagrams = 0;
  int missed = 0;
};

// Approximate under concurrent opens/closes. Never take ownership of a listed
// descriptor or log names, numbers, addresses or payloads.
inline FdSample SampleFds(const char *path = "/proc/self/fd") {
  FdSample counts;
  DIR *dir = opendir(path);
  if (!dir) return {-1, -1, -1, -1, -1};
  for (;;) {
    errno = 0;
    auto entry = readdir(dir);
    if (!entry) {
      if (errno) ++counts.missed;
      break;
    }
    char *end = nullptr;
    long fd = std::strtol(entry->d_name, &end, 10);
    if (*end || fd < 0 || fd == dirfd(dir)) continue;
    ++counts.total;
    struct stat st{};
    if (fstat(fd, &st) != 0) {
      ++counts.missed;
      continue;
    }
    if (!S_ISSOCK(st.st_mode)) continue;
    ++counts.sockets;
    int type = 0;
    socklen_t size = sizeof(type);
    if (getsockopt(fd, SOL_SOCKET, SO_TYPE, &type, &size) == 0) {
      if (type == SOCK_STREAM) ++counts.streams;
      if (type == SOCK_DGRAM) ++counts.datagrams;
    } else {
      ++counts.missed;
    }
  }
  closedir(dir);
  return counts;
}
