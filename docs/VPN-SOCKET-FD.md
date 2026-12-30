# VPN 进程的 socket 所有权与回归

2026-12-30（UTC+8）11:37:17，系统报告 VPN 进程 PID 17636 的
20,208 个描述符中有 20,146 个 socket，超过限制后被杀。11:37:18
的 signalKill 与之相符。09:59:57 的 LowMemoryKill 单独统计。
11:33:52 的 TUN 采样和保护失败数无法反映已退出会话的后台任务。
12 月 28、29 日也出现过超限，时间早于新保护桥和 RPC 超时改动。
系统汇总缺少逐 socket 调用栈和协议分布，不能据此确定各路径占比。

## 固定内核 75f4014

* 常规出站经过 crates/net/src/sockets.rs。TCP 和 UDP 的原始 socket
  由 socket2、std 或 Tokio 持有，保护被拒、拨号失败和超时由所有者析构。
  直接 TCP 转发在 relay/stack.rs 和 netstack/src/attach.rs 中可能复制句柄。
  复制品交给栈注册或随失败分支释放。普通半关闭仍允许反向传输。
* UDP 空闲回收由 tunnel/src/udp/sweep.rs 触发。recv.rs 和 nat.rs
  收尾并关闭承载会话。DNS plain.rs 每次交换持有 UdpLink 或流，
  经代理的 UDP 查询可通过 dialer.rs、dns_upstream.rs、associate_inner
  使用同一类承载。直接的 DNS UDP socket 不经过本补丁。
* Trojan、VLESS、VMess、UDP over TCP 等使用 proxy/src/dgram/stream.rs
  的 StreamOutbox。原版把写半部交给独立任务。队列非空时任务取走一批数据，
  在 write_all 或 flush 等待传输层。此时 outbox.writer 没有等待者，
  close 和 Drop 设置 closed 并唤醒队列，无法唤醒被传输层阻塞的任务。
  对端保持零窗口时，每个这样的任务仍占一个 socket，直到对端恢复、
  底层报错或引擎退出。
* 补丁另用 Notify 通知唯一的写任务，保留提前到达的通知。只在会话关闭后
  给原写入 future 一秒收尾时间，沿用 Mieru 的收尾时长。过期时释放写半部，
  尚未送达的尾部数据可能丢弃。重复关闭不延长时限，不重放已写的字节。
  引擎取消仍可立即丢弃任务。没有按 fd 数值关连接或改变活跃连接时限。
* Tailscale 由独立的 libconcord_tsnet.so 提供。Go 1.26.5 OHOS fork
  19667c7 使用 openharmony/arm64，go.mod 指向 vendor/tailscale，
  protect_other.go 生效。main.go 的 ControlFunc 和 ListenPacketFunc
  通过 RawConn.Control 借用 fd，Go 管理连接，Rust with_foreign_socket
  使用 ManuallyDrop。未改 Go、路由或保护策略。
* bins/ohos 的 CHost 同步借用原 fd。NAPI 桥的 ProtectGate 只持有
  F_DUPFD_CLOEXEC 副本。入队失败、未派发超时立即释放，已派发的取消或
  超时等 SDK 回执再释放，最多隔离 64 个。旧回执不能按原 fd 数字关新连接。
  TUN adopt_fd 另行移交 OwnedFd。IPC 用 SDK socket 对象，当前实例负责
  建连失败时释放，迟到成功由对应实例回收，旧回调不得释放新实例。

## 本机验证

按 README 准备 DevEco 和 OHOS Go，执行以下命令。

```sh
bash scripts/build-concord-ohos.sh
bash scripts/build-tsnet-ohos.sh
bash scripts/test-concord-fd.sh --compare
mkdir -p build
for t in protect_gate_test fd_sample_test; do
  c++ -std=c++17 -pthread "tools/$t.cpp" -o "build/$t" && "build/$t"
done
for f in tools/*_check.mjs; do node "$f" || exit 1; done
bash scripts/build-hap.sh
```

内核构建校验提交、补丁和 Cargo.lock，日志写入 core/concord-build.log。
真实内核与 HAP 内 ELF 均须含收尾过期诊断字符串，HAP 库还须与本次构建
逐字节一致（允许 Hvigor strip）。真实内核缺失时原有 stub 开发模式仍可用，
不可作为 VPN 验收包。

主机测试从 pin 导出临时源码，用 Concord 自带长度编码器驱动真实 StreamSession
和回环 TCP。每轮 8 个正常会话校验尾包，24 个不读的对端保持打开，
等待发送背压后显式关闭或直接丢弃会话。每轮等 4 秒，用 lsof 计数并扣除
刻意保留的服务端 fd。每次在同一个进程内连续测四轮。另测延迟恢复、
重复关闭、写错误、并发、引擎取消和保护回执。

2026-12-30 在本机运行的结果如下。每格为扣除对端的 FD / socket。
`--compare` 断言旧版每轮增加 24 个，补丁版每轮回到自身基线。

| 版本 | 初始 | 第 1 轮 | 第 2 轮 | 第 3 轮 | 第 4 轮 |
| --- | --- | --- | --- | --- | --- |
| 上游原版 | 12 / 4 | 36 / 28 | 60 / 52 | 84 / 76 | 108 / 100 |
| 打补丁后 | 12 / 4 | 12 / 4 | 12 / 4 | 12 / 4 | 12 / 4 |

## 真机复核

在相同配置和业务下持续超过此前约 91 分钟的故障窗口，覆盖负载后静置、
锁屏和网络切换。现有健康采样触发后台统计，最多每五分钟一次。
HiLog 标签 FlClashConcord 的 fdSample 只含总数、socket、流、数据报和
采样失败数。流包含 Unix 流，不能直接等同于 TCP。目录不可读返回 -1，
并发开关会有采样误差。结合 TUN 活跃数和保护错误观察回落趋势。
核心日志中的 closed datagram stream drain expired 在累计次数为 2 的幂时记录。
若 socket 仍线性增长或该路径未触发，需按设备上的类型及分配栈继续归因。
