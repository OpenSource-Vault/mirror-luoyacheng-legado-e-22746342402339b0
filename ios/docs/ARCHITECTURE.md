# 架构与开发约束

基准：main @ 8b87c5aba4df91c39a3a0939a68a1180b9f2ee1c。开发分支固定 legado-E-iOS。名称阅读，图标沿用原版（只做 iOS 格式适配），iOS 17+。

现有模块：SigmaCore（JSON 值模型）、SourceCore（书源/订阅源导入、去重、旧文件存储兼容）、App（SwiftUI 入口）。0.2 新增 StorageCore（系统 SQLite、事务与旧 JSON 迁移）和 NetworkCore（URLSession、会话 Cookie、编码、固定窗口限速）。不额外引入数据库依赖。后续模块按需建立：RuleEngine（CSS/XPath/JSONPath/Regex 与组合规则）、JavaScriptBridge（JavaScriptCore/JsExtensions 与 WKWebView）、ReaderCore（Core Text/UIKit）、MediaCore、SyncCore。模块通过协议注入依赖，脚本默认不执行，不开放任意原生接口。

参考顺序：Legado-E 基准源码为行为准绳。Aminark/legado-ios、FactorCitrus/Juyue 参考书源、订阅、脚本桥接；CHANG-JUI-LIN/Yuedu-reader 参考阅读排版。逐项核查许可证与测试后才复用代码，记录来源与修改；不提前引入新功能。MD3、LegadoTeam、Archive、R 后续增强另行规划。不得将导入成功等同于兼容成功。

iOS 受沙盒、后台调度、App Store 动态脚本政策限制；用等价能力替代并记录差异。不预置书源，不绕过访问控制。后台下载需验证系统允许的任务与断点恢复。

0.2.1 网络边界：每源独立客户端，默认不跨源重定向；仅 HTTP(S)，默认 TLS 验证。Apple 使用 AsyncBytes 限制读取体积，Linux 测试路径下载后检查。Cookie 默认仅会话；可显式注入 KeychainCookieVault 与源 ID 保留未过期的持久 Cookie，未接入 UI。书架数据库保存书籍/章节原始字段，目录原子替换并级联删除；尚未实现书架功能。

0.3 新增 RuleEngine，依赖固定 Kanna 6.0.0（MIT，libxml2 CSS/XPath，来源 https://github.com/tid-kijyun/Kanna），JSONPath 子集与正则、组合规则、静态 URL 独立实现。离线调试页不联网，不执行脚本。尚未实现 JavaScript 及节点上下文、多模式流水线、正则硬超时。

0.3.1 RuleEngine 可生成 NetworkCore.SourceRequest，解析严格 JSON 静态选项与页码候选，不直接发起网络。脚本及 WebView 等明确拒绝，待 0.4 接入权限隔离。

0.4.1/0.4.2：JavaScriptRuntime（QuickJS，固定修订，独立运行时、内存软上限及中断回调）→ JavaScriptBridge（白名单 JSON 调用）→ JavaCompat（纯 Swift 工具）。无 std/os、网络、文件、计时器、原生类反射；仅离线手动调试。中断为引擎定期检查，非进程级硬隔离；不自动执行第三方脚本。

0.4.3/0.4.4：ScriptContextCore 管理源级会话、元数据白名单、分层变量快照及回滚；ScriptNetworkCore 实现授权策略、异步 NetworkCore 适配、同步 JS 回调等待与取消、请求配额，默认无网络权限。生产环境仍需宿主源注册器、持久化及 DNS/IP 策略；不开放自动运行。

ScriptContextCore 可显式注入 StorageCore.SQLiteSourceStore，按源保存版本化变量快照；CAS 防止并发会话覆盖。失败不提交，未接用户书源入口。NetworkCore 支持显式 opt-in 返回非 2xx 响应，默认行为保持原样。

WebLoginCore 依赖 SourceCore/NetworkCore；WebKit 非持久浏览器与同源 HTTP 登录客户端通过 LoginRegistry 显式同步；Keychain 可选。页面 JS 仅为网站自身 JS，固定 HTML 提取运行于 defaultClient，不向脚本暴露 Cookie 或原生 WebView。内容规则不是 DNS/IP 防火墙。

0.5.1：SourceCore 新增管理模型、过滤和元数据补丁；StorageCore 事务执行导入冲突策略、批量修改、CAS 全量编辑、删除源及源脚本变量；SwiftUI 来源管理页面使用同一 SourceRepository，不新增外部依赖。删除不会删书架或 Keychain 登录，需用户先清除登录；导出定义可能包含自定义敏感字段，需明确确认。

0.5.2：BookSearchCore -> SourceCore / NetworkCore / RuleEngine；仅显式选择的同源 HTTPS 静态 CSS/JSONPath 书源、匿名客户端、最多 12 源与 3 并发、结果逐源返回及取消。在线语法比离线更严格，禁止脚本、正则、XPath 及动态模板。结果不自动加载封面、不进入远程详情。登录复用、跨源链接、完整搜索兼容待后续。

0.5.3/0.5.4：BookSearchCore 复用 StaticPageRequest 和匿名客户端，增加 ExploreCategory、BookDetailPlan；App 单独 ExploreView、BookDetailView、LocalShelfView。StorageCore 原子新增书籍+目录，不覆盖已有记录。保留模块依赖方向。

0.5.5/0.5.6：BookSearchCore SearchGrouping/SourceSwitch/SourceChecker，StorageCore 原子换源，UI 显式选章和同源检查，保留旧位置快照但不承诺字符偏移映射。根视图共享匿名搜索 transport。

