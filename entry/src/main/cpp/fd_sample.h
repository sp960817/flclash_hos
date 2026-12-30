#pragma once

#include <cerrno>
#include <cstdlib>
#include <dirent.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <sys/socket.h>
#include <sys/stat.h>

struct FdSample {
  int total = 0;
  int sockets = 0;
  int streams = 0;
  int datagrams = 0;
  int missed = 0;
  int tcp = 0;
  int udp = 0;
  int unixs = 0;
  int netlink = 0;
  int other = 0;
  int tcpEstablished = 0;
  int tcpCloseWait = 0;
  int tcpFinWait = 0;
  int tcpTimeWait = 0;
  int tcpOther = 0;
};

// Approximate under concurrent opens/closes. Never take ownership of a listed
// descriptor or log names, numbers, addresses or payloads.
inline FdSample SampleFds(const char *path = "/proc/self/fd") {
  FdSample counts;
  DIR *dir = opendir(path);
  if (!dir) {
    counts.total = counts.sockets = counts.streams = counts.datagrams = counts.missed = -1;
    counts.tcp = counts.udp = counts.unixs = counts.netlink = counts.other = -1;
    counts.tcpEstablished = counts.tcpCloseWait = counts.tcpFinWait = counts.tcpTimeWait =
        counts.tcpOther = -1;
    return counts;
  }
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
#ifdef SO_DOMAIN
    int domain = 0;
    size = sizeof(domain);
    bool isTcp = false;
    if (getsockopt(fd, SOL_SOCKET, SO_DOMAIN, &domain, &size) == 0) {
      switch (domain) {
        case AF_UNIX:
          ++counts.unixs;
          break;
        case AF_INET:
        case AF_INET6:
          if (type == SOCK_STREAM) {
            ++counts.tcp;
            isTcp = true;
          } else if (type == SOCK_DGRAM) {
            ++counts.udp;
          } else {
            ++counts.other;
          }
          break;
#ifdef AF_NETLINK
        case AF_NETLINK:
          ++counts.netlink;
          break;
#endif
        default:
          ++counts.other;
          break;
      }
    } else {
      ++counts.missed;
      ++counts.other;
    }
#if defined(TCP_INFO) && defined(TCP_ESTABLISHED)
    if (isTcp) {
      struct tcp_info info{};
      size = sizeof(info);
      if (getsockopt(fd, IPPROTO_TCP, TCP_INFO, &info, &size) == 0) {
        switch (info.tcpi_state) {
          case TCP_ESTABLISHED:
            ++counts.tcpEstablished;
            break;
          case TCP_CLOSE_WAIT:
            ++counts.tcpCloseWait;
            break;
#ifdef TCP_FIN_WAIT1
          case TCP_FIN_WAIT1:
#endif
#ifdef TCP_FIN_WAIT2
          case TCP_FIN_WAIT2:
#endif
            ++counts.tcpFinWait;
            break;
          case TCP_TIME_WAIT:
            ++counts.tcpTimeWait;
            break;
          default:
            ++counts.tcpOther;
            break;
        }
      } else {
        ++counts.tcpOther;
      }
    }
#else
    (void)isTcp;
#endif
#else
    (void)type;
#endif
  }
  closedir(dir);
  return counts;
}
