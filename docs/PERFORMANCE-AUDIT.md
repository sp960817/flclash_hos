# FlClash HarmonyOS 性能与能耗审查

基线为 `bc3a66d` 后的 `e67c9c5`。基线各节行号指向后者，路径相对 `entry/src/main/ets`。扫描了 183 个 ArkTS 文件，沿生命周期、定时器、订阅、渲染和原生调用回查重点路径。审查范围包括仓内 C++ 桥、类型声明和链接配置。外部核心按 `core/concord.pin` 固定版本，仓内没有其 Rust 和 Go 实现。

**基线结论**　优先处理不可见页面仍在工作的采样、两进程重复自动更新、每条事件触发全局刷新。基线建议与下方提交复核分列。所有间隔、条数和并发数均为源码配置。没有执行构建、真机测试或功耗采样，无法据此推算续航、实际唤醒次数或帧率。

## 定时工作与前后台

基线有 6 处 `setInterval`。页面显示、应用前台和 VPN 运行是三个独立条件。

| 触发点 | 证据与影响 | 建议及保留原因 |
| --- | --- | --- |
| 会话归属，2 秒 | `services/AppStore.ets:326–334,421` 在 UI 启动监控，`entryability/EntryAbility.ets:32` 退后台只更新标记和保活状态。即使阻止重入，周期仍存在。 | 暂停后台常规检查，前台立即对齐。保留 VPN 启停短窗口重试，避免错过会话文件发布。 |
| 首页，2 秒 | `components/dashboard/register.ets:41` 初始化即注册，`services/state/DashboardState.ets:150–183,704` 启动采样并在重连时主动探测。卡片存在不代表正在显示，`components/Shell.ets:413` 使用 Tabs。 | 同时核对页面可见、前台、连接和卡片需求。切页、覆盖、断连和旧异步结果均需处理。返回时刷新一次。 |
| HTTP，1.5 秒 | `components/requests/RequestsView.ets:111–165` 进入 HTTP 时立即加载并轮询。DNS 首次进入后持续到页面退出，符合 `services/state/RequestsState.ets:539` 的页面历史设计。 | HTTP 仅在需要时工作，防止慢请求叠加。DNS 需明确离开分段是否继续收集，退出页面必须取消，防止重连复订。 |
| 内存，2 秒 | `components/requests/MemoryDetailPage.ets:35–64` 立即读统计并定期重复，退出清定时器，但先前请求仍可返回。 | 限制为单次在途，过期响应不回写，后台停采。 |
| 用量，15 秒 | `services/state/UsageState.ets:230–254,315–373` 关闭统计或断连时仍会进回调。已有 collecting 保护，每轮最多 8 批。每批同步写全量桶，写失败被捕获后仍可能确认。 | 无需采集时撤销定时器。保留取批、入账、持久化、确认顺序。写失败和重试去重须一起验证，直接延迟写可能丢账。 |
| 订阅，60 秒 | `components/profiles/register.ets:57` 与 `vpnextension/VpnExtension.ets:193` 都会初始化 ProfilesState。`services/state/ProfilesState.ets:101–124,1366–1419` 两端均可检查同一到期项，autoRunning 只约束本进程。 | 明确自动更新归属，避免重复下载和竞争写入。保留扩展读取及应用已选配置，保留远程、启用、到期三项检查。 |

其余 15 处 `setTimeout` 按用途复查如下。单次定时器也可能递归安排下一次任务。

