# iOS 原生 Liquid Glass UI 技术实现规范（跨项目）
用户 2026-12-07 指定的新标准，优先于此前自绘 UI 约定。适用于 Legado、电子书排版及其他 iOS App。仅规定技术实现，不要求改动业务功能、页面分类、配色、字体、主题和数据。

## 原生优先
- iOS 26+ 使用苹果原生 NavigationStack、TabView、Toolbar、List/Section（.insetGrouped）、.searchable、Sheet、Popover、Menu、Context Menu、Confirmation Dialog、Alert。原生组件采用默认尺寸、手势、材质及动画；避免叠加自绘背景、固定阴影、高斯模糊、彩虹边框、折射贴图或重复动画。
- 玻璃属于操作层，清晰实色表面属于内容层。正文、主内容、普通列表不强制玻璃。背景模糊只作用于后方，不模糊文字和图标。
- 自定义悬浮操作控件优先 .glassEffect(.regular)、必要时 .clear，交互控件 .regular.interactive()；原生 .buttonStyle(.glass/.glassProminent)。视觉折射、透射、放大、高光、色散、形变和触摸反馈交由系统实现。
- 相邻玻璃使用 GlassEffectContainer、Namespace、glassEffectID、glassEffectUnion、glassEffectTransition；避免手工透明图层融合。仅在实际多元素形态变化场景使用。
- 顶栏采用 NavigationStack/Toolbar 与系统 Scroll Edge Effect，必要时 .scrollEdgeEffectStyle()；保留安全区、原生返回及滚动融合。不要固定高度遮罩。原有背景图片模糊是独立主题功能，不作为玻璃模拟。
- 底部优先系统浮动 TabView 及原生选中透镜连续移动，避免自绘高光、独立消失重现。自定义兼容栏才参考 Capsule、水平 12–16pt、高 60–66pt；预留滚动底部空间，不能遮挡操作。
- 搜索优先 .searchable()、FocusState、原生键盘；定制时 Capsule+Regular glass。保留原业务的搜索提交与范围控制。
- 功能列表使用 .insetGrouped；仅自定义布局参考水平16pt、圆角24–28pt、行高50–54pt、图文间距16pt、组间28–36pt、分隔线约0.5pt；原生默认优先。
- 原生弹窗保留自身材质、手势、连续遮罩；按内容配置 presentationDetents/DragIndicator/Background。不得把所有弹窗强制透明。
- 动画优先系统默认；自定义使用 spring、interactiveSpring、smooth、snappy、matchedGeometryEffect、transition。参考：底栏350–500ms、页面250–350ms、触摸120–200ms、搜索250–350ms、弹窗300–450ms、普通250–350ms。均非强制，尊重 Reduce Motion。
- 旧系统使用原生 Material（ultraThin/thin/regular/thick/ultraThick），SDK/系统可用性检查；尊重降低透明度，避免叠加多层模糊，保障安全区、键盘、不同尺寸、流畅性和业务数据。

官方文档：https://developer.apple.com/documentation/technologyoverviews/liquid-glass
官方 WWDC：https://developer.apple.com/videos/play/wwdc2025/323/

## 本轮范围与验收
先完成容易验证的原生 UI 和小功能；复杂 Java/JS、跨域、真实书源兼容、完整 Android 功能差分另按难度逐项处理。不能把构建成功或规范写入等同于真机验收。原生 TabView 的具体外观由系统管理，旧主题底栏色、透明、手动导航阴影主要用于兼容模式；原始配色及字体数据保留。先验收 iOS 26+ 与旧系统、日夜、减弱动效/降低透明度、选中透镜、滚动边缘、返回手势、底部操作与键盘、书源本地导入回归。未测试不得标完成。
