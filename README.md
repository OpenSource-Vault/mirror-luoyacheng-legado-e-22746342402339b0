<div align="center">

<img src="ios/Branding/ReaderIcon.webp" width="96" alt="阅读 iOS 应用图标">

# 阅读 · iOS

**Legado for iPhone & iPad**

[开发状态与成果记录](docs/DEVELOPMENT_STATUS.md) · [未来开发路线图](docs/ROADMAP.md) · [使用指南](ios/docs/USER-GUIDE.md) · [许可证](LICENSE)

</div>

> **暂时冻结 · Frozen / Development Paused**
>
> 冻结于 2026 年 12 月 25 日（北京时间）。保留现有功能、在研代码、测试和历史分支。只有项目负责人明确要求恢复开发后，才继续执行路线图。冻结期间不自动推进、构建或发版。

阅读 iOS 是面向 iPhone 和 iPad 的原生小说阅读器。它把 Legado 书源、搜索、目录、换源和离线下载，与本地 TXT / EPUB 阅读、排版和阅读管理放在同一套界面里。长期目标是让读者从找书、导入到断网续读都能保留自己的书库、阅读位置和习惯。

## 版本与平台

| 项目 | 冻结时的状态 |
| --- | --- |
| 运行平台 | iOS 17+、iPadOS 17+。iOS 26 及以上使用原生 Liquid Glass，旧系统提供材质回退 |
| 开发候选 | **1.0.0 RC.13 / Build 37**，手动 Stage E 通过，未发行。构建源码 [`dd752b4`](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/commit/dd752b4cb55a9035c8b921f77ba09aaaf33e75da) |
| 最近公开预发行 | [1.0.0 RC.12 / Build 36](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/releases/tag/ios-v1.0.0-rc.12)，未签名 |
| 接续分支 | `codex/ios-reader-experience-20261225` · [Draft PR #3](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/pull/3)。默认分支 `legado-E-iOS` 仍是较早基线 |
| 上次验证 | [构建和测试记录](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51747824680/attempts/8) 中 Swift 506 项通过、4 项缺外部输入跳过。iPhone 和 iPad 模拟器各 25 项通过。冻结时未重跑 |

## 能用来做什么

| 场景 | 已接入能力 | 验证边界 |
| --- | --- | --- |
| 找书与追更 | 书源导入、编辑、分组、启停与检测，多源搜索、发现、详情、目录、换源、RSS 订阅 | 有快慢源与分页样例，真实来源、登录及复杂脚本待验收 |
| 组织书库 | 书架列表与宫格、分组排序、封面、历史、书签、阅读与听书统计 | 覆盖部分备份恢复和旧数据迁移，签名升级待验收 |
| 阅读与排版 | 分页、滚动、选字复制、正文搜索、净化、简繁转换、主题、字体、页眉页脚和朗读 | 已测长段拖选、四种动效的部分交互及设置逐级返回，真机表现待验收 |
| 本地阅读 | TXT 编码与目录识别、EPUB 重排、插图、表格、注音、原版预览与脚注往返 | 复杂 CSS、非线性脚注和超大文件仍有限制 |
| 离线与迁移 | 单本范围或全本下载、多书批量下载、补缺、导出、备份及手动 WebDAV | 前台离页可继续，重启后可手动恢复。系统可能挂起后台任务，真实断网和同步冲突待验收 |

漫画、音视频、规则任务及本机只读服务已有部分实现。完整支持范围、已知问题与对应测试见[开发状态](docs/DEVELOPMENT_STATUS.md)。请仅使用有权访问的内容和书源。

## 获取与安装

1. 查看[历史预发行](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/releases/tag/ios-v1.0.0-rc.12)或下载 [RC.13 开发验证包](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51747824680/artifacts/17847263462)。Actions 产物有保留期限，可能需要登录。过期后请使用已保存的本地副本，或在恢复开发后按对应源码构建。
2. 解开 Actions 外层 ZIP，保留 IPA 本身。核对 `BUILD-INFO.txt` 和 `SHA256SUMS.txt`。本次文件名为 `Reader-iOS-dev-dd752b4cb55a-unsigned.ipa`，同版本号的早期开发包内容不同。
3. 设备安装需要合法签名和匹配的描述文件。覆盖安装前先备份，并确认签名及应用身份兼容。未验证签名安装及旧版覆盖升级。
4. 首次使用可从书架导入本地书籍，或先导入获授权的书源，再搜索、查看目录和阅读。发现页左上方可切换至订阅。

## 架构与仓库导航

原生界面使用 SwiftUI 和 UIKit。Core Text 负责分页测量和绘制，TextKit 处理连续阅读及选区，WebKit 用于受控网页场景。Swift Package Manager 管理核心模块，SQLite 保存书库、进度和离线内容。Kanna、ZIPFoundation 和 QuickJS-Swift 分别提供文档解析、归档和脚本运行能力。

| 路径 | 用途 |
| --- | --- |
| [docs/](docs/) | 冻结状态、恢复入口和后续执行顺序 |
| [ios/App/](ios/App/) · [ios/Branding/](ios/Branding/) | 应用入口、页面、系统交互、资源目录和主图标原稿 |
| [ios/Sources/](ios/Sources/) · [ios/Package.swift](ios/Package.swift) | 领域模块、依赖和 SQLite 系统库适配 |
| [ios/Tests/](ios/Tests/) · [ios/UITests/](ios/UITests/) | 包测试、夹具与两类模拟器交互回归 |
| [ios/project.yml](ios/project.yml) · [ios/scripts/](ios/scripts/) · [.github/workflows/](.github/workflows/) | 工程生成、静态检查、验证、打包和发行门禁 |
| [ios/docs/](ios/docs/) | 既有设计规范、上游契约、版本记录、证据与依赖许可 |
| [app/](app/) · [modules/](modules/) · [gradle/](gradle/) | 保留的 Android、书籍、Rhino、Web 模块与构建体系。iOS 使用独立工程 |

## 从源码运行

以下是恢复开发后的本地复现方法。使用 macOS、Git、Python 3、Xcode 26 及 iOS 26 SDK、对应模拟器运行时、XcodeGen 和 librsvg。编译 SDK 与最低运行系统分开管理。上次验证环境为 Xcode 26.3、Swift 6.2.4、SDK 26.2。

```bash
git clone --branch codex/ios-reader-experience-20261225 https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0.git
cd mirror-luoyacheng-legado-e-22746342402339b0/ios
brew install xcodegen librsvg
bash scripts/generate-project.sh
open Reader.xcodeproj
```

在 Xcode 选择 `Reader` 和 iPhone 或 iPad 模拟器，运行应用。需要复现上次验证时，在独立工作树使用上表的完整构建提交。`swift test` 在 `ios/` 下执行核心模块测试。界面测试另用 `ReaderNavigation` 方案，详见[测试流程](.github/workflows/ios-ci.yml)。日常文档工作无需构建。

## 恢复开发

收到明确恢复指令后，先读[开发状态与成果记录](docs/DEVELOPMENT_STATUS.md)，核对分支、未提交变更、IPA 摘要及测试边界，再按[未来开发路线图](docs/ROADMAP.md)的 R0、R1 接续。保留现有应用身份和数据，不自动合并、打标签或发行。

## 来源与许可

沿用 [GPL-3.0 许可证](LICENSE)。保留 Android 历史、原作者及第三方归属，依赖许可见 [ios/docs/licenses](ios/docs/licenses/) 和 [CryptoJS 许可](ios/Sources/JavaScriptRuntime/Resources/cryptojs.LICENSE.txt)。书源行为以 [CCSSNE/legado 固定快照](https://github.com/CCSSNE/legado/tree/aa8819f383933923c4355801420e531aa80482f5) 为基准。另见[参考实现记录](ios/docs/REFERENCE-IMPLEMENTATIONS.md)与[界面规范](ios/docs/USER-FIRST-UI.md)。
