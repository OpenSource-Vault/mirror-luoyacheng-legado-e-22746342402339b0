<div align="center">

<img src="ios/Branding/ReaderIcon.webp" width="112" alt="阅读 iOS 应用图标">

# 阅读 · iOS

**Legado for iPhone & iPad**

以 CCSSNE/legado 为基准的原生 iOS / iPadOS 移植项目

![Platform](https://img.shields.io/badge/iOS%20%2F%20iPadOS-17%2B-147EFB)
![Swift](https://img.shields.io/badge/Swift-5.9%2B-F05138)
![License](https://img.shields.io/badge/License-GPL--3.0-blue)
![Status](https://img.shields.io/badge/状态-移植开发中-orange)

[项目介绍](#项目介绍) · [功能概览](#功能概览) · [安装与使用](#安装与使用) · [源码构建](#源码构建) · [开发进展](#开发进展) · [文档导航](#文档导航)

[上游原版](https://github.com/CCSSNE/legado) · [历史发行](../../releases) · [构建记录](../../actions/workflows/ios-ci.yml)

</div>

> [!IMPORTANT]
> 当前是原版一致性移植开发线，**尚未完成全部移植，尚未通过完整真机验收**。历史 RC.1 / RC.2 未签名候选包不代表当前代码，也不能作为原版功能可用或界面一致的证明。

## 项目介绍

阅读（Legado）是一款通过书源规则组织和阅读内容的开放式阅读工具。本项目将 Android 原版的书架、书源、搜索、发现、阅读器、订阅及管理功能移植至 iPhone 和 iPad，采用 Swift、SwiftUI、UIKit 及模块化核心架构。

### 移植原则

- **原版优先**：以 [CCSSNE/legado 固定基准](https://github.com/CCSSNE/legado/tree/aa8819f383933923c4355801420e531aa80482f5) 为唯一功能与界面依据。
- **功能等效**：逐项移植原版页面、菜单、功能、排列、操作流程和数据语义；不擅自删除、替换或增加功能。
- **界面一致**：优先复用原始图标、配色、背景和布局资料。启动图标为用户指定的唯一设计例外。
- **平台适配**：Android 专属 API 由 iOS 可支持的技术实现；无法等效的差异必须明确记录，不以占位入口代替实际功能。
- **真实验收**：代码实现、自动化测试、设备编译、安装运行及 Android 对照验收是不同的完成条件。

本项目不预置第三方书源，不提供内容服务。用户可自行导入可信且有权使用的来源；导入不等于授权脚本执行或网络访问。

## 功能概览

以下为当前源码中已经接入的主要功能，**不表示每一项均达到原版完整等效或已通过最新构建**。

### 四个主要界面

| 书架 | 发现 | 订阅 | 我的 |
| :---: | :---: | :---: | :---: |
| 本地与在线书籍 | 书源分类与搜索 | RSS / Atom | 书源与规则管理 |
| 分组、排序、缓存 | 详情、目录、换源 | 分类、文章、收藏 | 主题、备份、设置 |

### 功能模块

| 模块 | 已接入的功能 | 当前重点差异 |
| --- | --- | --- |
| 书源管理 | JSON、本地文件、网络及二维码导入；预览、编辑、分组、启停与批量操作 | 真实书源完整运行与旧格式兼容 |
| 规则引擎 | CSS、XPath、JSONPath 子集、正则替换、内嵌表达式；受控 JS 与部分 Java 桥接 | Rhino / Java API、复杂组合及网络规则 |
| 在线阅读 | 搜索、发现、详情、目录、正文、书架、换源、缓存 | 动态规则、登录与跨域请求兼容 |
| 阅读器 | 排版、分页、仿真卷页、连续滚动、选字、书签、摘录、净化、简繁转换与正文编辑 | 手势、跨章、选字及原版视觉细节 |
| 本地书籍 | TXT 编码、目录规则、重新分章；EPUB 文本、封面、插图及独立排版预览 | 原版全部格式及版式兼容 |
| 离线缓存 | 章节保存、任务暂停与恢复、缓存管理 | 系统后台任务与完整原版策略 |
| 媒体阅读 | 漫画、音频、TTS、有限视频及时间轴文本 | 原版全部媒体类型及设备行为 |
| RSS 订阅 | 分类、文章规则、正文独立解析、阅读记录、收藏与收藏分组 | HTML、图片、分页、删源后收藏保留 |
| 主题与排版 | 原版六套阅读配色、四套应用主题、十四张阅读背景；自定义主题及阅读样式 JSON 交换 | 外部字体、图片、完整排版配置 |
| 备份与同步 | 本地备份、校验、恢复、可选密码加密及手动 WebDAV | Android 全量备份互通与自动同步 |
| Web 服务 | 本机前台临时授权、七个原版读取接口及有限 MCP 接口 | 原版管理网页、写入、WebSocket 与局域网服务 |

完整功能对照请参阅 [原版一致性验收清单](ios/docs/CCSSNE-PARITY-ACCEPTANCE.md)。具体实现、限制及分批修改记录请参阅 [移植契约](ios/docs/CCSSNE-PORT-CONTRACT.md)。

## 安装与使用

### 系统要求

| 项目 | 要求 |
| --- | --- |
| 设备 | iPhone / iPad |
| 系统 | iOS / iPadOS 17.0 或以上 |
| 设备架构 | ARM64 |
| 应用名称 | 阅读 |
| 当前工程版本 | 1.0.0 · RC.2（开发线） |

### 关于发行包

[GitHub Releases](../../releases) 中已有历史未签名候选包 [RC.1](../../releases/tag/ios-v1.0.0-rc.1) 和 [RC.2](../../releases/tag/ios-v1.0.0-rc.2)。原 Android 归档附件并非 iOS 应用。

历史 IPA 需通过合法、受信任的签名方式安装，并核对对应发行中的 `SHA256SUMS.txt`。当前原版一致性重构尚未形成新的已验收 IPA；不建议将旧 RC.2 视作可正常使用的完整移植版。

### 基本使用流程

1. 在「我的」进入书源管理，导入可信书源 JSON，检查预览后确认保存。
2. 通过书架的搜索入口查询书籍，选择来源并按提示授权请求。
3. 进入书籍详情、目录或正文，将书籍加入书架。
4. 在阅读器菜单中调整排版、背景、翻页方式、净化规则、书签及朗读。
5. 可从书架导入 TXT / EPUB，从订阅界面管理 RSS，并在「我的」进行备份与恢复。

以上为设计使用路径，实际可用性仍以当前构建及真机测试结果为准。复杂书源可能因规则、网络、登录或源站本身的问题无法运行。

## 源码构建

### 环境

macOS、Xcode（支持 iOS 17 及以上 SDK）、Swift 5.9+、XcodeGen、Git。Swift Package Manager 会解析仓库声明的依赖。

```bash
git clone -b legado-E-iOS https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0.git
cd mirror-luoyacheng-legado-e-22746342402339b0/ios

brew install xcodegen
swift test
bash scripts/generate-project.sh
open Reader.xcodeproj
```

在 Xcode 中选择 Reader scheme、模拟器或已配置签名的 iOS 设备。也可执行无签名模拟器编译：

```bash
xcodebuild -project Reader.xcodeproj \
  -scheme Reader -configuration Debug \
  -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build
```

真机安装需合法签名。工程生成脚本会使用 [用户指定原始图标](ios/Branding/ReaderIcon.webp) 生成 AppIcon，不应以 Android 图标覆盖。

## 项目结构

```text
.
├── app/                       # 保留的 Android 代码及原版资料
├── ios/
│   ├── App/                   # iOS 页面、交互与资源
│   ├── Sources/               # 22 个核心 Swift 库模块
│   │   ├── SourceCore/         # 书源与规则数据
│   │   ├── RuleEngine/         # 静态及组合规则解析
│   │   ├── JavaScriptRuntime/  # 受限 JS 执行环境
│   │   ├── JavaScriptBridge/   # JS 兼容桥接
│   │   ├── BookSearchCore/     # 搜索、发现与详情
│   │   ├── TypographyCore/    # 排版及样式配置
│   │   ├── StorageCore/        # 数据库及事务
│   │   └── ...                # 本地书籍、媒体、RSS、备份等
│   ├── Tests/                 # 核心模块回归测试
│   ├── Branding/              # 指定的 iOS 应用图标
│   ├── scripts/               # 生成工程、打包及校验
│   ├── docs/                  # 架构、开发及验收文档
│   ├── Package.swift
│   └── project.yml
├── .github/workflows/ios-ci.yml
├── LICENSE
└── README.md
```

| 分支 | 用途 |
| --- | --- |
| [legado-E-iOS](../../tree/legado-E-iOS) | 默认分支，iOS 原版一致性移植 |
| [main](../../tree/main) | 保留原 Android 仓库历史 |

详细技术说明见 [架构文档](ios/docs/ARCHITECTURE.md)。

## 开发进展

截至 2026-12-06（第二十四批源码），仍处于集中移植与验收阶段，不使用主观百分比作为发行依据。

| 验收事项 | 状态与证据 |
| --- | --- |
| 第二十一批 | [CI 47537343888](../../actions/runs/47537343888)：单元测试、工程生成、模拟器及 ARM64 编译全部通过 |
| 第二十二、二十三批 | [CI 47538556738](../../actions/runs/47538556738)：样式测试原始字符串语法错误导致测试编译失败 |
| 第二十四批 | [CI 47540530229](../../actions/runs/47540530229)：上一语法错误已修正；CSS 属性选择器回归 `testBoundedCSSAttributePredicates` 未通过，模拟器及设备编译未执行 |
| 第二十五批 | [CI 47543098512](../../actions/runs/47543098512)：全量测试、工程生成、模拟器及 ARM64 编译通过 |
| 第二十六批 | 简单 NativeObject 字段、Base64 空值、脱敏预检报告；待集中 CI |
| 真实书源 | 用户样本 464 条，已完成离线结构及规则统计；未完成全部来源的实际执行验收 |
| 真机与界面对照 | 未完成 |
| 正式稳定版 | 未发行 |

### 剩余工作

- 完整书源规则、Java / Rhino 兼容桥接及授权网络执行。
- Web 管理页面、写入事务及 WebSocket。
- RSS 图文渲染、独立收藏存储与备份。
- 外部字体和背景、完整主题配置、书架及媒体交互。
- Android 备份格式互通及原版全功能、全页面真机验收。

每项未完成事项均需说明原因、解除条件、所需资源和实际通过标准，详见 [B01–B10 阻塞清单](ios/docs/CCSSNE-BLOCKERS.md)。

### 原版等效验收硬规则

以 CCSSNE/legado 固定提交 aa8819f 的调用链、UI、功能和数据语义为唯一原版对照。任何声称推进 B01/B02 的 PR，必须附至少一条真实书源的导入成功、搜索非空、目录非空、正文非空及双端对照证据，或明确标注 **仅基础设施，无 E2E**。构建和合成单测通过不能替代真实书源验收。行为差异分为有意安全限制、未移植、近似替代；不把后两类标为完成。不通过端到端门禁不发行稳定版。详见 [E1–E5 验收门禁](ios/docs/CCSSNE-E2E-GATE.md)。

### 未完成功能的强制报告规则

每次开发/PR 必须说明每个尚未关闭的重点功能：对应模块及源码、当前实际调用链、可复现的代码差异或已确认缺口、原实现思路的不足、拟采用的实现路径、依赖与外部阻塞、可测验收条件及当前证据。尚未核实的原因必须标为假设；不能把编译绿、计划、未执行测试或候选提交写成完成功能。问题台账区分有意限制、未移植及近似替代；详细格式见 [未完成能力报告](ios/docs/CCSSNE-UNFINISHED.md)。

### 开发方式

大阶段集中开发，小模块独立实现，统一提交与验收。优先静态检查和单元测试，避免重复小版本及无必要 CI。普通文档提交不触发 iOS CI；正式构建按阶段运行。不得将编译成功等同于原版一致，不提前发布稳定版。

## 文档导航

| 文档 | 内容 |
| --- | --- |
| [原版移植契约](ios/docs/CCSSNE-PORT-CONTRACT.md) | 当前移植基准、分批实现、差异记录 |
| [一致性验收清单](ios/docs/CCSSNE-PARITY-ACCEPTANCE.md) | 功能、页面、规则及真机验收门槛 |
| [剩余问题与解除条件](ios/docs/CCSSNE-BLOCKERS.md) | 未完成原因、解决方案、所需条件与责任 |
| [用户协助清单](ios/docs/CCSSNE-USER-HANDOFF.md) | 暂时搁置的设备验证、资料与授权事项 |
| [桥接契约索引](ios/docs/CCSSNE-BRIDGE-CONTRACTS.md) | 原版方法与 iOS 入口对照 |
| [项目架构](ios/docs/ARCHITECTURE.md) | Swift 模块与数据流 |
| [开发规范](ios/docs/DEVELOPMENT-RULES.md) | 集中式模块化开发原则 |
| [历史开发日志](ios/docs/DEVELOPMENT-LOG.md) | 早期开发及阶段记录 |
| [历史功能矩阵](ios/docs/FEATURE-PARITY.md) | 早期移植参考，不作为当前最终验收依据 |
| [历史发行门禁](ios/docs/RELEASE-GATES.md) | 旧候选发行的构建记录；新版本以当前验收清单为准 |
| [第三方许可证](ios/docs/licenses) | Kanna、QuickJS、ZIPFoundation 等依赖归属 |

## 致谢与许可

本项目为独立的非官方移植，不代表上游官方发行或背书。

- 原版一致性基准：[CCSSNE/legado](https://github.com/CCSSNE/legado)。
- 上游项目：[LegadoTeam/legado](https://github.com/LegadoTeam/legado)。
- 历史代码来源及归属：[luoyacheng/legado-e](https://github.com/luoyacheng/legado-e)。

遵循仓库 [GPL-3.0 许可证](LICENSE)，保留原项目及所有贡献者的版权与归属。第三方依赖遵循各自许可证。候选发行应提供与构建提交对应的源码、许可证、构建证据及校验文件。

<div align="center">

**原版优先 · 功能等效 · 真实验收**

</div>
