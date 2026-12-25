# 阅读 iOS 开发状态与成果记录

**冻结日期 2026-12-25（北京时间） · Frozen / Development Paused**

项目暂停，保留开发成果。只有项目负责人明确要求恢复时，才执行[路线图](ROADMAP.md)。旧文档中的“继续开发”“下一步构建”及历次单独发行授权仅描述当时情况。当前停在 RC.13 的 Stage E 开发验证完成、真实来源与设备验收尚未完成的位置。

[项目入口](../README.md) · [上次工程交接](../ios/docs/CODEX-RESUME.md) · [20 张参考图、15 项小说能力及 V01–V24 验收记录](../ios/docs/READER-EXPERIENCE-20261225.md) · [未来路线图](ROADMAP.md)

## 1. 从哪里恢复

| 对象 | 冻结快照 |
| --- | --- |
| 工作分支 | `codex/ios-reader-experience-20261225`，[Draft PR #3](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/pull/3) 指向 `codex/ios-legado-completion` |
| 冻结整理前本地及远端最新 SHA | [`0decfdfd90278e8c34f3739006cbd76990a02cf3`](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/commit/0decfdfd90278e8c34f3739006cbd76990a02cf3)，此前的交接提交。相对下面的构建提交只改了三份 Markdown |
| 最新验证包源码 | [`dd752b4cb55a9035c8b921f77ba09aaaf33e75da`](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/commit/dd752b4cb55a9035c8b921f77ba09aaaf33e75da)，1.0.0 RC.13 / Build 37，手动 Stage E，`build_device=true` |
| 上一层集成分支 | [Draft PR #2](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/pull/2)，`4f8f69f416567c269e6926c7f7bbf80e82d1ecdb` → 默认分支 `legado-E-iOS` 的 `d69256dfb8af4bf0953e67b97af237207656d441`。未合并，勿从旧基线重做 |
| 公开可追溯版本 | [RC.12 / Build 36](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/releases/tag/ios-v1.0.0-rc.12) 为最近公开的未签名预发行。RC.13 尚未发行，未确认任何版本在本次用户设备上的可用性 |
| 工作现场 | 整理前一个工作树，已跟踪变更、未跟踪文件和 stash 均为空。忽略目录 `ios/.build/` 为本地构建与依赖缓存。未发现需要另存的在研源码。原有分支、历史和输出均保留 |
| 暂停范围 | 停止功能开发、循环推进和构建。核查时无活动线程目标或关联自动化，无待接管的 iOS 构建。未改工作流、触发标记、资源、依赖、应用身份或数据库 |

冻结文件随单独的文档提交保存。其 SHA 在提交后由 Git 产生，以上表中的整理前 SHA 为父提交。完整克隆可直接定位本文件首次加入的冻结提交，并将其与当前 HEAD 和构建源码分别核对。

```bash
git status --short --branch --untracked-files=all
git rev-parse HEAD
git log --diff-filter=A -1 --format=%H -- docs/DEVELOPMENT_STATUS.md
git diff --name-only dd752b4cb55a9035c8b921f77ba09aaaf33e75da HEAD
```

冻结时最后一条命令应只列出 Markdown。若出现功能代码，先判明后续工作来源，保留差异。工作区外层的 `outputs/dd752b4cb55a/` 留有 IPA、构建清单、摘要、日志、模拟器压缩包和 `screenshots/`。这些文件不随 Git 克隆分发，勿提交本机路径、签名材料、私有书源或用户书库。

## 2. 产品目标与需求沿革

| 时期 | 留下的决策 |
| --- | --- |
| Android 语义基线 | 延续 Legado 的书源、小说、资料与阅读操作。固定 [CCSSNE/legado aa8819f](https://github.com/CCSSNE/legado/tree/aa8819f383933923c4355801420e531aa80482f5)，以[移植契约](../ios/docs/CCSSNE-PORT-CONTRACT.md)和[差异清单](../ios/docs/DEFERRED-PARITY.md)追踪字段和能力。社区快照不自动替换基线 |
| 早期 A–F 与 C 系列 | 搭建模块、规则、受控脚本、网络、迁移、媒体和构建门禁。[历史路线图](../ios/docs/ROADMAP.md)、[开发日志](../ios/docs/DEVELOPMENT-LOG.md)、[兼容记录](../ios/docs/COMPATIBILITY.md)保留原始范围。E4/E5 聚焦有权访问的真实来源，E6 外围能力继续保留 |
| 预发行与用户反馈 | 从导入失败、空书架、分组和封面，推进到阅读、离线与导航。[RC.11](../ios/docs/RC11-RELEASE-NOTES.md) 后发现一级工具栏问题，[RC.12](../ios/docs/RC12-RELEASE-NOTES.md) 专项修复。保留[原 README 的完整历史计划](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/blob/0decfdfd90278e8c34f3739006cbd76990a02cf3/README.md) |
| PR #2 与 PR #3 | 在同一原生产品内结合网络小说和本地阅读。PR #2 补分组下载和滚动定位。PR #3 承接 `a345254` 候选，按文字和 IMG_6542–6561 调整五标签、玻璃工具、阅读设置、订阅、统计与备份。参考名 iEDN / iEDEN / Reading 未强行归一到 Reeden |
| 最后增量 | `5a116aa` 长拖复制、`585ac42` 慢源取消、`033b6db` 翻页、`772a92e` EPUB、`613c4e9` 主题、`dd752b4` 可见文字及选区布局。完成集中验证后暂停，保留全部未验收项 |

## 3. 功能台账

✅ 已完成并验证，仅覆盖所列场景。🟡 部分完成，已有可用子集。🔵 已实现但未验证，具备代码路径，缺对应运行证据。⚪ 尚未开发。🔴 存在问题或阻塞。不同层级分行记录，不计算整体百分比。路径以 [ios/](../ios/) 为根，模块位于 `Sources/`，页面位于 `App/`，测试位于 `Tests/` 和 `UITests/`。

| 状态 | 能力和证据 | 实现位置与剩余边界 |
| --- | --- | --- |
| ✅ | 书源 JSON 读写、分组、启停、旧字段和未知字段往返，导入事务回读。有 SourceCore、StorageCore 测试 | `OriginalSourceImport`、`SourceManagement`、`SQLiteSourceStore` |
| 🔵 | 文件、剪贴板、网络、分享口令、相机二维码等导入入口，书源编辑、批量检测、更新预览和记录 | `MainSourceImportView`、`SourceManagerView`、`SourceCheckView`、`SourceQRImportView`。各权限、故障和设备组合未完整实测 |
| 🟡 | CSS、XPath、JSONPath、正则、请求模板、JavaScript 和登录有受限实现。保留诊断、脚本状态和明确授权 | `RuleEngine`、`SourceScriptSession`、`WebLoginCore`、`RuleDebugView`。静态桥接清单 157 项，69 项仅名称匹配，标记等价测试 0 项，不能据此推断 Android 兼容率 |
| ✅ | 快慢源中途停止保留已完成项，重搜隔离旧响应，进入两章详情再返回仍是两条新结果。两端通过 | `BookSearchView`、`SearchCoordinator`、`SearchTests`。使用隔离夹具 |
| 🟡 | 多源、精准、范围筛选、排序、结果合并，详情封面、作者、简介、分组、来源、目录和试读 | `BookSearchCore`、`BookDetailView`、`ChapterPreview`。试读后入架、长列表回位和多图床刷新待测 |
| ✅ | 发现分类反复进退、切源、与订阅分别保留筛选。缓存文章、分类返回与收藏已测 | `DiscoverSubscriptionHub`、`ExploreView`、`FeedReaderView`、`DiscoverSubscriptionNavigationTests` |
| 🟡 | RSS / Atom、内容与规则订阅、更新回退、文章缓存、收藏分组 | `RSSCore`、`RuleSubscriptionCatalog`、`RuleSubscriptionView`。联网刷新、图片、动态正文、翻页与删源重加待验 |
| ✅ | 生成 HTML / JSON 等样例贯通导入、搜索、详情、目录、分页正文、入架、书签、进度、下载、清缓存和离线重开 | `SourceChainTests`、`ReadingJourneyTests.testImportThroughOfflineReopen`。只证明列出的样例 |
| 🟡 | 普通及脚本目录分页、动态章节、正文衔接、刷新、预加载和换源。支持同书校验、卷章匹配、唯一段落定位、歧义选章 | `BookDetail`、`ChapterContent`、`SearchGrouping`、`ParagraphAnchor`。保留原书及下载，不把旧批注强套到新正文。真实换源回滚和封面迁移待验 |
| ✅ | 多书从各自当前章或全书建批，按分组与关键词继续或取消，暂停、配额等待、离页、重开和补缺。保留已存正文 | `BatchDownloadActivity`、`ReaderCacheExportView`、`OfflineBatchRunner`。两端 UI 与合成万章测试通过 |
| 🟡 | 单书范围、全本任务、暂停重试和重启续传。跳过卷名及受限章节，按实际入库量计数 | `OfflineDownloadView`、`OfflineDownloader`。重启由用户继续。真实全书、锁屏及后台切换待验，iOS 可挂起进程 |
| 🟡 | 书架列表与宫格、分组、手动及自动排序、搜索、批量管理、封面、刷新、阅读记录、书签和摘录 | `LocalShelfView` 位于 `BookDetailView.swift`，另见 `BookGroupingView`、`ShelfBatchRefreshView`、`ReaderAnnotationView`。多组同书、历史分组掩码和大库仍需回归 |
| ✅ | 历史整行续读、进度滑块位置提交、选区不误翻、分页第二页与滚动页跨段长拖复制。独立样文按 UTF-16 范围切片，核对含换行和表情的实际剪贴板摘要 | `ChapterReaderView`、`OriginalInlineSelection`、`OriginalNativeReadingModes`、`ReaderTextSelection`。回读仅启用在模拟器专用样本 |
| ✅ | 滚动首行与行内位移、工具浮层不移文、改字号、旋转、邻章返回和重启定位。圆纹快点与重开，直纹、碎片、渐隐跨章往返及章内双向绘制 | `ReadingState`、`ReaderPageTurnSurface`、`ReaderNavigationTests`。单书可独立设翻页方式 |
| 🟡 | 系统仿真、滑动等旧模式，触控区、自动翻页、目录正逆序与顶底定位、正文搜索和编辑、字典、替换净化、简繁转换 | `ReaderInteractionSettings`、`ReaderTextToolsView`、`CleanupSettingsView`。完整长目录、跨页拖选与系统中断待验 |
| ✅ | TXT 编码、UTF-32、分章规则及 EPUB 分节锚点、结构化重排、重建导出有样例。双端两节 EPUB 原版表格、注音、跨节脚注往返后重排页保持 | `TXTImporter`、`EPUBImporter`、`EPUBReflow`、`EPUBExporter`、`EPUBOriginalPreviewView`。原版只允许书内线性阅读顺序页面，禁脚本 |
| 🟡 | 字体导入、主题样式库、字号间距、缩进边距、页眉页脚、章节插图与原文件导出 | `ReaderFontLibrary`、`TypographyCore`、`ReaderLayoutSettingsContent`。复杂 CSS、非线性注释、跨列表格、字体可移植性和全部样式作用域仍有差距 |
| ✅ | 应用主题六个二级入口、深色重启，阅读背景色卡、日夜往返恢复纸张、整页预览与逐级返回。TXT / 字典多选菜单和 TTS 指定行删除回归通过 | `AppearanceSettingsView`、`ReaderLiveLayoutPanel`、`OriginalTXTTOCRuleView`、`OriginalDictionaryView`、`HTTPSpeechView` |
| ✅ | 阅读与听书独立计时、午夜拆分、零记录日、连续天数、旧历史保留及备份测试。有今日目标、7/30/90 天趋势和单书记录 | `ReaderActivity`、`ReadingStatisticsView`、`ReaderActivityClockTests`。旧进度不虚构时长，播放中断和后台仍须实机确认 |
| 🟡 | 系统与 HTTP 朗读、音频、漫画、视频、字幕、HLS、章评及按唯一段落匹配的气泡 | `SpeechReaderView`、`AudioCore`、`ComicCore`、`VideoCore`、`HLSLoopback`、`ChapterReviewView`。有解析与计划测试，未覆盖所有编解码、音频路由、评论协议或真实媒体 |
| ✅ | 本地备份 v1/v2、空备份、冲突拒绝、统计恢复和离线缓存隔离有回放验证 | `StorageCore`、`BackupCore`、`BackupTests`、`ReaderActivityTests`。v1 导入保留已有统计，v2 携带活动 |
| 🔵 | 存储分类清理界面、真实 WebDAV 目录及上传回读、进度交换、图标切换、快捷指令和本机服务的设备操作 | `StorageManagementView`、`BackupSettingsView`、`BookProgressTransferView`、`ReaderAlternateIconSettingsView`、`ReaderShortcuts`、`LocalReaderServiceView`。缺现场验证 |
| 🟡 | 规则任务调度、前台只读 HTTP 和 MCP 快照、诊断与兼容性报告 | `RuleTaskRunner`、`LocalReaderAPI`、`DiagnosticsCore`。不保证准点后台执行，不开放任意写入 |
| ⚪ | 文件类书源 `downloadUrls` 到安全下载再导入的完整自动衔接、自动语言翻译、全设置搜索、任意日期统计导出与跨设备统计合并 | 手动 HTTPS 文件预览已有 `RemoteBookFileSection`。简繁转换和自动翻页各自独立 |
| ⚪ | 完整 Web 管理写入、MCP 写操作、完整 Android Provider 与自动多端同步 | 保留为按需评估项。已有读取接口和手动同步不能代替双向写入 |
| 🔴 | 五个获授权真实书源、在线 RSS、签名升级与真机验收缺输入或设备 | 优先保留证据缺口，见[路线图](ROADMAP.md)。不得以夹具代替 |

### 夹具、占位与实际能力

`ReaderSimulatorLibrary.swift`、`EPUBSimulatorSample.swift` 在调试模拟器专用环境构造样书、延迟响应、文章及 ZIP。设置中的示例正文和翻页试读用于预览。空封面、空列表和不支持提示不证明网络已成功。没有把模拟书库、静态接口清单、预览或仅能打开的菜单计作线上通过。未逐项实测的其他入口保留待验。

## 4. 架构、数据与接口

按冻结代码统计，`ios/App` 有 85 份 Swift 文件，`ios/Sources` 有 114 份，`ios/Tests` 有 63 份，`ios/UITests` 有 2 份。以下覆盖 [Package.swift](../ios/Package.swift) 的 22 个库产品及 1 个系统库。文件数仅供定位。

| 层次 | 代码与设计理由 |
| --- | --- |
| 应用与显示 | `ReaderApp` 内每个 Tab 持有独立 NavigationStack，避免一级工具栏和状态丢失。`ReaderUIComponents` 统一底色与控制。Core Text 共用分页测量和绘制，TextKit 接管选择及滚动，WebKit 单独处理 EPUB 原版与网页会话 |
| 模型与持久化 | `SigmaCore`、`SourceCore` 定义书籍、来源、进度、控制与任务契约。`StorageCore` 通过 `CSQLite` 操作 SQLite，`SourceRepository` actor 隔离读写。按正文摘要、章节标识和段落锚点恢复，防止只靠页码跳错 |
| 访问与执行 | `NetworkCore` 做来源授权、限额、请求与解码。`WebLoginCore` 管登录。`RuleEngine`、`JavaCompat`、`JavaScriptRuntime`、`JavaScriptBridge`、`ScriptContextCore`、`ScriptNetworkCore` 分离规则解析、运行时、会话与受控联网 |
| 领域链路 | `BookSearchCore` → `ContentCore` → `OfflineCore` 处理找书、章节和下载。`LocalBookCore` → `TypographyCore` 处理本地导入和共享排版。`RSSCore`、`ComicCore`、`AudioCore`、`VideoCore` 管订阅及媒体。`BackupCore` 负责加密备份、进度传输与 WebDAV，`DiagnosticsCore` 负责诊断 |

**存储边界。** [SQLiteSourceStore.swift](../ios/Sources/StorageCore/SQLiteSourceStore.swift) 和 [ReaderApp.swift](../ios/App/ReaderApp.swift) 使用应用支持目录 `Reader/sources.sqlite` 并保留旧 `Reader/sources.json` 迁移入口。表中多处使用编码后的 payload，修改模型也必须验证旧数据解码。

| 表或位置 | 内容及保护要求 |
| --- | --- |
| `sources`、`metadata`、`subscription_rollback`、`script_variables` | 来源顺序、元数据、订阅回退和分源变量。验证更新冲突和旧字段往返 |
| `library_books`、`library_chapters`、`reader_history`、`reader_activity` | 书籍记录及进度、书签、目录、历史与真实活动。书籍删除不追溯抹掉历史统计 |
| `local_original_txt`、`local_original_epub`、`local_book_assets`、`local_chapter_text` | 原书、资源、重排正文。原书与重建导出分开，清缓存不得清理原书 |
| `offline_jobs`、`offline_chapters` | 下载任务和已存正文。按实际已保存章恢复，取消任务保留正文，移除下载另行确认 |
| `rss_articles`、`rss_saved_favorites` | 文章缓存和独立收藏。早期文档所说收藏只依赖文章表已过时，仍需删源、重加及恢复联测 |
| AppStorage、文件与 Keychain | 阅读设置、主题、背景资源、导入字体与授权数据分开管理。登录、Cookie 和凭据不写进公开报告。备份范围以 `BackupFormat.swift` 和实际导出为准 |

**依赖和外部访问。** Swift tools 5.9，Kanna 6.0.0，ZIPFoundation 0.9.20，QuickJS-Swift 固定 `50eb132d6bc89736f478cf8336948fb62133a264`，内含 CryptoJS 资源。Apple 框架负责显示、音视频、网络、快捷指令和系统调度。外部请求来自用户授权的来源、登录、RSS、TTS、媒体和 HTTPS WebDAV。本机服务需前台确认、选择数据、临时令牌，绑定 `127.0.0.1:18765`。Android 的 [api.md](../api.md) 仅作对照。

## 5. 界面约定与已修问题

- 书架、发现、统计、搜索、设置五个主标签。发现与订阅由左上标题切换。主标签仅在一级显示。标题、列表、安全区、搜索及返回保持同一语义灰底，阅读纸张由用户决定。
- 原生玻璃控制层与低系统材质回退。工具浮在正文之上。菜单使用前置等宽图标、对齐标题和末尾当前值或勾选。子页只退一层，明确关闭才退整组，删除确认绑定正确对象。
- 阅读设置六入口与应用主题六子页是两组路径。日夜与翻页参数留在阅读设置，自动翻页启停在右上菜单。文字要求优先于图片。无短剧业务，不伪造段评，不把内部规则或授权调试项塞入日常菜单。详见[用户优先规范](../ios/docs/USER-FIRST-UI.md)。
- 修复过选区被滚动状态清空、分页选择层裁切、搜索旧响应覆盖、历史整行点击失效、滑块重复松手、TTS 误触发、设置返回及发现与订阅切换问题。`613c4e9` 的复制摘要通过后仍发现选区缺行和 EPUB 首图空白，`dd752b4` 增加视图宽度及可见文字检查。未取得用户设备原始崩溃日志，不能断言所有退出原因已消失。

## 6. 检查证据和未解决风险

以下均是既有成果。本次冻结只核对 Git、文件、链接和摘要，未启动新测试或构建。

| 证据 | 实际结果 |
| --- | --- |
| [Stage E 第 8 次运行](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51747824680/attempts/8) | Xcode 26.3、Swift 6.2.4、SDK 26.2。模拟器 Debug、设备 ARM64 Release 配置、原生 UI SDK 和未签名包校验成功。未执行 Stage F |
| [测试日志](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51747824680/artifacts/17848285816) | Swift 510 项，506 通过，0 失败。缺外部输入跳过 `testExplicitCorpusBatch`、`testExplicitFiveRealSources`、`testPrivate464SourceFixture`、`testExternalCorpusOfflineAudit` |
| [模拟器记录](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51747824680/artifacts/17848545131) | iPhone 17、iPad Air 11 英寸 M2 均为 26.2，各 25 项通过，144 张 PNG。8 组指定正文区域 RGB 无差异，非全应用像素验收 |
| [IPA](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51747824680/artifacts/17847263462) 与[设备中间包](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51747824680/artifacts/17845467114) | `Reader-iOS-dev-dd752b4cb55a-unsigned.ipa`，9,538,469 字节。上次解包后 25 文件一致。本次复核本地 SHA-256 为 `ea31bc3cc4c02766c3a458430ade2d530faf84bf4cea36cabd563005d74146e7`。Bundle ID `org.opensourcevault.legado.reader` |
| 留存 | Actions 配置为日志 7 天、模拟器 14 天、IPA 和中间包 30 天。过期链接不代表源码丢失。后续重新构建需独立记录新摘要 |

| 风险或限制 | 已知事实和未验证内容 | 接续 |
| --- | --- | --- |
| 🔴 验证环境 | 上次第 1、3–7 次 ARM 无执行器，第 2 次 Intel 两端超时且有界面查询失败。第 8 次同提交 ARM 才完整通过。登录会话与测试仍有异步接口建议 | R0、R7 |
| 🟡 交互回归 | 松手后再拖选区手柄、跨页拖选、长搜索结果回位、TXT 和字典实际删除目标、滑块系统取消、动效旋转中断、iPad 分屏和 VoiceOver 未闭环。未复现项不定性为已知崩溃 | R1、R5 |
| 🟡 容量边界 | 普通目录最多 32 页、每页 1000、合计 10000 章。正文最多 8 页合计 512 KiB，离线库 256 MiB。TXT 输入 16 MiB、解码后 32 MiB、最多 4096 章。万章样例只补末尾缺章，未发一万次联网请求 | R2、R3 |
| 🟡 技术债 | `ChapterReaderView` 集中承载交互、弹层和位置管理，`SQLiteSourceStore` 聚合多域事务。历史文档存在旧方向和重复状态。先以测试固定边界，再小步拆分 | R6、R7 |
| 🔴 外部数据和平台 | 实际规则兼容、账号与授权、真实 RSS / WebDAV、签名覆盖、飞行模式、媒体与后台中断、设备帧率耗电缺完整证据。系统图标限包内资源，不能承诺后台常驻 | R2–R5、R8 |

**恢复首项**　在明确恢复授权后执行 R0。核清本地和远端差异，再从 R1 的“松手后二次拖动选区手柄”开始。已通过的长按直接拖选用例作为回归基线保留。