| 文件与基线行号 | 处置依据 |
| --- | --- |
| `services/AppStore.ets:381,390,957` | 两条交接重试路径和默认网络事件防抖。网络变化关系到核心路由，按核心归属检查重复上报，保留可用、丢失、能力及属性变更监听。 |
| `services/JsonRpc.ets:239,445`、`services/ConcordCore.ets:862` | 保留握手和请求超时。流恢复检查客户端、订阅身份和连接状态，失败退避上限 5 秒，持续失败时仍有重试成本。 |
| `services/state/MeshState.ets:463,475` | 登录缺终态回调时，等上一轮完成后再安排 2 秒查询，35 秒超时，保留截止和取消逻辑。 |
| `services/state/ProfilesState.ets:112`、`RequestsState.ets:172` | 首次连接延后 3 秒查更新，需与自动更新共用归属判断。请求状态合并 60 毫秒内的刷新，不能覆盖 AppStore 直接广播。 |
| `components/DashboardView.ets:116`、`Shell.ets:182`、`editor/EditorPage.ets:180`、`tools/AboutPage.ets:145` | 首页 150 毫秒合并、主题最多 5 次 50 毫秒重试、输入补全和连续点击识别。保留交互行为，退出时清理回调。 |
| `vpnextension/VpnExtension.ets:375` | 持有监听器的扩展清理后延迟 200 毫秒退出，服务于单进程监听限制。无需改成常驻任务。 |

## 数据流、资源与原生边界

- **通知与历史**　`services/AppStore.ets:66–68,708,760–771,830–869` 限制连接 300、日志和 DNS 各 500 条。流量订阅参数 1000 毫秒。日志及 DNS 逐条前插并通知全部监听者。建议保留历史顺序与上限，合并显示通知，交接和错误状态及时送达。`components/proxies/GroupIcon.ets:49–68` 每个实例都会重算图标集签名，可按图标资源版本更新。
- **收包**　`services/JsonRpc.ets:310–345` 每片拼接未消费字节，每帧切出负载及剩余尾部。大帧碎片或连续小帧会重复复制。若改为复用缓冲区，须覆盖半个长度头、多帧同包、握手等待中新到字节、断连重置和 64 MiB 帧长限制。
- **文件与网络**　`services/AppStore.ets:1221–1235` 的兼容下载接口在请求拒绝时跳过 destroy，建议统一在 finally 释放。`services/BackupApi.ets`、`ProfileApi.ets`、`EditorApi.ets` 有同步文件访问，重点验证大文件导入和保存卡顿。`services/state/ProxiesState.ets:668–692` 批量测速最多 8 个工作队列，逐个等待且检查会话，保留并发限制。
- **可选保活**　`services/LocationKeepAlive.ets:35–55,101–179` 依据扩展归属及 VPN 状态同步，启动前检查前台、用户开关和定位条件。低功耗定位配置 interval 为 15，回调忽略位置。保留用户明确开启后持续运行的语义，核对关闭、系统取消、失败和销毁时解除定位及取消监听。不能把低功耗配置视作零开销。
- **N-API**　`../cpp/CMakeLists.txt` 根据库是否存在选择真核心或桩。`../cpp/napi_init.cpp:82–97,134–151,213–262` 使用线程安全函数和条件变量等待 ArkTS 回调，没有定时忙轮询。栈上请求必须等回调完成，直接超时返回会留下悬空指针。JS 线程拥塞仍可能阻塞工作线程。`IsCoreRunning` 实际调用 concord_start，避免把它当轮询探针。`vpnextension/VpnExtension.ets:164–183,220` 同时尝试进程保护和异步单套接字保护，桥回调返回不证明异步操作已完成。

## 界面控件与重绘

