# FlClash HarmonyOS 性能与能耗审查

基线为 `bc3a66d` 后的 `e67c9c5`。下表行号固定指向后者，路径相对 `entry/src/main/ets`。扫描了 183 个 ArkTS 文件，沿生命周期、定时器、订阅、渲染和原生调用回查重点路径。审查范围包括仓内 C++ 桥、类型声明和链接配置。外部核心按 `core/concord.pin` 固定版本，仓内没有其 Rust 和 Go 实现。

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

## 提交复核

以下内容按 Git 对象回读，区分已集成与分支候选。基线行号不随改动漂移。

| 版本 | 已核实的变化 | 仍需注意 |
| --- | --- | --- |
| 已集成 `dcd015c` | Shell 清除主题重试，按窗口代次过滤过期回调，过滤无关避让区事件。ThemeManager 比较偏好差异后写入。色样改为圆形 Button 与 SymbolGlyph，保留颜色预览。 | ChoiceChips 的自定义文字交互仍在，换行多选可保留布局。 |
| 候选 `e32b49e` | WidgetCards 使用 dashBarHeights 统一换算，行键含柱高。首页启停和模式切换使用 Button。ProxyDisplayCache 按 revision 缓存分组和节点。 | GroupIcon 仍逐实例订阅。需核对筛选、测速和选中变化时的缓存失效。 |
| 候选 `2f13845` | AppStore 增加会话目录监听，监听可用时后台兜底间隔改为 30 秒，失败保留 2 秒。后台取消流量订阅，保留连接开闭并关闭计数，日志通知前台按 100 毫秒合并。JsonRpc 空缓冲直接接收，尾部用 subarray 推进。 | DNS 仍逐条广播。跨片残帧仍会拼接。会话交接、连接计数恢复和定位保活需联测。 |

## 复核方法

在仓库根目录用下列只读命令回查基线，集成后以集成提交替换版本号并对照变更。命中次数只用于定位，需继续追踪调用条件和释放路径。

```sh
git ls-files 'entry/src/main/ets/*.ets' | wc -l
git grep -nE 'setInterval\(|setTimeout\(' e67c9c5 -- entry/src/main/ets
git grep -nE 'Circle\(|Rect\(|Path\(|Canvas\(|\.onClick\(' e67c9c5 -- entry/src/main/ets/components
git diff --stat e67c9c5 HEAD -- entry/src/main/ets entry/src/main/cpp
```

集成验收应分别覆盖首页切走再返回、后台再前台、慢 RPC 期间离页、断线重连、UI 和扩展并存、保活启停、深浅主题及长译文。耗电比较需固定设备、配置、亮度、网络和负载，分开记录空闲与持续流量下的唤醒、CPU、内存及帧耗时。尚无本轮测量结果。
