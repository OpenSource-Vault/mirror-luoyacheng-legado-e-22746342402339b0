<div align="center">

<img src="ios/Branding/ReaderIcon.webp" width="112" alt="阅读 iOS 应用图标">

# 阅读 · iOS

**Legado for iPhone & iPad**

以 CCSSNE/legado 为基准的原生 iOS / iPadOS 移植项目

![Platform](https://img.shields.io/badge/iOS%20%2F%20iPadOS-17%2B-147EFB)
![Swift](https://img.shields.io/badge/Swift-5.9%2B-F05138)
![License](https://img.shields.io/badge/License-GPL--3.0-blue)
![Status](https://img.shields.io/badge/状态-恢复移植开发-orange)

[项目介绍](#项目介绍) · [功能概览](#功能概览) · [安装与使用](#安装与使用) · [源码构建](#源码构建) · [开发进展](#开发进展) · [文档导航](#文档导航)

[上游原版](https://github.com/CCSSNE/legado) · [历史发行](../../releases) · [构建记录](../../actions/workflows/ios-ci.yml)

</div>

> [!IMPORTANT]
> 当前是原版一致性移植开发线，**尚未完成全部移植，尚未通过完整真机验收**。历史 RC.1 / RC.2 未签名候选包不代表当前代码，也不能作为原版功能可用或界面一致的证明。


> [!WARNING]
> **项目已恢复移植开发（2026-12-06）。** C62–C63 已通过 PR #1 合入默认 `legado-E-iOS`（合并提交 `2763b0f`），进入 C64 候选。历史 C61 暂停快照保留作追溯；未完成完整 iOS 验收，不发行。另一个开发环境的本地 `0797a179c` 尚未推送，不能视为已合并。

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

## 开发进展与暂停快照

记录日期：2026-12-06。**项目状态：已恢复开发，未达到完整移植或发行条件。** 以下 C61 数据为历史暂停快照。 当前不使用主观百分比衡量完成度；以下状态以提交、CI 和验收文档为准。

### 当前代码与构建证据

| 项目 | 当前状态 | 证据 / 说明 |
| --- | --- | --- |
| 原版基准 | 固定 | [CCSSNE/legado `aa8819f383933923c4355801420e531aa80482f5`](https://github.com/CCSSNE/legado/tree/aa8819f383933923c4355801420e531aa80482f5)，仍是唯一产品功能与 UI 基准 |
| 历史暂停点 | C61 | `legado-E-iOS`，提交 [`59914e35f65fa725a0ad7aa7329ec8bd85597db1`](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/commit/59914e35f65fa725a0ad7aa7329ec8bd85597db1)（C61） |
| 最近已核实的完整 iOS CI（C61） | <badge color="success">通过</badge> | [CI #117](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/47612331337)：Swift 测试、工程生成、无签名模拟器构建、ARM64 iOS 设备构建通过 |
| Release 门禁 | <badge color="warning">未通过 / 未执行</badge> | CI #117 的 `publish-candidate` 被跳过；没有通过 Stage F 的发行审计与 IPA 证据门禁 |
| 可安装 IPA | 未确认 | 当前通过的是无签名设备构建，不等于已签名、可安装 IPA；真机安装与运行未验收 |
| 真实书源 E2E | 未完成 | 没有 Android/iOS 同源真实运行证据；用户 464 条书源只有离线结构统计，不代表逐条可用 |
| UI 对照 | 未完成 | 尚未完成原版 Android 与 iPhone/iPad 的全页面、菜单、手势和状态对照 |
| 稳定版 | 未发行 | 不得把历史 RC.1 / RC.2 未签名候选包视为本次代码的完整可用版本 |

### 恢复后的进展

- C62–C63：网络执行器迁移、RSS 授权事务、HLS 代理撤销检查，PR #1 已合并。其 Test Build 为通用构建，并非完整 iOS CI。
- C64：媒体加载异步交付检查与已加载 HLS 播放器撤销处理，集中 Stage E 验证待执行。详细见 [C64 记录](ios/docs/C64-INTEGRATION.md)。

### 已完成到暂停点的工程工作

- **C55–C57：** 脚本授权检查、DOM 文本与实体处理修正、目录/正文分页上下文及请求选项传递。
- **C58–C60：** 主要网络调用链的授权上下文收紧、脚本状态提交与撤销的进程内同步、分页结果不再被二次当作脚本执行；仍有其他网络出口、跨进程事务及动态运行时缺口。
- **C61：** 新增类型化 `SourceRequestExecutor`；主要页面/音频/视频及认证 HTTP 路径进一步统一授权；移除具体 HTTP transport 的 nil-lease 回退；生产脚本登录入口要求 lease；增加应用层观察到的响应体共享字节预算。该预算**不覆盖** socket 实际流量、所有重定向正文、WebKit 子资源或所有独立下载出口。
- **CI #117：** 对当前 C61 提交完成 Swift 测试、XcodeGen 工程生成、无签名模拟器和 ARM64 设备构建。该结果只证明这几项自动化检查通过，不证明完整功能等效。

### 尚未解决的核心问题

以下按恢复开发后的优先级排列。细项、源码入口和历史候选记录以各专项文档为准。

| 优先级 | 问题 | 当前缺口与下一步 | 关闭条件 |
| --- | --- | --- | --- |
| P0 / E1 网络授权闭环 | 尚未证明全仓所有网络出口都强制经过授权租约；仍有旧 nil/独立入口、Cookie 持久代际与清理边界、在途请求取消、WebKit 子资源、额度统一等缺口 | 恢复后先做全仓网络出口静态审计，逐个迁移 RSS、后台刷新、规则订阅、朗读、外部下载、WebKit 等入口；补真实 URLSession 重定向/慢响应测试及真机检查 | 无未授权旁路；撤销/过期时不再交付结果且清理会话；请求、并发、字节预算覆盖范围有可验证定义；所有测试通过 |
| P0 / E2 JS 与 DOM 兼容 | 已有 QuickJS + Kanna 的受限 Jsoup/DOM 句柄、部分选择器和桥接，但不等同完整 Rhino/Java/Jsoup | 逐方法对照原版 `JsExtensions`、`AnalyzeRule`、`AnalyzeUrl`；补 Java 对象、集合、回调、异常、作用域、复杂 JS/DOM 生命周期和选择器语义；不得用“同名方法”推断等效 | 每个高频桥接方法有契约测试；至少 3 条真实书源 Android/iOS 同输入差分通过 |
| P0 / E3 AnalyzeUrl | 已实现有限内嵌表达式、`option.js`、部分编码、请求选项和 GET 重试；完整词法、表达式、编码及动态请求语义仍有差异 | 补 regex/template 等词法场景、完整 query/form 编码、动态 header/body、发现/详情/目录/章节 URL 选项、retry/WebView 及动态分页持久化重放；对照 Android 生成的 method/URL/headers/body | 固定输入下 Android 与 iOS 请求描述一致；非法、越权、过期及异常路径均有测试 |
| P0 / E4 真实书源端到端 | 尚无真实源双端 E2E | 先选择至少 5 条可访问、无需提供账号密码的代表性 HTTPS 源；逐条完成导入→授权→搜索→详情→目录→正文，并记录脱敏结果和失败归因 | 至少 5 条真实源有 Android/iOS 同版本、同输入、同结果记录；失败区分源站失效、需登录、网络限制和实现缺口 |
| P0 / E5 兼容性扩展 | 尚未根据 E4 的真实差异完成扩展与回归 | 根据差分补齐高频 Java/JS 对象、登录、webJs、网络规则；再逐步扩展至用户的 464 条来源，按可达/失效/需授权/规则不兼容分类 | 真实源回归通过；464 条来源有逐条分类报告，不能把源站失效误报为移植缺陷或反之 |
| P0 UI 原版一致性 | SwiftUI/UIKit 与 Android View 系统存在度量和行为差异；未完成逐页面对照 | 从固定 Android 基准提取页面、菜单、入口和状态清单；使用同尺寸、语言、字号、主题截图与录屏，对照 iOS 模拟器和真机 | 页面、排列、文字、图标、菜单、空/错误状态、操作流程逐项验收；不可避免的平台差异单独记录 |
| P1 Web 管理 | 已有有限本机读取接口；原版 Web 前端、写入路由、WebSocket 搜索/调试等未完整移植 | 复用上游网页资源，补齐 ReturnData/路由契约、认证、CSRF/Origin/Host 校验、事务、WebSocket 与局域网授权 | 浏览器端原版主要任务可用；未授权拒绝、写入冲突回滚、生命周期测试通过 |
| P1 RSS | HTML/图片、单 URL、连续分页与删除源后收藏保留等仍不完整 | 收藏数据独立存储并纳入备份；补图文、分页、重新订阅去重及安全 Web 内容渲染 | 删除/重导入/备份恢复不丢收藏、不重复；图文和阅读记录与原版对照 |
| P1 主题与阅读器 | 外部字体/背景、EInk、完整配置字段、分页/手势和部分提示行为未完整等效 | 补资源导入、沙盒索引、字体注册、配置导入导出；按设备实测滚动、仿真、跨章、选字、书签等 | 原版配置字段保留；核心阅读行为和页面逐项对照通过 |
| P1 书架与媒体 | bitmask 分组、批量换源、封面/自动更新及漫画、音频、视频、EPUB 全格式仍有未核实项 | 对照原版 Book/BookGroup 和媒体调用链；准备合法 TXT/EPUB/漫画/音频/视频夹具，验证后台与缓存 | 各类型核心流程通过；平台不支持项单列，不宣称完整移植 |
| P1 备份与同步 | 本地备份及手动 WebDAV 不等于 Android 全量格式和自动同步 | 用测试 Android 实例生成脱敏备份，补齐 schema、加密、冲突、回滚及版本迁移 | Android/iOS 双向互导书架、书源、规则、样式、进度和收藏；损坏/断网恢复安全 |

详细阻塞和资源条件：[B01–B10 阻塞清单](ios/docs/CCSSNE-BLOCKERS.md)；逐项源码缺口：[未完成能力报告](ios/docs/CCSSNE-UNFINISHED.md)；桥接方法：[桥接契约索引](ios/docs/CCSSNE-BRIDGE-CONTRACTS.md)；功能页面对照：[一致性验收清单](ios/docs/CCSSNE-PARITY-ACCEPTANCE.md)。

### 暂停快照与恢复顺序

**暂停时保持原样：** 不回滚 C61，不改默认分支，不删除历史发行，不继续触发 Actions。暂停仅表示停止后续开发，不代表代码已冻结为可用稳定版。

恢复开发时按以下顺序一次性集中推进，避免重复拆小版本：

1. 重新读取本 README、`CCSSNE-BLOCKERS.md`、`CCSSNE-UNFINISHED.md`、`CCSSNE-E2E-GATE.md`，并核对分支最新提交和 CI 状态；若分支已变化，以实际最新代码为准。
2. 先完成 E1 网络出口全量审计与授权/撤销闭环，再完成 E2 DOM/JS 兼容、E3 AnalyzeUrl 请求差分；每一组集中修改后统一执行静态检查和单测。
3. 准备 Android 原版运行环境及脱敏真实源样本，完成至少 3 条 E2 差分和至少 5 条真实源 E2E；之后扩展到 464 条来源。
4. 并行收尾 UI、Web、RSS、主题/阅读器、书架/媒体、备份互通，逐页、逐模块验收。
5. 所有门禁证据齐全后，再在**同一最终提交**执行完整 CI、模拟器构建、ARM64 构建、签名/安装验证、发行审计、IPA 打包、SHA-256 校验和 Release。不能提前跳过 Stage F 或把无签名构建当作安装包。

### 恢复时需要的环境与资料

- **开发构建：** macOS + Xcode（含 iOS 17+ SDK）、Swift 5.9+、XcodeGen、可用的 GitHub Actions macOS runner。
- **Android 对照：** 能运行固定基准提交的 Android 环境（模拟器或设备）及可复现的原版测试数据。
- **iOS 验收：** iPhone/iPad 真机和合法签名/测试分发方式。无需在仓库或聊天中提供 Apple ID 密码、证书私钥或个人 Token。
- **书源验收：** 5 条以上可访问的代表性来源；用户 464 条原始 JSON 保存在本地，不上传公开仓库。需要登录的来源由用户在设备内自行授权。
- **备份互通：** 无隐私的 Android 测试备份样本；若没有，开发侧可从测试实例生成。
- **UI 对照：** 固定 Android 版本截图/录屏、设备尺寸、字号、语言、主题等同条件记录。

### 发行纪律

当前 CI #117 只证明单元测试、工程生成和两种无签名构建通过。它没有证明真实书源、完整 UI、真机安装或 E1–E5 验收通过，且 `publish-candidate` 被跳过。**恢复后仅在集中阶段触发验证，不提前发行。** 必须先满足 [E1–E5 验收门禁](ios/docs/CCSSNE-E2E-GATE.md)，再考虑候选包；不得为了得到 Release 而降低门禁。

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
