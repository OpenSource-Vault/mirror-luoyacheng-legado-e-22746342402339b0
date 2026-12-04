# 阅读 · iOS

本分支 **legado-E-iOS** 是 Legado-E（阅读 Sigma）的 iOS/iPadOS 原生移植开发线。当前为 0.4.6 WebView 与兼容开发阶段，不是可完整阅读的版本。

- 原版 Android 保留在 [main](../../tree/main)，基准提交 `8b87c5aba4df91c39a3a0939a68a1180b9f2ee1c`。
- 应用名称：阅读；保留原版图标；最低 iOS 17；SwiftUI + UIKit + 独立 Swift 模块。
- iOS 源码位于 [ios/](ios/)，原版 Android 文件留作参考，不在本开发线上改造。
- 目标：先实现基准版本功能等价，1.0.0 后再引入增强功能。不预置第三方书源。
- [路线图](ios/docs/ROADMAP.md) · [功能对照](ios/docs/FEATURE-PARITY.md) · [架构](ios/docs/ARCHITECTURE.md)

## 开发
macOS 安装 Xcode 和 XcodeGen。执行 `cd ios && swift test && ./scripts/generate-project.sh`，打开 `Reader.xcodeproj`。真机签名需自行配置。当前包含工程、书源/订阅 JSON 导入、SQLite 保存（源、书籍、章节数据接口）、基础界面和独立 HTTP 网络核心；新增离线 CSS/XPath/JSONPath/Regex 兼容子集与规则调试页；新增受限离线 JavaScript 调试及基础工具；尚未实现在线搜索、书源自动脚本执行和正文阅读。

## License
GPL-3.0；保留原项目归属及许可证。仅使用合法授权内容。原版说明见 main 分支。

阅读 iOS：新增受限、手动书源登录（同源 HTTPS）和渲染内容诊断；尚不支持自动书源脚本或跨站登录。

阅读 iOS 0.5.1：书源/订阅源管理、启停、分组、批量操作、JSON 编辑与导入导出。未开放在线搜索。

阅读 iOS 0.5.2：新增明确授权的静态多书源在线搜索，暂不执行 JS 或自动复用登录 Cookie；在线详情与目录待后续。

阅读 iOS 0.5.4：静态发现分类、书籍详情与单页目录、手动封面加载及本地书架；正文阅读、动态和多页目录未完成。

阅读 iOS 0.5.6：保守跨源合并、手动换源、静态书源检测；正文阅读及真实书源兼容仍待开发和验收。

阅读 iOS 0.6.2：新增静态正文解析、可清理章节缓存及 Core Text 原生分页；阅读进度持久化、排版设置与复杂内容规则待后续验收。

阅读 iOS 0.6.4：阅读主题与排版设置、章节进度自动保存、继续阅读、书签和目录跳转初版。
阅读 iOS 0.6.6：纯文本正文净化、简繁转换、受限多页正文及只读评论扩展；完整原版评论、任意正则及真机仍待完善。