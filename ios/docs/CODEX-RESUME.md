# 阅读 iOS 开发交接 · 2026-12-25（北京时间）

> **2026-12-25 暂时冻结。** 以下内容保留为既有规范和历史记录。旧文中的推进、构建及发行指令已停止。收到明确恢复指令后，先核对[开发状态](../../docs/DEVELOPMENT_STATUS.md)和[接续路线图](../../docs/ROADMAP.md)。

[当前分支](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/tree/codex/ios-reader-experience-20261225) 的 [Draft PR #3](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/pull/3) 以 `codex/ios-legado-completion` 为目标。[Draft PR #2](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/pull/2) 仍指向 `legado-E-iOS`。没有合并、发版、打标签或运行 Stage F。保留项目身份、图标、GPL 与依赖归属。

## 当前交付

**[下载 iPhone / iPad 未签名 IPA](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51747824680/artifacts/17847263462)**，1.0.0 RC.13 / Build 37，iOS 与 iPadOS 17+。解压 Actions 的外层 ZIP，取出 `Reader-iOS-dev-dd752b4cb55a-unsigned.ipa`、`BUILD-INFO.txt` 和 `SHA256SUMS.txt`。先核对摘要并备份原数据。设备上安装需要合法的签名和匹配的描述文件，覆盖升级还要保持应用身份及签名兼容。未做安装或真机验收。

- [构建提交](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/commit/dd752b4cb55a9035c8b921f77ba09aaaf33e75da) 为 `dd752b4cb55a9035c8b921f77ba09aaaf33e75da`。[手动 Stage E](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51747824680) 启用 `build_device=true`。此后交接提交仅改 Markdown，验证以构建提交为准。
- IPA 共 9,538,469 字节，SHA-256 为 `ea31bc3cc4c02766c3a458430ade2d530faf84bf4cea36cabd563005d74146e7`。
- Actions 保留 IPA 及构建中间包 30 天、模拟器记录 14 天、日志 7 天。工作区 `outputs/dd752b4cb55a/` 另存 IPA、校验清单、日志、原始截图与模拟器记录。

| 验收项 | 实际结果 |
| --- | --- |
| [构建和测试日志](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51747824680/artifacts/17848285816) | Xcode 26.3、Swift 6.2.4、设备及模拟器 SDK 26.2。工程生成、模拟器、ARM64 Release、原生界面 SDK 检查通过。Swift 510 项中 506 通过，4 项缺外部输入跳过，0 失败 |
| [设备应用中间包](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51747824680/artifacts/17845467114) | 下载后核对 Actions 摘要、构建清单及 IPA 校验和，重跑 `verify-ipa.py`。IPA 和同次设备应用 25 个文件逐项一致。ARM64 iPhoneOS、最低 17.0、设备族 1 和 2、`org.opensourcevault.legado.reader`，无签名和描述文件 |
| [模拟器原图和记录](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51747824680/artifacts/17848545131) | iPhone 17 及 iPad Air 11 英寸（M2）均为系统 26.2，各 25 项 XCUITest 通过，共 50 次。保留 144 张原始 PNG，亮暗覆盖首屏和主题模式，大字号截图只覆盖首屏 |

## 本轮变化与证据

本轮从 `ac08893` 接续，保留 1.0.0 RC.13 / Build 37，按构建 SHA 识别验证包。此次变更和双端回归证据如下。

- `5a116aa`、`dd752b4` 保留分页长按手势接收视图，约束选择层尺寸并修正续行缩进。两端用长按后直接拖动选中多段，含换行及表情。模拟器在专用样本下回读刚写入的剪贴板，用 UTF-16 范围定位独立生成的原文，核对 UTF-8 的 SHA-256。设备包不包含回读检查。见 `paged-drag-copy`、`scroll-drag-copy`。
- `585ac42` 输入变更即时取消旧任务。生成的快慢双源在重搜后送回旧响应，验证停止时保留已有项、详情返回仍为两条新结果。见 `search-stopped`、`search-resubmitted-detail`、`search-resubmitted-return`。
- `033b6db` 在直纹、碎片及渐隐模式跨入下一章，核对章内正反向滑动、实际绘制中间帧、落页正文和返回序章。沿用圆纹快速点按与重启定位用例。
- `772a92e` 为新导入 EPUB 保留表格分列、注音、列表、图注和注释。双端打开两节 EPUB 原版表格，进入脚注，返回再退出，核对重排正文保持原页。见 `epub-table-and-ruby`、`epub-footnote`、`epub-return`。原版导航限书内线性阅读顺序，不执行书内脚本。既有书库内容不重写。
- `613c4e9`、`dd752b4` 验证主题六个二级入口、深色模式重启、阅读背景切换、整页预览以及日夜往返恢复纸张。见 `theme-mode-reopened`、`reader-paper-green`、`reader-full-preview`。

[最终 Stage E 第 8 次执行](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51747824680/attempts/8) 通过。第 1、3 至 7 次未分到 ARM 执行器。[第 2 次 Intel](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51747824680/attempts/2) 两端分别超出 44 分钟，iPhone 有 4 项界面查询超时或辅助功能服务不可用。第 8 次使用相同代码与断言。仅取该次上传的四份产物，已复核选区两端、表格与脚注往返、夜间标题和阅读预览。

### 保留的早期成果与本次复验

接手时 [f852d3f](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/commit/f852d3f56d6eb1080bd559942f9c4fe428d929a7) 包含候选代码 `a345254`。早期开发包 [b952898](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51642903941) 来自 PR #2。前次通过的开发包为 `ce180fa`。本轮 `613c4e9` 的截图复核发现分页选区裁切和 EPUB 首屏取图过早，已在 `dd752b4` 修正，见[问题、逐项回归和运行记录](READER-EXPERIENCE-20261225.md)。本次已逐张复核 IMG_6542 至 IMG_6561。未取得用户设备崩溃日志，无法确认原始退出的全部触发条件。

- `7c01584`、`73c7e8c` 改进选择范围、搜索取消、订阅恢复、TTS 管理、排版预览与单位。双端实际长按、复制和返回，分页可继续翻页，滚动时保留首行。TXT、字典多选打开管理菜单，TTS 编辑回退、取消批量删除及只删除第二行均已验证。
- `c5b8b39` 改为同书和唯一章节匹配后再按内容摘要或唯一段落定位。分组与入架由同一事务保存。`01a0523` 调整阅读及听书计时、跨午夜拆分、过渡取消和滑块。`1df1031` 补 UTF-32、EPUB 分节锚点和插图归属。
- `8474b35` 到 `096c3ff` 修正编译错误、iPad 底栏、筛选、标题宽度、设置和章节按钮点击区域及测试目标。发现反复进入返回、来源切换、订阅缓存阅读、收藏和分类回退均在两端通过。
- `b369c45`、`ce180fa` 修正阅读历史回调和整行点击，滑块只在有效松手或辅助功能调整时提交。两端从书架历史打开上次页面，拖动滑块，退出再从历史打开，核对新页面与返回列表。见 `history-slider`、`history-return`、`speech-delete-one`。
- 编译测试使用生成数据和隔离的模拟器书库。`testImportThroughOfflineReopen` 贯通书源、搜索、详情、目录、正文、进度、下载、清缓存与离线重开。普通分页和独立脚本一万章用例分别耗时 15.245 秒、5.111 秒，只补末尾缺章，未发一万次网络请求。双端另测按组从各自当前章下载、全本建批、暂停、继续、取消保留已存正文、额度提示、离页和重启恢复。
- 对每端的 `scroll-moved` 与 `scroll-reopened`、`reflow-adjusted` 与 `reflow-portrait`、`reflow-adjusted` 与 `reflow-return`、`reflow-next` 与 `reflow-reopened`，取原图全宽、纵向 22% 至 78% 比较 RGB，八组差异均为零。横竖屏通过首行字符锚点核对，不跨布局比像素。
- 外部书源与 RSS、签名更新、系统中断、后台及真实飞行模式保留待验收。当前只支持简繁转换，未接入自动语言翻译。连续快速点击与重启恢复覆盖圆纹，直纹、碎片和渐隐另测跨章往返与章内双向滑动。旋转中断与真机性能待验。

最新包中阅读历史未使用视图和导入局部变量的编译警告已消除。登录会话及其用例仍有异步接口建议。Intel 备用执行器历史上遇到动态库加载故障及界面超时，当前成功结果来自 macOS ARM 执行器。未为 Intel 问题更改依赖或降低门禁。

## 依据与版本

- 本次授权恢复开发并允许独立分支。README 和 USER-FIRST-UI 的日常操作、五个主标签各自的导航栈、原生工具栏和阅读浮层优先。历史移植记录用于核对功能和数据，暂停、仅原分支和逐屏还原等旧要求已被本次授权取代。
- Android 语义只对照 [CCSSNE/legado 固定提交](https://github.com/CCSSNE/legado/tree/aa8819f383933923c4355801420e531aa80482f5)。已读取该版 BookInfo.kt 第 148–159 行和 WebBook.kt 第 211–235 行。普通网文使用目录，文件书走下载链接。更新前脚本由 `runPerJs` 控制。其他上游的设计借鉴保留出处，不作本次行为一致的证据。
- [RC.12 历史运行](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/47854275453) 的构建、发布候选作业成功，[旧标签和附件](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/releases/tag/ios-v1.0.0-rc.12) 对应 `8190e74144ae2a67114f9de1c2c5652884d350cd`，Build 36 有未签名 IPA。此次没有签名安装或真机结论。以后发行前须整体更新 Stage F 版本、脚本、门禁、附件和说明。

## PR #2 迭代记录与复验方法

- [b952898](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/commit/b9528987034b6a95ce18e7e51876666030705aaf) 增加分组和筛选范围、当前章身份校验、配额等待与按章节恢复滚动位置。上轮 [8f942c1 的验证和产物](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51634342251) 为 470 项 Swift 测试通过、4 项跳过、10 次界面测试及 48 张原图。

- [815a691](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/commit/815a69116476fbbc2a7747cf970a9c10906ecc41) 补齐批量下载创建、暂停、继续和取消的界面路径。增加独立脚本长目录、行内滚动定位及按书保存的翻页方式。上一轮 [1cdca02 的 IPA 和模拟器记录](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51619633557) 对应 463 项 Swift 测试通过、4 项跳过和 6 次界面回归。
- [8f942c1](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/commit/8f942c1c3bf9c93a46a956a2942b4a47f425e64b) 修复[首次集中验证](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51631636029)的构建错误。当次 Swift 470 项通过、4 项跳过，模拟器编译在 ChapterReaderView 的设置面板浮层报类型不明确。把可选方法和空值的条件表达式改成显式可用状态及非可选闭包，单独声明面板返回类型。首次未生成 IPA。

- [c58cccf](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/commit/c58cccf6e9f34e52648d845b3d0113485388e419) 落实多书下载、配额恢复、长目录和开发版 IPA。手动 Stage E [第一次](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51590896919/attempts/1) 和 [同提交重试](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51590896919/attempts/2) 各排队约 15 分钟，GitHub 提示 ARM64 Mac 容量不足，均未分配构建机，执行步骤为零。
- [f660ba6](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/commit/f660ba63e76167378a9b153f9a1f155a4c6a56ba) 仅调整验证环境，任务分支改用 Intel Mac，保留 iPhoneOS ARM64 编译和全部检查。验证任务时限 75 分钟，单台模拟器 20 分钟。原分支和发行流程不变。[此次运行](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51596093523) 的 Swift 步骤 463 项通过、4 项跳过、0 失败。工程生成时 Homebrew 在 Intel 上从源码构建 librsvg 的依赖，近 20 分钟仍在编译 CMake，主动取消并保留[测试日志](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51596093523/artifacts/17774866803)。
- [5a65541](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/commit/5a655416d3f0d120cd183ec06125308c1e4f8eca) 仅改工作流。Intel 任务分支使用固定 SHA-256 的 XcodeGen 2.49.1 通用包与 micromamba 2.10.0-1，安装固定的 conda-forge librsvg 2.62.4 构建。只在工程生成步骤使用，原有图标、生成脚本及检查不变。[复验](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51601248493) 工程生成耗时 25 秒。[首次执行](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51601248493/attempts/1) 的 Swift、模拟器和 ARM64 编译及 SDK 检查通过。一万章用例耗时 69.095 秒。两台 Intel 模拟器步骤均超过 20 分钟。iPhone 首次启动未及时收到空闲通知，书名查询超时后层级快照中能看到两本书，翻页和标签测试单独通过。iPad 批量离页、终止恢复测试通过，翻页测试未完成。该次没有运行开发 IPA 打包步骤，整次计失败。[同提交重跑](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51601248493/attempts/2) 切回 macos-15，双端批量、导航和 iPhone 阅读测试通过。iPad Air 11 英寸（M2）重开后的页面正文与原来相同，但横屏断言失败。日志显示设备方向改变，未收到界面方向变化，录屏与 820 × 1180 窗口一致。整次计失败，未生成 CI IPA。
- [1cdca02](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/commit/1cdca024c4c19165252057e66a205dd9ff8128bd) 只改测试和构建配置。固定优先使用最新系统的 iPhone 17 和 iPad Air 11 英寸（M2）。旋转前确认重开后的窗口处于前台且工具栏可交互，额外比对页面内容和坐标。保留横屏尺寸断言，回转再断言竖屏尺寸及全文。首次运行使用 macos-15，手动第二次可走 Intel，后续回到 macos-15。为慢速冷启动预留时间，任务分支整项上限 105 分钟、每台模拟器 32 分钟。
- 历史 [50563bd 验证](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51581331625) 记录了 455 项通过、4 项跳过、4 次界面测试和 28 张模拟器截图，保留当时的 [ARM64 中间包](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51581331625/artifacts/17768195241)。

- `8f2013e141bbb0069ae7306669825a08a3e36452` 集成首条阅读链、导入、换源保护、单书离页下载、TXT/EPUB 和验证入口。[第一次 Stage E](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51573689004)。
  首次 build 成功，452 项中 448 通过、4 跳过。已检查空书架在两类模拟器的亮色和深色大字截图，空白区域只有提示，缺少下一步入口。
- `d13b144b2419b1d149cb281a716731b250f90088` 接通目录试读、恢复位置、下载校验与目录索引、单源搜索隔离、评论降级、订阅相对地址和扩展回放。
- `703db792c3e9f166de7b99c8a0782a5fded8710e` 新增空书架书源和本地导入入口。已启用书源则显示搜索。[第二次 Stage E](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51577493077) 使用 Xcode 26.3、Swift 6.2.4、iOS 和模拟器 SDK 26.2。工程生成、模拟器和未签名 ARM64 构建、二进制 SDK 检查通过。[459 项测试](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51577493077/artifacts/17765297639) 中 455 通过、0 失败、4 跳过。6001 章任务重开及换源保护用例耗时 0.480 s，66 章中断续传与冲突用例耗时 0.644 s，仅是 macOS 测试耗时。
- 4 个跳过项均未提供私有输入，涉及 `testExplicitCorpusBatch`、`testExplicitFiveRealSources`、`testPrivate464SourceFixture` 和 `testExternalCorpusOfflineAudit`。没有将其计为通过。
- [第二轮截图](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51577493077/artifacts/17766460314) 中，两张 light 图确认首屏入口。`simctl openurl` 返回成功但触发系统打开确认框，同一设备的四张路由图逐字节相同，不能验收标签切换。外部 URL 确认由系统管理。
- `50563bdd27b9d2c888e30a69c8e381ccfb3e0e7e` 使用 XCUITest 在模拟器内点击原生控件，新增横竖屏声明。独立的 Debug 模拟器书库使用生成的正文、真实 SQLite 和离线存储接口，不注册网络书源，也不向用户库写入数据。实际点击测试与本地书源链分开验收。
- 本机 Windows 10.0.26100 无 Xcode、iOS SDK 和原生 Swift。WSL Swift 6.1.2 的完整 `swift test -j 4` 在原始基线上因 Apple ImageIO 等依赖无法构建。抽取未改源码的 SigmaCore、SourceCore 和 SourceCoreTests 运行，基线 28 项、修改后 29 项均通过。全量 Swift 解析、包清单、脚本语法、原生界面检查及桥接清单独立检查。清单 157 项、136 个不同名称、69 项仅名称，零项具备清单定义的对照验证。
- 性能抽样使用 WSL 优化构建，合成 1,201 / 6,001 / 10,000 章任务，100 次解码和相等比较约 86 / 474 / 986 ms。已验证的同尺寸缓冲区直接比较约 0.16 / 0.51 / 0.79 ms。仅测比较环节，未计数据库、网络及 UI。任务启动仍解码校验一次，请求前和事务内校验原始记录。待用 Instruments 实测启动、长篇、内存和磁盘。
- PR #3 复验手动执行 `gh workflow run ios-ci.yml --ref codex/ios-reader-experience-20261225 -f stage=E -f build_device=true`。先用 `gh run list --commit <完整提交>` 查重。普通提交不会启动完整构建，未改 `.github/ios-ci-request`。检查 build 作业中实际执行的步骤。发布作业按设计跳过。

## 功能与兼容性台账

[本轮 15 项小说功能对照及 24 项验收记录](READER-EXPERIENCE-20261225.md) 包含新增及变更行为。以下保留历次测试的限制与测量，耗时仅对应原运行。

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
| 滚动原位恢复 | 已实现并验证 | App/OriginalNativeReadingModes、ChapterReaderView、ReaderLiveLayoutPanel、SigmaCore/ReadingState | 旧实现只记字符，重开时丢失行内位移。按 TextKit 行高记录首行内位置，滚动期间每隔约 350 ms 采样一次，松手、减速结束或应用失活时另存。当前书可独立选用滚动模式 | ScrollLineOffsetTests 和 ReadingStateTests 覆盖旧进度、无效数据、行高变化、书签备份恢复以及分页后清除位移。双端同布局重开、工具浮层、加字号、横竖屏、跨章返回和再次前进通过。真机、章节末尾和分屏待验 |
| 换源保护 | 部分支持 | BookSearchCore/SearchGrouping、StorageCore/SQLiteSourceStore、App/BookDetailView | 卷名、中文章号、重名、缺作者时减少误配。歧义需选章，保留原书和下载。旧批注不自动套到新段落 | GroupingSwitchTests、OfflineTests、LibraryTests。两版本同架是保护策略，封面和批注跨版本人工核对 |
| 单书下载 | 部分支持 | App/OfflineDownloadView、OfflineCore/OfflineDownloader、StorageCore | 前台离页可继续，范围替换和取消核对旧任务。404、410 或无效章可跳过，连续三次及网络、权限等故障暂停。已保存量按落库记录计算，继续时补缺 | OfflineTests 模拟单章失败、撤权、取消、重新开库、跨 64 章分组。重启可列缺章，本机按任务 UUID 保存最近失败提示，最多 100 条，不随书库迁移。进入下载详情不会自行发起请求 |
| 多书批量下载 | 已实现并验证 | App/BatchDownloadActivity、ReaderCacheExportView、OfflineCore/OfflineBatchRunner、StorageCore/SQLiteSourceStore | 书架「更多」→「缓存/导出」支持从当前章或全本，前台离页继续。启动前整批入库，原有任务、卷名和付费章节跳过。整批暂停，继续或取消仅影响当前分组与关键词筛选出的任务。重开需主动继续。转成单本需确认 | OfflineBatchTests 覆盖首章落库后中断、书源修改、任务替换、备份恢复和取消冲突。8 项 OfflineBatchTests 通过，含按分组及关键词继续或取消、同书多组、当前章前序变动和失配回滚。双端覆盖分组按当前章下载、整本建批、暂停、继续、取消保留下载及离页重开续传。真实书源待验收 |
| 配额中断 | 已实现并验证 | NetworkCore/SourceAuthorization、OfflineCore/OfflineDownloader、OfflineBatchRunner | 原来重复确认也无法从耗尽状态恢复。区分请求数、流量、并发、限流、访问失效、断网和存储故障。额度不足暂停同源，其他源继续。断网或存储错误暂停整批 | OfflineQuotaTests、OfflineBatchTests 检查提前点击、到期后旧请求未结束、权限撤销、旧操作隔离、不同书源及只下载缺章。2 项配额测试通过，同源暂停与异源续传用例 0.146 秒。双端模拟器另测请求额度中断、离页及重开提示。字节额度和并发提示的界面待验 |
| 长目录和缓存 | 部分支持 | BookSearchCore/BookDetail、ContentCore/ChapterContent、SigmaCore/OfflineState、App/ReaderCacheExportView | 普通目录最多 32 页、每页 1000、累计 10000 章。独立脚本目录的边界见下行。任务共享分页索引，POST 同址按请求区分。分页临时缓存键更新一次，移除下载需确认 | 6001 章任务重开保留。普通目录合成 10 页各 1000 章，解析、整本入队、跨 5000 边界存储、备份恢复和末尾 66 章补缺共 15.438 秒，末尾已存 1 章，只请求其余 65 章。10001 章入队拒绝并回滚用例 0.766 秒。未实测一万章全量网络请求。正文最多 8 页合计 512 KiB，离线库 256 MiB。长书可分次完成，范围超限整批回滚 |
| 独立脚本目录 | 部分支持 | BookSearchCore/MainSourceEngine、ScriptChapterDirectory、OfflineCore/OfflineDownloader | 原目录整体返回受单次 512 KiB 和 5000 章限制。改为单次调用、分批传递。批量回调落库后增量计数，异常时重读已保存章节 | ScriptDirectoryTests 三项通过。合成 10000 章，模拟请求仅一次。末尾 23 章已有 1 章，重开后进度 1、11、21、22、23，漏回调的第 9999 章按单章补齐，清缓存后正文保留，共 4.617 秒。覆盖跨窗口去重、同址异名、无链接卷名、跨域过滤、会员和付费标志、损坏和超限拒绝。真实脚本待验 |
| 系统后台 | 平台差异 | App/OfflineDownloadView、ReaderApp | iOS 可挂起进程，脚本类下载不能保证持续后台执行 | 依据 SQLite 中任务和已保存 URL 手动继续。真机待测锁屏、网络切换、强退后恢复 |
| TXT / EPUB | 部分支持 | LocalBookCore/TXTImporter、EPUBImporter | 无 BOM 文本探测、长行处理（TXT 输入 16 MiB，解码后 32 MiB，最多 4096 章）和嵌套结构容器拆分。保留原文件及本地正文限制 | TXTTests、EPUBTests。超大文件、复杂样式、插图和嵌套锚点需更多实书，未引入 DRM 支持 |
| 阅读扩展与评论 | 部分支持 | App/ChapterReaderView、TypographyCore、ContentCore | 保留书签、历史、摘录、字典、净化、搜索和已有来源评论。按可构造的请求显示章评或段评。仅有统计时只读，段落不唯一不显示气泡 | CleanupPagingReviewTests 校验能力和唯一段落。待对照真实段评、系统字典、字体预览和长章重排 |
| 备份与同步 | 部分支持 | StorageCore/SQLiteSourceStore、StorageCoreTests | 增加 `reader_activity` 表。备份 v2 包含历史及活动，v1 导入保留已有统计。刷新丢失当前章或下载时阻止破坏性替换 | 回放备份恢复及失败回滚。WebDAV 真实服务、冲突和跨版本大库待验 |
| 订阅与媒体 | 部分支持 | RSSCore/FeedPlan、App | Atom 相对链接继承 xml:base，过滤含凭据链接。保留漫画、朗读和音视频模块 | FeedTests 回放。媒体会话、中断恢复和真源操作待验证 |
| Android 桥接 | 平台差异 | RuleEngine、WebLoginCore、scripts/bridge-contract-report.py | 受限脚本环境、系统网页会话及原生请求代替 Android 专属 API。禁止按名称存在推断一致性 | 保留桥接清单，按失败样例增补双端行为测试。Web 管理、MCP、复杂调度仍列 P3 |

## 下载恢复与兼容范围

- 分组及关键词筛选共同限定新建、继续和取消操作。一个书籍 ID 只对应一个任务，多个分组中的同一本书共用它。暂停作用于正在运行的整个批次。按当前章创建任务时，SQLite 事务优先查找已保存章节的本地标识，目录插入或删除前序章节不改变起点。只有缺少标识的旧记录才用章号。已存标识失配会回滚整次建批，核对目录后再试。范围内进度单独按 URL 交集计数。
- 额度提示读取进程内实际状态。额度已耗尽的任务单列，其他来源可以先继续。到期但还有请求未结束时提示忙碌。下载页定时检查可用性，不发请求或续期。重新启动后保留历史原因和已存进度，旧进程的等待时间不会锁住新任务。模拟器的受控低额度仅在 Debug 隔离书库生效。
- 每本书最多记录 12 个近期滚动位置，按章节标识查找，随书籍和备份保存，不单独存正文。仅上一章或下一章按钮尝试恢复，明确的目录跳转和书签位置优先。章节边缘继续滚动时向前进入下一章开头，向后进入上一章末尾。滚动时手动点下一章不据分页估算写已读。正文变动仍按摘要核验和段落恢复策略处理。

- 多书队列和单本书的脚本批处理分开授权。独立脚本目录只执行一次 `getChapters(book)`，允许数组或 JSON 数组字符串。按原始行数计，最多 10000 行。每次传输最多 128 行，每个窗口受原有脚本消息大小限制。只提取标题、地址、卷名、会员和付费标志。传输合计最多 4 MiB、512 个窗口，展开后的书籍地址、章节地址和标题合计最多 32 MiB。仍受脚本虚拟机内存与时限约束，接近上限的超长标题可能提前触限。拒绝超限目录，不写入部分结果。按整本去重，保留不同标题共用地址的独立章节身份。这个改变不影响常规 JSONPath、DOM 和单次脚本返回值的上限。
- 进度、书签新增可选的行内位移。用 TextKit 行高的万分比表示，行间空白允许负数。旧库缺失位移按字符定位，无需迁表。进度中无效的位移退回原字符，正文更新后重新定位段落、换章及翻到指定页时清理不适用的位移。系统挂起、强退前仍可能丢失最后一次尚未入库的移动。

- 批量下载使用普通同源 GET。需要登录、POST 或脚本的来源无法靠批量操作取得这些能力。用户可在任务详情中确认移出队列并使用当前书源的单本规则。书源内容变更后暂停该书，已保存正文不动。原有单书记录没有批次字段，按原格式读取。新批次只增加可选批次号、顺序和书源摘要，批次内按选择列表顺序执行，不承诺多批次间先后顺序。单次选择的任务编码合计最多 32 MiB。
- 每个书源在进程内共享 5000 次请求、1 GiB 接收量、4 个并发名额。请求或流量耗尽后至少等到当前窗口结束（从起点计至少 30 分钟，覆盖耗尽前授权的有效期），且所有请求均已释放，才能通过用户主动继续下载开启下一窗口。普通请求、重试、切换书籍和提前点击均不刷新已耗尽额度。旧操作不能使用新窗口。站点的 HTTP 429 需另行等待。任务和落库进度可跨进程恢复，内存限额计数不跨进程持久化。
- 离线容量沿用 256 MiB。首次使用旧库时在同一事务汇总存量并创建插入、更新、删除触发器。后续写入按字节累计，支持目录级联删除和恢复。Windows 上用 Python SQLite 3.49.1 提取项目建表及触发器语句，内存库一万行，重复写入、更新、级联删除及回滚后与全表求和一致。五组各 100 次用量查询耗时中位数由 293.65 ms 降至 0.15 ms。此测量仅含查询，不含正文解析、磁盘和设备 UI。
- PR #2 在本机 WSL Swift 6.1.2 的独立可移植子集执行 36 项通过，含 29 项书源、2 项配额及 5 项滚动锚点测试。配额测试编入原始授权类、HTTPSOrigin、请求类型及 CookieVault 协议。Swift 语法解析、工作流 YAML、原生界面扫描和桥接清单通过。完整测试以同一代码提交的 macOS 结果为准。
- WSL 另用项目固定的 QuickJS-Swift 和实际目录接收类做隔离检查。测试环境补 Linux 的 autoreleasepool 兼容函数并禁用网络，未接完整会话和存储。10000 行数组和 JSON 字符串均保持顺序，10001 行、超过 4 MiB、乱序及坏 JSON 均拒绝。该检查只覆盖脚本和分批传输。

## 下一轮优先级

1. 优先补长按松手后二次拖动系统手柄、搜索长列表返回位置、TXT 和字典删除目标、系统取消滑动、VoiceOver 和动效中途旋转。继续覆盖多分组同书的界面操作、滚动到底跨章与回拉、临近章节末尾换字号和长时间等待后的额度恢复。用更多书籍实测任务列表和长篇阅读开销。随后推进文件书、WebDAV 冲突、EPUB 复杂排版和评论映射，再扩展媒体与 P3。
2. 在受控机器提供五个有权访问且规则特征不同的来源和上述固定 Android 版本的对照清单。按 `Tests/ContentCoreTests/RealSourceChainTests.swift` 设置 `LEGADO_E4_REAL=1`、`LEGADO_E5_SOURCE_FILE`、`LEGADO_E4_MANIFEST`、`LEGADO_E4_REPORT` 和 `LEGADO_IOS_REVISION`，在 ios/ 运行 `swift test --filter RealSourceChainTests.testExplicitFiveRealSources`。本轮 E4 增加进度、下载和清缓存重开校验，E5 保持原范围。输入和凭证留在仓库外，检查脱敏报告。当前没有这些私有输入，不计任何线上通过。
3. 用 iPhone、iPad 实测上述阅读链，覆盖切换和返回、亮暗及大字、旋转后段落、工具栏布局、飞行模式、重新启动和换源失败。检查旧系统材质和 iOS 26+ 原生玻璃。需要签名及真实设备。
