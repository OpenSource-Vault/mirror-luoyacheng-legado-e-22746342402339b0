# 阅读 iOS 开发交接 · 2026-12-24

[开发分支](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/tree/codex/ios-legado-completion) 从 `legado-E-iOS` 的 `d69256dfb8af4bf0953e67b97af237207656d441` 建立。首次检查远端没有同名分支，检出后工作区干净。[Draft PR #2](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/pull/2) 以 `legado-E-iOS` 为目标。未合并、改标签或发布。项目名、图标、Bundle ID、最低系统、主题和许可证沿用原仓库。

## 最新验证结果

[代码提交 50563bd](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/commit/50563bdd27b9d2c888e30a69c8e381ccfb3e0e7e) 的[手动 Stage E](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51581331625) 成功。后续交接提交只更新文档，以下结果限定于该代码提交。

| 验收项 | 实际结果 |
| --- | --- |
| [构建及测试日志](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51581331625/artifacts/17767864150) | Xcode 26.3，Swift 6.2.4，iOS 26.2 SDK。Swift 共 459 项，455 通过、4 项缺私有输入跳过、0 失败。XcodeGen、模拟器应用、ARM64 Release 和原生界面 SDK 检查均通过。发布作业按条件跳过 |
| [截图与设备记录](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51581331625/artifacts/17769096836) | iPhone 17 和 iPad Air 11 英寸（M2），模拟系统均为 26.2。每台两项 XCUITest 实际执行，合计四次通过。逐张检查 28 张原始 PNG，含四个主页、搜索与返回、亮色及深色大字空书架、阅读浮层、翻页、终止后重开、横竖屏。横屏原图按模拟器物理屏幕坐标保存，画面侧转 |
| [未签名设备包](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51581331625/artifacts/17768195241) | `Reader-unsigned.app.zip` 的 SHA-256 为 `b8d74fbb3b4e75f20ea46a78844106a38f09a0b1c9c9ef09ab2deaee68581f61`。校验清单、压缩包和 ARM64 头已复核。最低 iOS 17.0、SDK 26.2、设备族 1 和 2。未签名、未安装，不是发行 IPA |

`UITests/ReaderNavigationTests.swift` 实际点击发现、订阅、我的、书架，再进入搜索、检查标签隐藏并返回。离线用例从隔离库打开已有正文，断言工具栏显隐前后的整页文字和视图坐标相同，翻到第二页，终止并重启 App 后从书架重开，比对原页文字。旋转到横屏再回到竖屏后再次核对文字并返回。没有通过界面执行联网导入、下载或系统飞行模式切换。深色大字截图只覆盖首屏。iPad 26.2 使用顶部原生标签。现有独立栈在多层有状态页面反复切换仍需验证。

编译日志中预览视图的主线程警告已消失。三个规则设置视图还有未使用的 `origin` 提示，WebLoginSession 仍有异步 API 建议。Actions 产物会到期，需留存时及时下载。

## 依据与版本

- 本次授权恢复开发并允许独立分支。README 和 USER-FIRST-UI 的日常操作、四个独立导航栈、原生工具栏和阅读浮层优先。历史移植记录用于核对功能和数据，暂停、仅原分支和逐屏还原等旧要求已被本次授权取代。
- Android 语义只对照 [CCSSNE/legado 固定提交](https://github.com/CCSSNE/legado/tree/aa8819f383933923c4355801420e531aa80482f5)。已读取该版 BookInfo.kt 第 148–159 行和 WebBook.kt 第 211–235 行。普通网文使用目录，文件书走下载链接。更新前脚本由 `runPerJs` 控制。其他上游的设计借鉴保留出处，不作本次行为一致的证据。
- [RC.12 历史运行](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/47854275453) 的构建、发布候选作业成功，[旧标签和附件](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/releases/tag/ios-v1.0.0-rc.12) 对应 `8190e74144ae2a67114f9de1c2c5652884d350cd`，Build 36 有未签名 IPA。此次没有签名安装或真机结论。以后发行前须整体更新 Stage F 版本、脚本、门禁、附件和说明。

## 迭代记录与复验方法

- `8f2013e141bbb0069ae7306669825a08a3e36452` 集成首条阅读链、导入、换源保护、单书离页下载、TXT/EPUB 和验证入口。[第一次 Stage E](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51573689004)。
  首次 build 成功，452 项中 448 通过、4 跳过。已检查空书架在两类模拟器的亮色和深色大字截图，空白区域只有提示，缺少下一步入口。
- `d13b144b2419b1d149cb281a716731b250f90088` 接通目录试读、恢复位置、下载校验与目录索引、单源搜索隔离、评论降级、订阅相对地址和扩展回放。
- `703db792c3e9f166de7b99c8a0782a5fded8710e` 新增空书架书源和本地导入入口。已启用书源则显示搜索。[第二次 Stage E](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51577493077) 使用 Xcode 26.3、Swift 6.2.4、iOS 和模拟器 SDK 26.2。工程生成、模拟器和未签名 ARM64 构建、二进制 SDK 检查通过。[459 项测试](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51577493077/artifacts/17765297639) 中 455 通过、0 失败、4 跳过。6001 章任务重开及换源保护用例耗时 0.480 s，66 章中断续传与冲突用例耗时 0.644 s，仅是 macOS 测试耗时。
- 4 个跳过项均未提供私有输入，涉及 `testExplicitCorpusBatch`、`testExplicitFiveRealSources`、`testPrivate464SourceFixture` 和 `testExternalCorpusOfflineAudit`。没有将其计为通过。
- [第二轮截图](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51577493077/artifacts/17766460314) 中，两张 light 图确认首屏入口。`simctl openurl` 返回成功但触发系统打开确认框，同一设备的四张路由图逐字节相同，不能验收标签切换。外部 URL 确认由系统管理。
- `50563bdd27b9d2c888e30a69c8e381ccfb3e0e7e` 使用 XCUITest 在模拟器内点击原生控件，新增横竖屏声明。独立的 Debug 模拟器书库使用生成的正文、真实 SQLite 和离线存储接口，不注册网络书源，也不向用户库写入数据。实际点击测试与本地书源链分开验收。
- 本机 Windows 10.0.26100 无 Xcode、iOS SDK 和原生 Swift。WSL Swift 6.1.2 的完整 `swift test -j 4` 在原始基线上因 Apple ImageIO 等依赖无法构建。抽取未改源码的 SigmaCore、SourceCore 和 SourceCoreTests 运行，基线 28 项、修改后 29 项均通过。全量 Swift 解析、包清单、脚本语法、原生界面检查及桥接清单独立检查。清单 157 项、136 个不同名称、69 项仅名称，零项具备清单定义的对照验证。
- 性能抽样使用 WSL 优化构建，合成 1,201 / 6,001 / 10,000 章任务，100 次解码和相等比较约 86 / 474 / 986 ms。已验证的同尺寸缓冲区直接比较约 0.16 / 0.51 / 0.79 ms。仅测比较环节，未计数据库、网络及 UI。任务启动仍解码校验一次，请求前和事务内校验原始记录。待用 Instruments 实测启动、长篇、内存和磁盘。
- 仅限任务分支手动执行 `gh workflow run ios-ci.yml --ref codex/ios-legado-completion -f stage=E -f build_device=true`。先用 `gh run list --commit <完整提交>` 查重。普通提交不会启动完整构建，未改 `.github/ios-ci-request`。检查 build 作业中实际执行的步骤。发布作业按设计跳过。

## 功能与兼容性台账

位置均相对 `ios/`，模块名对应 `Sources/` 和 `Tests/`。验证范围以所列方法为限。

| 项目 | 状态 | 代码位置 | 问题和本轮处理 | 验证方法及验收结果 |
| --- | --- | --- | --- | --- |
| 导入与往返 | 已实现并验证 | SourceCore/OriginalSourceImport、SourceManagement | 旧启用字段易丢失，补 `bookSourceEnabled` 及未知字段回写 | SourceCoreTests 本地通过。文件选择器、链接、相机二维码仍待设备验收 |
| 本地阅读链 | 已实现并验证 | OfflineCoreTests/ReadingJourneyTests、ContentCoreTests/SourceChainTests | 串联导入、搜索、详情、目录及正文翻页、入架、进度与书签、重开 SQLite、下载、清缓存后读库、备份恢复 | 混合 HTML/JSON 及 GET、POST、JS、DOM、链式分页、分页列表回放通过。重开数据库与杀进程重开 App 分开验收 |
| 线上规则 | 部分支持 | BookSearchCore/BookDetail、RuleRequestAddress、RuleEngine | 首读不误跑 `preUpdateJs`，显式刷新限隔离脚本和同源地址，不能写回登录、存储或任意联网。普通书忽略文件字段 | StageBTests 检查权限、跨域和首读。五源、CSS/XPath/JSONPath/正则组合与登录边界仍需线上对照 |
| 文件类书源 | 未实现 | BookSearchCore/BookDetail | `downloadUrls` 文件列表需受控下载后接本地导入 | 文件源继续明确报不支持，后续测 MIME、大小、重定向和取消 |
| 搜索、发现与封面 | 部分支持 | App/BookSearchView、BookSearchCore/SearchCoordinator、LoginResponseCheck、App/BookDetailView | 单源取消不拖垮同组，区分空结果、登录、请求及解析错误。保留发现分类、相对封面及自定义封面 | SearchTests、StageBTests、ReadingJourneyTests。发现筛选、封面失败回退与缓存刷新待真源 |
| 主导航、阅读浮层和重开 | 已实现并验证 | App/ReaderApp、BookDetailView、ChapterReaderView | 空书架新增导入入口。保持每标签独立栈和正文上方工具浮层 | 两类 26.2 模拟器均通过上述界面回归，旧系统与真机待验 |
| 搜索目录试读 | 已实现待验证 | App/BookDetailView、ChapterPreview | 目录可试读，入架后按 URL 打开，旧目录不匹配时拒绝跳错章 | 模拟器编译通过。真实来源从试读到入架的界面操作待验 |
| 进度和已读 | 部分支持 | SigmaCore/ReadingState、ContentCore/ParagraphAnchor、App/ChapterReaderView | 更新后用唯一段落摘要和 UTF-16 位置恢复。旧记录兼容，不另存段落。滚动到底向后跨章只标本章 | ReadingJourneyTests、LibraryTests 覆盖前插文字、表情、重复、删除、目录冲突。段长超出 8–8192 或超过 4096 段扫描范围时保守回章首。换字号、滚动与长章真机待验 |
| 换源保护 | 部分支持 | BookSearchCore/SearchGrouping、StorageCore/SQLiteSourceStore、App/BookDetailView | 卷名、中文章号、重名、缺作者时减少误配。歧义需选章，保留原书和下载。旧批注不自动套到新段落 | GroupingSwitchTests、OfflineTests、LibraryTests。两版本同架是保护策略，封面和批注跨版本人工核对 |
| 单书下载 | 部分支持 | App/OfflineDownloadView、OfflineCore/OfflineDownloader、StorageCore | 前台离页可继续，范围替换和取消核对旧任务。404、410 或无效章可跳过，连续三次及网络、权限等故障暂停。已保存量按落库记录计算，继续时补缺 | OfflineTests 模拟单章失败、撤权、取消、重新开库、跨 64 章分组。重启可列缺章，本机按任务 UUID 保存最近失败提示，最多 100 条，不随书库迁移。多书批量离页仍暂停 |
| 长目录和缓存 | 部分支持 | BookSearchCore/BookDetail、ContentCore/ChapterContent、SigmaCore/OfflineState、App/ReaderCacheExportView | 普通目录最多 32 页、每页 1000、累计 10000 章，脚本目录仍有 5000 限制。任务共享分页索引，POST 同址按请求区分。分页临时缓存键更新一次，移除下载需确认 | 6001 章任务重开、目录变化保护和同址请求边界测试。正文最多 8 页合计 512 KiB，离线库 256 MiB。现有 5000 次共享请求预算和授权时限仍生效，长书可能分次完成 |
| 系统后台 | 平台差异 | App/OfflineDownloadView、ReaderApp | iOS 可挂起进程，脚本类下载不能保证持续后台执行 | 依据 SQLite 中任务和已保存 URL 手动继续。待测锁屏、网络切换、强退后恢复 |
| TXT / EPUB | 部分支持 | LocalBookCore/TXTImporter、EPUBImporter | 无 BOM 文本探测、长行处理（TXT 输入 16 MiB，解码后 32 MiB，最多 4096 章）和嵌套结构容器拆分。保留原文件及本地正文限制 | TXTTests、EPUBTests。超大文件、复杂样式、插图和嵌套锚点需更多实书，未引入 DRM 支持 |
| 阅读扩展与评论 | 部分支持 | App/ChapterReaderView、TypographyCore、ContentCore | 保留书签、历史、摘录、字典、净化、搜索和已有来源评论。按可构造的请求显示章评或段评。仅有统计时只读，段落不唯一不显示气泡 | CleanupPagingReviewTests 校验能力和唯一段落。待对照真实段评、系统字典、字体预览和长章重排 |
| 备份与同步 | 部分支持 | StorageCore/SQLiteSourceStore、StorageCoreTests | 复用事务和现有备份格式，刷新丢失当前章或下载时阻止破坏性替换。无新增数据库表 | 回放备份恢复及失败回滚。WebDAV 真实服务、冲突和跨版本大库待验 |
| 订阅与媒体 | 部分支持 | RSSCore/FeedPlan、App | Atom 相对链接继承 xml:base，过滤含凭据链接。保留漫画、朗读和音视频模块 | FeedTests 回放。媒体会话、中断恢复和真源操作待验证 |
| Android 桥接 | 平台差异 | RuleEngine、WebLoginCore、scripts/bridge-contract-report.py | 受限脚本环境、系统网页会话及原生请求代替 Android 专属 API。禁止按名称存在推断一致性 | 保留桥接清单，按失败样例增补双端行为测试。Web 管理、MCP、复杂调度仍列 P3 |

## 下一轮优先级

1. 在受控机器提供五个有权访问且规则特征不同的来源和上述固定 Android 版本的对照清单。按 `Tests/ContentCoreTests/RealSourceChainTests.swift` 设置 `LEGADO_E4_REAL=1`、`LEGADO_E5_SOURCE_FILE`、`LEGADO_E4_MANIFEST`、`LEGADO_E4_REPORT` 和 `LEGADO_IOS_REVISION`，在 ios/ 运行 `swift test --filter RealSourceChainTests.testExplicitFiveRealSources`。本轮 E4 增加进度、下载和清缓存重开校验，E5 保持原范围。输入和凭证留在仓库外，检查脱敏报告。当前没有这些私有输入，不计任何线上通过。
2. 用 iPhone、iPad 实测上述阅读链，覆盖切换和返回、亮暗及大字、旋转后段落、工具栏布局、飞行模式、重新启动和换源失败。检查旧系统材质和 iOS 26+ 原生玻璃。需要签名及真实设备。
3. 优先处理实测失败，再推进多书恢复和故障记录清理、文件书、WebDAV 冲突、EPUB 复杂排版和评论映射，最后扩展媒体与 P3。
