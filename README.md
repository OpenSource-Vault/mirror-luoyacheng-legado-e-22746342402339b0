# 阅读 · iOS / iPadOS

Legado-E（阅读 Sigma）的 Swift 原生移植候选版，面向 iPhone 和 iPad。

**当前源码版本：1.0.0 RC.2（候选构建）。** 候选发行开发线，不代表 Android 原版功能完全等价或已通过真机验证。是否已有可下载 IPA，以实际 Releases 和构建记录为准。

[候选发行](../../releases) · [CI 构建](../../actions/workflows/ios-ci.yml) · [使用指南](ios/docs/USER-GUIDE.md) · [已知限制](ios/docs/FEATURE-PARITY.md) · [发行门禁](ios/docs/RELEASE-GATES.md)

## 功能概览

| 功能 | 当前源码实现 |
|---|---|
| 书源与订阅源 | JSON 导入导出、编辑、分组、启停；静态规则子集 |
| 在线小说 | 授权静态搜索、发现、详情、目录、正文、换源及只读评论扩展 |
| 小说阅读 | 原生排版、分页、字体背景、进度、书签、净化与简繁转换 |
| 本地书籍 | TXT 编码/分章、EPUB 2/3 文本、封面及独立插图 |
| 离线阅读 | 按章节永久保存、前台暂停与恢复、书架管理 |
| 漫画与听书 | 同源图片、横纵浏览、有限音频文件播放、系统 TTS |
| 视频及时间轴 | 有界 MP4/MOV、SRT/VTT、LRC、JSON 定时评论 |
| 订阅 | RSS 2.0/Atom、静态规则、分类、未读、收藏 |
| 备份 | 本地逻辑备份、预览/校验/恢复、手动 WebDAV |
| 外观与诊断 | 四栏导航、宽屏侧栏、主题、缓存管理、会话日志 |

不预置第三方来源，不自动执行导入书源的脚本；仅使用合法授权内容。

## 安装与构建

iOS / iPadOS 17 或以上，ARM64 设备。Releases 中若存在 Reader-iOS-1.0.0-rc.1-unsigned.ipa，则为未签名候选包，不能直接安装，需自行合法签名。校验 SHA256SUMS.txt。

macOS 安装 Xcode 和 XcodeGen：

    cd ios
    swift test
    ./scripts/generate-project.sh
    open Reader.xcodeproj

RC.1 已完成预发行；RC.2 在 F 自动化门禁通过后发布独立未签名候选包（不能直接安装）。正式稳定版仍需真机与完整兼容验收。详见 [F 状态](ios/docs/STAGE-F-STATUS.md) 和 [延期功能](ios/docs/DEFERRED-PARITY.md)。

## 开发与许可

22 个独立 Swift 核心模块，源码位于 [ios/Sources](ios/Sources)，界面位于 [ios/App](ios/App)。详见 [架构](ios/docs/ARCHITECTURE.md) 与 [路线图](ios/docs/ROADMAP.md)。

开发分支 legado-E-iOS。原 Android [main](../../tree/main) 保留，基准提交 8b87c5aba4df91c39a3a0939a68a1180b9f2ee1c。应用名称“阅读”，采用用户提供的阅读 read 图标（无外部留边，iOS 系统圆角）。

[GPL-3.0](LICENSE)，保留 Legado-E 及上游 Legado 贡献者归属；第三方许可证见 [ios/docs/licenses](ios/docs/licenses)。候选发行对应源码由相同 tag 提供。未声称上游官方背书。

## 全功能移植 A–F

目标以 LegadoTeam/legado 为完整功能权威，当前 F 入口候选，尚未等效功能延期至 F 后。详见 [开发规范](ios/docs/DEVELOPMENT-RULES.md)、[路线图](ios/docs/ROADMAP.md)、[上游基准](ios/docs/UPSTREAM-BASELINE.md)、[源码索引](ios/docs/UPSTREAM-INVENTORY.md)、[契约索引](ios/docs/UPSTREAM-CONTRACTS.md)、[功能矩阵](ios/docs/FEATURE-PARITY.md)、[UI规范](ios/docs/UI-DESIGN.md)、[测试计划](ios/docs/TEST-PLAN.md)、[兼容性](ios/docs/COMPATIBILITY.md)、[开发日志](ios/docs/DEVELOPMENT-LOG.md)。


## 当前移植基准变更（RC.2 不作为可用验收）
用户真机反馈导入失败、界面不一致。后续唯一依据为 [CCSSNE/legado](https://github.com/CCSSNE/legado/tree/aa8819f383933923c4355801420e531aa80482f5)。以完整原版可观察功能、布局与交互为标准，详见 [移植契约](ios/docs/CCSSNE-PORT-CONTRACT.md)。