0.6.1/0.6.2：ContentCore 依赖 BookSearchCore 既有 transport/授权及 RuleEngine/Kanna；正文静态 JSON/CSS 规则，拒绝脚本/付费动作/多页及任意正则。ChapterCache 独立 actor，Caches 目录，哈希键绑定源定义、书与章，默认128章/32MiB LRU，可清理。TypographyCore 独立 Core Text 测量及绘制，UTF-16 连续页跨度和组合字符边界；App 连接书架目录。正文下载、跨章节自动翻页、持久进度、主题/字号和真实 UI 测试待后续。

0.6.3/0.6.4：TypographyCore ReadingPreferences（全局设置、系统/白纸/米黄/护眼绿/夜间/HEX 自定义）；SigmaCore ReadingPosition/ReadingBookmark；StorageCore CAS 更新并校验章节身份，UI 串行保存。阅读位置以 UTF-16 offset 及正文 SHA256 标识，重排不覆盖锚点；正文变更回到章首。换源书签保留为旧源归档，不自动映射。
0.6.5/0.6.6：ContentCore 增加 TextCleanup、CleanupPreferences、ChapterReviewPlan；缓存保存未应用用户替换的解析文本，显示层转换独立，摘要变化重置锚点。多页正文单链接链，最多8页/512KiB，已知目录边界、循环拒绝、全部成功才写缓存。只读评论采用明确同源 GET、iOS 扩展占位符 chapterUrl / paragraphIndex；非原版动态协议，不自动匹配段评。
0.7.1/0.7.2：LocalBookCore 解析 TXT、BOM/UTF8/GB18030/Big5 及手动 UTF16，内置标题识别或固定分节；SHA256 原文件标识。StorageCore local_chapter_text 外键级联，书/目录/正文事务插入；独立于 Caches。阅读器以本地数据库正文复用排版、净化、进度与书签，无网络请求。
0.7.3/0.7.4：LocalBookCore 使用固定 ZIPFoundation 0.9.20，内存有界解包、CRC校验、拒绝路径穿越/符号链接/加密；解析 container/OPF/spine，EPUB3 nav / EPUB2 NCX 文件级标签。复用 inert HTML 文本提取及 TXT 分节；ImageIO 限尺寸转换 JPEG 缩略图，独立 local_book_assets 外键事务。阅读器复用本地状态；插图通过章节独立查看，不做原版 CSS 排版。
0.7.5/0.7.6：OfflineCore 复用 ChapterLoader 与共享限流 transport；SQLite offline_jobs/chapters 独立于临时缓存，按章提交，任务 UUID 校验、目录更新/换源/删除级联。书架筛选、排序、分组、局部元数据编辑和批量事务删除。无后台常驻下载。
0.8.1/0.8.2：ComicCore 复用 BookSearchCore 静态搜索、详情、目录，按来源类型2保存 readerMediaType；ComicPlan 严格同源图片列表，ImageIO 有界缩略图，ComicCache 独立可清除缓存。漫画视图独立于文本阅读与永久离线下载。
0.8.3/0.8.4：AudioCore 静态听书类型1、同源音频请求和有界音频数据、TTS UTF-16 段落；共享匿名网络限流，普通请求仍512KiB，显式音频8MiB。AVAudioPlayer 内存播放，不直接交给系统网络播放器。音频书的 ReadingPosition.offset 单位为秒，摘要绑定音频字节；TTS 复用正文字符位置。配置后台 audio，实际锁屏需真机验证。
0.8.5/0.8.6：VideoCore 静态类型4、同源有界文件请求、保守 ISO BMFF 检查及 TimedText；本地临时文件 AVPlayer 播放，秒数/摘要持久位置；SRT/VTT/LRC/JSON 时间轴纯文本、本次会话，不请求外部资源。
0.9.1/0.9.2：RSSCore 标准 RSS2/Atom XML 有界解析、原版静态列表子集，复用匿名限流 transport；SigmaCore FeedArticle，StorageCore rss_articles 事务保存，源删除级联；纯文本订阅读器、分组、未读及收藏，无自动刷新与外部资源加载。
0.9.3/0.9.4：StorageCore 固定八表逻辑备份、SHA256、关系校验、恢复CAS及本地安全副本；BackupCore WebDAV HTTPS HEAD/GET/PUT、条件创建、回读核验。无自动同步或原始SQLite导入。
0.9.5/0.9.6：RootView 紧凑 TabView、宽屏 NavigationSplitView，统一原生外观与设置入口。DiagnosticsCore 固定事件代码有界会话日志、文本导出；StorageCore 事务统计永久记录大小，缓存独立清理。

## A 阶段新基准与分层

LegadoTeam/legado @ 330e606c4d57e08adc056ff8ab7a4132c784da9a 成为功能权威。Package.swift 现有 22 个库产品：SigmaCore, SourceCore, StorageCore, NetworkCore, RuleEngine, JavaScriptRuntime, JavaScriptBridge, JavaCompat, ScriptContextCore, ScriptNetworkCore, WebLoginCore, BookSearchCore, ContentCore, TypographyCore, LocalBookCore, OfflineCore, ComicCore, AudioCore, VideoCore, RSSCore, BackupCore, DiagnosticsCore；CSQLite 为系统 target。保留模块与依赖注入，不推倒重来。UI→业务→解析执行→数据/平台，禁止 UI 直接访问数据库或运行时。新增职责按实际需求独立模块（规则订阅、调度、字典、Web/MCP、同步、平台桥、导入、历史、主题），不重复原模块。Storage 版本迁移、事务、原字段保留、回滚；源级网络/脚本权限、Keychain、日志脱敏、资源配额。
