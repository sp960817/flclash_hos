> Historical record for v0.9.7. For v0.9.8-pre.1+2 and Concord `c6d556a`, see [migration notes](MIGRATION-0.9.8.md). Old pins, patches and device results below belong to the original audit.

# HarmonyOS UI 加强说明（API 26）

本次升级在保持 FlClash v0.9.7 信息架构、主题状态与业务逻辑不变的前提下，把壳层和公共控件的 UI 基础迁到 HarmonyOS 官方组件，并接入 API 26 的沉浸材质与浮岛导航能力。

## 1. 组件替换

| 位置 | 原实现 | 现实现 |
| --- | --- | --- |
| 底部主导航 | 自绘 `Row + Column + Image/Text` | `Tabs` / `TabContent`，选中项由 `SymbolGlyph` 提供服务端系统图标与回弹效果 |
| 子页面栈 | 自绘 `stack: SubPageArg[]` + 手动顶栏/转场 | `Navigation` + `NavPathStack` + `NavDestination`，系统返回键、返回按钮与转场由 Navigation 管理 |
| 主操作按钮 | `Row + Text` 自绘胶囊 | `ActionButton` 改为原生 `Button`，保留 filled / tonal / outlined / text / destructive 变体 |
| 搜索框 | `TextInput` 外加图标拼装 | 原生 `Search`，自带搜索图标、清除按钮、光标与键盘输入 |
| 底部弹层 | 自绘遮罩和底部 `Column` | 原生 `bindSheet`，由系统处理拖拽、关闭、背景遮罩、安全区与动画 |
| 分段选择 | 自绘 `Row + Text` | `CapsuleSegmentButtonV2`，颜色、字号、圆角映射到现有主题 |
| 顶栏操作按钮 | 多个页面各自用 `Row + Glyph` 拼装 | `HeaderAction`：原生圆形 `Button` + `SymbolGlyph` |
| 对话框操作按钮 | `Row + Text` | 原生 `Button` |

调用方基本无需改动：`ActionButton`、`SearchField`、`BottomSheet`、`SegmentedControl` 的属性与回调接口保持原样。

## 2. API 26 特性

- `Tabs.barFloatingStyle`：在“悬浮”导航样式下启用系统浮岛布局。API 26 要求同时满足 `barPosition: End`、`vertical: false`、`barOverlap: true`，否则悬浮样式完全不会生效；`module.json5` 已开启 `ohos.arkui.UIMaterial.state = enable`。
- `uiMaterial.ImmersiveMaterial`：主题页中的 Liquid Glass 设置现在真正驱动悬浮底栏材质与光感：
  - `standard` → `ImmersiveStyle.REGULAR`，带品牌主色的半透明着色层（`materialColor`）
  - `ultra` → `ImmersiveStyle.THICK`，更厚、更稳的磨砂底
  - `interactive: true` 开启按压时材质形变；`lightEffect.color` 使用主色半透明光晕，点击页签时产生沉浸光感反馈
  - `none` 或设备不支持沉浸材质 → 隐藏原生材质栏，改画一个同尺寸、同圆角、实色的悬浮底栏，视觉上仍是浮岛，但不再透光。
- `SymbolGlyph` / `BounceSymbolEffect`：底部导航、顶栏操作与详情页返回图标使用系统符号资源，选中态带原生回弹效果。
- 仪表盘状态卡的右侧操作也改用系统符号：设置入口为 `sys.symbol.gearshape`（细线齿轮），连接按钮为白色 `sys.symbol.play_fill` / `sys.symbol.pause_fill`，替代会渲染成蓝色 Emoji 的 `▶` / `■` 字符。
- 底栏进一步收窄变薄：原生栏 `barHeight = 50vp`，图标 20fp、标签 9fp；实色浮岛同步为 80% 宽、50vp 高、25vp 圆角。每项保留 44vp 高触控区。
- 选中态对齐鸿蒙系统应用/应用市场的底部导航设计：整个悬浮材质面就是唯一的容器，不再给单个图标加底色块；选中项让图标与文字同时切换为主题主色并使用中等字重，未选中项统一为次级文字色。`SymbolGlyph` 使用单色渲染策略（`SINGLE`），避免分层透明度削弱图标对比度。
- 悬浮 Tabs 会自带一层全宽白色/黑色底部渐变蒙版，真机上会在手势条上方形成明显的横向色带。现已通过 `maskColor: '#00000000'`、`maskHeight: 0` 显式关闭，底栏以外区域完全透出页面背景。

## 3. 顶栏与底部手势条沉浸

- `services/WindowChrome.ets` 调用 `setWindowLayoutFullScreen(true)` 进入全屏沉浸布局，把状态栏、导航栏设为透明，并根据深浅主题切换系统图标内容色（浅色用深色图标，深色用白色图标）。
- `WindowChrome` 还会把窗口默认背景设为透明（`setWindowBackgroundColor('#00000000')`），移除系统固定浅灰/深灰窗口底色。
- `EntryAbility` 在窗口创建后先应用一次系统栏样式；`Shell` 监听 `theme` 快照变化，运行中切换浅色/深色或纯黑时同步更新系统图标色。
- `Shell` 通过 `getWindowAvoidArea(TYPE_SYSTEM / TYPE_NAVIGATION_INDICATOR)` 读取实时安全区并监听 `avoidAreaChange`：仅把顶部安全区作为根容器 padding，保证标题不被状态栏遮挡；底部不设 padding，页面与滚动内容一直延伸到屏幕物理底边，手势指示条下方不再保留独立色块区域。
- 悬浮底栏的 `barBottomMargin` 和实色浮岛底部间距均为 `底部安全区 + 10vp`，因此胶囊本身悬浮在手势条上方，而胶囊之外到屏幕底边完全透明，可直接看到页面内容。
- 主页面顶栏（Dashboard / Proxies / Profiles / Tools）统一为更清晰的大标题、原生圆形操作按钮；子页面使用 `NavDestination` 原生标题栏和返回按钮。
- 底部 `Tabs` 使用 API 26 浮岛样式；已关闭默认渐变蒙版，并移除人为的 `TabContent` 底部裁切线，手势条与底栏之外不再存在任何独立横条。

## 4. 验证

- `bash scripts/build-hap.sh`：BUILD SUCCESSFUL，生成最新 `entry/build/default/outputs/default/entry-default-signed.hap`（约 59 MB）。
- `tools/*_check.mjs` 的现有静态回归全部通过，包括协议、代理、请求、订阅、会话、仪表盘等检查。
- 已在 ACO-AL00（HarmonyOS 7.0.0.136，API 26）上完成真机安装与截图验证：顶部透明状态栏、实色浮岛（Liquid Glass = 无）、原生沉浸材质浮岛（Liquid Glass = 标准 / 极致）、紧凑版底栏高度与触控、底部手势条留白、窗口固定色条移除、原生 `bindSheet` 的“更多”弹层、`Navigation` 子页面标题栏与返回均正常。
- 原生浮岛会按设计覆盖在滚动内容上方，因此四个主导航页面的末尾已增加底部留白（约 104–108vp），滚到底时最后一张卡片不会被底栏遮挡。
