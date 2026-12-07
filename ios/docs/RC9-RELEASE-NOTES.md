# 阅读 iOS 1.0.0 RC.9（原生 UI 重构体验版）

Build 33，iOS/iPadOS 17+。原生 Liquid Glass 需要 iOS 26+；旧系统使用原生组件及 Material。构建要求 iOS 26+ SDK。

- 移除旧自绘底栏、顶部背景/阴影、搜索、菜单与分组弹窗；使用系统 TabView、NavigationStack、Toolbar、Searchable、Menu、Sheet、Inset Grouped List。
- 书架、发现、订阅、我的、书源管理、详情和二级页面使用统一原生结构；书架/来源搜索、分组、空状态和筛选改进。
- 阅读器使用紧凑数值控件、实时 Regular/Clear Glass 预览、原生主题及翻页选项、目录与书签搜索；保留用户设置、原有业务与书源数据。
- 增加原生 UI 源码回归检查和设备二进制 SDK 校验；并非视觉或真机测试。

未签名预发行候选；需合法签名安装，先备份数据。真实 iPhone/iPad 光学效果、性能、书源在线链路、复杂 Java/JS、跨域与完整 Android 功能差分未验收。不会放宽授权或移除既有发行门禁。RC.8 保留。