| 区域 | 基线证据、替换或保留原因 |
| --- | --- |
| 公共与主题 | `components/common/HeaderAction.ets`、`ActionButton.ets` 已有 Button，单选分段使用 CapsuleSegmentButtonV2。`SegmentedControl.ets:124–139` 换行多选仍是可点击文字，`ThemePage.ets:522` 色块使用 Stack 接收点击。建议原生按钮承载操作，保留换行、色样、选中态与多语言标签。Shell 的实色浮栏与系统材质浮栏分别核对安全区和主题。 |
| 首页与代理 | `dashboard/WidgetCards.ets:538` 每柱重复扫描历史最大值，键未包括纵轴尺度。建议每组算一次并在尺度变化时刷新。`dashboard/IpQualityPage.ets:458–491` 的分段评分弧线和流量趋势表达数据，可保留。`proxies/ProxyCard.ets:237` 需保留长按行为。`ProxiesView.ets:75` 已按 revision 更新分组。 |
| 请求、日志与用量 | `requests/RequestsView.ets:942,1111` 条件删除符号和 `usage/UsagePage.ets:635,652,802` 翻页及详情箭头适合系统符号。上传下载方向属于数据标签。`LogsView.ets:466` 和请求三类列表检查筛选、排序与行键，避免无关通知重做全表。`requests/RecordsUi.ets:435–447` 等待与接收时间条保留比例。 |
| 编辑、访问控制与工具 | `editor/EditorPage.ets:1124` 替换开关为文字图标，可换有标签的按钮。保留只读高亮预览，避免逐键高亮全文。`access/AccessPage.ets:93–117,540` 批量补齐缺失应用时反复线性查找，适合按包名建立索引。`tools/BackupPage.ets:232` 圆点仅显示连接状态。 |
| 组网与动效 | `mesh/TailscaleStatusPanel.ets:426–443` 圆点表示连接阶段，对照只读参考 `lib/views/dashboard/widgets/tailnet_hero.dart` 的 TailnetScene，属示意图。`common/Dialog.ets`、`MoreSheet.ets` 和配置弹层的 140–160 毫秒进退动画由交互触发，保留短过渡。 |

## 集成复核 · 6a1ec6b

本节行号指向集成提交。回查 186 个 ArkTS 文件，发现 5 处 setInterval 和 19 处 setTimeout。内存采样改用延时调度，新增日志广播、日志页面、请求页面三处合并更新。定时器调用点总数增加，实际触发次数取决于可见性、事件频率和请求耗时。

### 已修复与保留的成本

| 集成证据 | 已核实的变化 | 取舍与剩余风险 |
| --- | --- | --- |
| `2f13845`、`06c372c`，AppStore:333–410、844–859、949–951 | 会话目录监听可用时后台兜底为 30 秒，前台或监听不可用时保持 2 秒。后台停止流量和连接计数流，连接开闭历史独立订阅，保留短交接重试。扩展接管后 UI 停止默认网络监控。 | 历史、引擎事件和兜底唤醒仍存在。文件监听失败、短连接跨前后台与计数恢复需联测。定位保活及仓内 C++ 桥与基线相同，上述限制仍适用。 |
| `06d1a51`、`e779938`，DashboardView:103–136、338，DashboardState:155–220 | 首页按挂载、可见面积和编辑状态切换订阅。状态层还检查前台、宿主和连接，隐藏时停止定时器，重连采样可推迟到返回后。按卡片决定统计和内网地址查询。 | 页面可见时仍有 2 秒检查。真实 Tabs 缓存、页面遮挡时的可见面积回调需实机确认。停止调度不能保证已发出的探测立即取消。 |
| `e779938`，ProfilesState:1388–1448，UsageState:235–277、390–437 | 自动更新只由前台 UI 调度，3 秒首查后按分钟检查，扩展仍读取和应用配置。用量周期仅在前台、已连接且开启统计时存在，后台新连接仍触发首次取批启动记录。写失败不确认，同会话重取按批号去重。 | 长期处于后台会延后订阅更新和用量落盘。每批仍同步写全量桶。断连清空待确认批号，重连或进程退出后没有持久去重保证。 |
| `26229ed`，RequestsView:125–225，MemoryDetailPage:31–86 | HTTP 仅在前台对应分段轮询，内存页打开时停表，交换详情和加载中跳过请求。内存采样完成后再等 2 秒，按代次丢弃迟到结果。 | HTTP 查看交换详情时仍有定时回调。DNS 为保留页内历史，首次进入分段后持续至退出请求页，AppStore 仍逐条通知。 |
| `2f13845`、`26229ed`，LogsView:56–80、516，RequestsView:1466、1632、1828，MitmExchangesPage:617 | 日志前台广播按 100 毫秒合并，日志页另有 120 毫秒合并，请求页为 100 毫秒。日志、连接、HTTP、DNS 和 MITM 交换列表使用 LazyForEach。 | 合并会增加显示延迟。LiveListSource.replace 仍发送整表重载，快照构造、筛选及排序有成本。 |
| `2f13845`、`06c372c`，JsonRpc:310–336，AppStore:1357 | 空缓冲直接接收，连包使用 subarray 推进尾部。兼容下载路径在 finally 释放请求。 | 跨片残帧仍需拼接，每帧仍复制负载、解码和解析。 |
| `e32b49e`、`06d1a51`，WidgetCards:519、ProxyDisplayCache、GroupIcon:29–44 | 每组统一计算柱高，行键含高度。分组和节点按 revision 缓存，图标集共用订阅，直链无需监听图标集。 | 缓存正确性依赖筛选、测速和选中状态及时变更版本。大分组仍需观察首次渲染和滚动。 |
| `93d6fb9`，AccessPage、EditorPage.updateText | 包名用 Set 查找，缓存可见列表并忽略过期加载结果。编辑、撤销和替换共用行数更新。 | 文本变动仍扫描换行，查找开启时还需更新匹配，大文件输入耗时未测。 |
| `dcd015c`、`048e40f`，Shell、ThemeManager、ThemePage:525 | 清理启动重试，按窗口代次过滤迟到回调，忽略无关避让区变化，按偏好差异写入。主题色按钮用单个 Stack 包含色样和勾选符号。 | 结构已回读，不能代替 ArkTS 编译或深浅色与长译文目检。 |

### 仍有自定义绘制或交互的地方

- **可继续原生化**　`components/common/SegmentedControl.ets:124–139` 的 ChoiceChips 和 `components/requests/RequestsView.ets:1014,1183` 的删除条件仍由 Text 接收点击。换行与多选需要保留，点击可由 Button 承载，删除符号可独立标注。`components/usage/UsagePage.ets:660,676` 仍用 Stack 和文字翻页，禁用靠点击判断，824 的详情箭头是文字。建议分别采用带禁用态的按钮和系统指示符。编辑器替换开关已使用 Button 与 SymbolGlyph，首页启停和模式已使用 Button。
- **保留业务图形**　评分表盘、趋势柱、请求时长条、组网阶段点、备份状态点和主题色样表达比例、颜色或连接状态。保留 Path、Rect、Circle，检查文字信息和可访问性即可。Shell 自定义实色浮栏承载不使用材质时的主题选择，需和系统材质路径分别验收底部避让。

## 复核方法

在仓库根目录按固定 Git 对象复查，避免当前工作树版本影响结果。命中次数只用于定位，需继续追踪调用条件和释放路径。

```sh
for rev in e67c9c5 6a1ec6b; do
  git ls-tree -r --name-only "$rev" entry/src/main/ets | grep -c '\.ets$'
  git grep -ohE 'setInterval\(|setTimeout\(' "$rev" -- entry/src/main/ets | sort | uniq -c
done
git diff --check e67c9c5 6a1ec6b
git diff --stat e67c9c5 6a1ec6b -- entry/src/main/cpp
```

本次静态复核中，差异空白检查通过，仓内 C++ 目录无改动。未独立执行集成脚本、构建、安装或设备操作。

集成验证负责人报告，`6a1ec6b` 签名构建通过，首轮 15 项脚本中 14 项通过。补全测试截取的编辑器方法缺少 updateText，后续测试提交 `6c5bdbd` 的单项通过由表单负责人报告，未计入本版本。因设备 VPN 活动未覆盖安装，缺少新版真机截图。

集成验收应分别覆盖首页切走再返回、后台再前台、慢 RPC 期间离页、断线重连、UI 和扩展并存、保活启停、深浅主题及长译文。耗电比较需固定设备、配置、亮度、网络和负载，分开记录空闲与持续流量下的唤醒、CPU、内存及帧耗时。尚无本轮测量结果。
