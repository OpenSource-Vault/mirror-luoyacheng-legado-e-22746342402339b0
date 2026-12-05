# 全功能移植矩阵 · A 阶段

上游 330e606c4d57e08adc056ff8ab7a4132c784da9a。以下 27 个功能组为源码/文档级初步审计，非真机通过。细项见 UPSTREAM-INVENTORY、UPSTREAM-CONTRACTS；B–E 按源码逐项展开，F 全量复核。

| ID | 原版能力 | 源码相对 app 包 | iOS 模块 | 状态 | 验收 |
|---|---|---|---|---|---|
| B01 | 书源格式 JSON/JS、字段、分享口令、源锁、导入导出、分组 | data/entities/BookSource.kt; ui/book/source; ui/association | SourceCore / SourceManagerView | 部分 | 无损往返、各入口、授权 JS 源执行 |
| B02 | CSS/XPath/JSONPath/Regex、组合、变量、URL 规则 | model/analyzeRule | RuleEngine | 部分 | 离线差分及错误行为 |
| B03 | JS/Java 桥、共享 JS、mainJs、事件、自定义按钮 | help/JsExtensions.kt; data/entities/BaseSource.kt | JavaScriptRuntime / JavaScriptBridge / JavaCompat / ScriptContextCore / ScriptNetworkCore | 部分 | 逐签名、执行链、隔离及回滚 |
| B04 | 网络、编码、代理、Cookie、登录 UI V2、验证码、WebView | help/http; data/entities/BaseSource.kt; ui/login | NetworkCore / WebLoginCore | 部分 | 授权域、登录复用及取消 |
| B05 | 多源搜索、精确过滤、去重、换源、封面 | ui/book/search; ui/book/changesource; ui/book/changecover | BookSearchCore / BookSearchView | 部分 | 同输入搜索/换源结果一致 |
| B06 | 发现动态分类、分页、详情、目录更新与分卷 | ui/main/explore; ui/book/explore; ui/book/info; ui/book/toc | BookSearchCore / ExploreView / BookDetailView | 部分 | 分类与目录差分 |
| B07 | 书源检查、异常分类、编辑调试、批量管理 | service/CheckSourceService.kt; ui/book/source | SourceCore / SourceCheckView / RuleDebugView / ScriptDebugView | 部分 | 异常可复现，批量事务 |
| B08 | 四栏导航、统一 UI、iPad 适配 | ui/main | ReaderApp / SourceManagerView | 部分 | 主要入口可达，真机布局 |
| C01 | 书架分组、排序、显示、封面、更新 | ui/main/bookshelf; ui/book/group; ui/book/manage | StorageCore / ReaderApp | 部分 | 批量与排序 |
| C02 | 正文/副文、批量正文、分页、净化、预加载 | data/entities/rule/ContentRule.kt; help/book | ContentCore / TypographyCore | 部分 | 正文和章节边界差分 |
| C03 | 排版、翻页、九宫格手势、自动阅读、自定义菜单 | ui/book/read; help/ReaderMenuConfig.kt; help/TextSelectMenuConfig.kt | TypographyCore / ChapterReaderView | 部分 | 真机交互与排版 |
| C04 | 书签、历史、全文搜索、高亮、笔记 | ui/book/bookmark; ui/book/searchContent; ui/highlight; data/entities/BookMemo.kt | SigmaCore / StorageCore | 部分/缺口 | 锚点、迁移、历史 |
| C05 | TXT/EPUB、文件类源、目录规则、文件管理、导出 | ui/book/import; ui/file; service/ExportBookService.kt | LocalBookCore / OfflineCore | 部分 | 编码、样式、插图、原文件 |
| C06 | 替换、字典、字体映射、选中文字 | ui/replace; ui/dict; model/analyzeRule/QueryTTF.java | ContentCore / JavaCompat | 部分/缺口 | 规则与字体差分 |
| C07 | 下载、缓存、恢复、目录变更 | service/CacheBookService.kt; service/DownloadService.kt; ui/book/cache | OfflineCore / StorageCore | 部分 | 断点、取消、清理 |
| D01 | 漫画、CDN、图像解码、缩放、横纵阅读 | ui/book/manga; help/glide | ComicCore / ComicReaderView | 部分 | 原图、位置、缩放 |
| D02 | 听书、HTTP TTS、系统朗读、段落跟读、后台 | service/AudioPlayService.kt; service/HttpReadAloudService.kt | AudioCore / SpeechReaderView | 部分 | 流式播放、锁屏、引擎 |
| D03 | 视频、浮窗、字幕、歌词、弹幕 | ui/video; help/gsyVideo | VideoCore / TimedTextPanel | 部分 | 授权流媒体及 PiP |
| D04 | RSS/Atom、动态订阅、网页脚本、收藏、未读 | ui/rss; ui/main/rss; data/entities/RssSource.kt | RSSCore / FeedReaderView | 实现待验收（静态分页新增） | 分页、样式、原文 |
| D05 | 规则订阅、多类型更新与冲突 | ui/rss/subscription; data/entities/RuleSub.kt | SourceCore / RuleSubscriptionView | 部分（手动更新、持久回滚、前台自动新增） | 版本、合并、恢复 |
| D06 | 段评摘要、详情、回复、投票、删除 | data/entities/rule/ReviewRule.kt; api/controller/ReviewController.kt | ContentCore / ChapterReviewView | 部分 | 授权读写、显式确认 |
| E01 | 定时任务、重启补跑、记录 | ui/autoTask; service/AutoTaskScheduler.kt | SourceCore / RuleTaskSchedule / RuleTaskCenterView | 实现待验收（前台任务） | 补跑、去重、系统限制 |
| E02 | Web/MCP 服务、调试与浏览器编辑 | service/WebService.kt; service/McpService.kt; web/mcp/McpToolServer.kt | 待建 WebServerCore / MCPServerCore | 缺口 | 契约、认证、限流、脱敏 |
| E03 | ReaderProvider、外部 API、URL Scheme、快捷指令、分享 | api/ReaderProvider.kt; api/ReaderProviderRoutes.kt; ui/association | 待建 PlatformBridgeCore | 缺口 | 系统等效及差异记录 |
| E04 | 备份恢复、AES、LAN、旧版迁移、WebDAV、同步 | help/storage; help/AppWebDav.kt; data/AppDatabase.kt | BackupCore / StorageCore | 部分 | 事务、加密、实际 WebDAV |
| E05 | 主题、底栏皮肤、自定义菜单、设置、诊断、更新、服务器 | ui/config; ui/about; help/BottomBarSkinManager.kt; constant/PreferKey.kt | AppearanceSettingsView / DiagnosticsCore | 部分 | 设置逐项有效 |
| F01 | 全矩阵、真机、性能、安全、无障碍、GPL 发行 | 完整上游树 | 全部 | 未验收 | 无未批准差异、实际 IPA |

状态：未核验 → 缺口/部分 → 实现待验收 → 自动化通过 → 真机通过。任何系统差异需记录原版行为、替代方案、残余限制与用户确认，不得未经确认关闭。每个功能 ID 关联原版源码、iOS 实现、测试和设备记录；文件索引不等于功能已实现。

## B/C 强制阶段门槛

B01–B08、C01–C07 必须逐项完成并具有可复现验收证据，方可将 B/C 标记为完成。用户最新指令允许 D01–D06 开发先行；此为开发顺序例外，不豁免 B/C 或最终发行门槛。CI 成功不是完整功能等效证据。未通过真机验证、未解决原版差异不得提前关闭；所有不可等效的 Android API 需记录并向用户报告。不得用空实现或占位状态冒充完成。

当前退出阻塞与设备验收要求见 [BC-EXIT-CHECKLIST.md](BC-EXIT-CHECKLIST.md)。


D 集中开发批次：D01 漫画 1–3× 缩放及横向滚动；D02 前台听书定时停止；D03 视频进度拖动；D04 当前分类最多5源串行刷新、逐源提交；D05 书源/RSS/替换规则三类手动订阅，保存最近地址、差异预览及原子 CAS 防止覆盖后续编辑，替换规则追加与本页撤销；D06 静态段落计数摘要并进入指定段落评论。新增 CAS 和摘要测试。CI #70 上一批已成功；新批次尚待 CI，不能标记完整 D 或 B/C 完成。未完成：完整多订阅持久模型、源级回滚、自动/静默更新、原版脚本订阅、媒体流式/后台/PiP/阅读位置、动态 RSS、评论写入与原版差分、真机。


CI #71（88536b3，47500009243）已完成全部测试与双架构构建。D01 本轮增加目录位置、漫画页码和有序 URL manifest 摘要持久化，恢复需摘要一致（不等于图片内容哈希）；纵向可见页/横向翻页共用阅读记录，分卷导航跳过。D02 系统朗读范围跟读、UTF-16 字符边界校验和有限间隔保存。D05 多达64条订阅配置持久化（UserDefaults，暂不纳入逻辑备份）、最近应用时间与替换规则重复追加保护。新增 manifest、目录配置、朗读范围和幂等性测试。待集中 CI；动态/自动订阅、完整回滚、音视频后台及流式、评论写入、设备验收仍未完成。


CI #72（8f94576，47502291805）全部测试及双架构通过。新增 D02 自定义静态 HTTPS GET 在线朗读（用户确认发送正文、单批12段、每段400 UTF-16、2 MiB 音频、同源拒绝重定向、可取消）；D03 原生 AVPlayerViewController 画中画入口及会话，设备实际 PiP 未验证；D05 本页覆盖来源定义 CAS 恢复，保留新增来源和关联收藏；D06 静态详情及嵌套回复读取。上游固定版本 ReviewRule.kt 将投票/发表/删除字段标为后续实现，不能推测写入协议。未完成原版 JS/登录 TTS、后台/锁屏、流式媒体、动态 RSS、持久回滚与自动订阅、真实源及真机；D 仍非全量验收。新批次统一 CI，不发行。


按用户最新要求，开发顺序从 D 转至 E；D 剩余差异保留为跨阶段发行阻塞。D02 音频接入锁屏 Now Playing 元数据、播放/暂停/15秒跳转/进度遥控；真机后台未验收。D05/E01 新建可持久化前台定时任务，支持书源/RSS 订阅，每1/6/24/168小时、每轮最多3项，默认禁用且启用需确认；仅新增缺失来源、不覆盖本地配置、无脚本；重启保留尝试时间、到期补跑、取消/停用及防旧完成覆盖；iOS挂起时不保证运行。新增调度单测。CI #74 单测已通过，双架构仍待最终结果；E 新批统一 CI。未实现完整流媒体、跨域漫画、复杂 TTS/后台、替换规则自动更新、原版 JS 任务及系统后台调度，保留验收门槛。


CI #75/#76 已完整成功（模拟器与 ARM64）。本轮 E01 共享前台/后台任务执行器，加入 SwiftUI BGAppRefreshTask、系统授权开关（默认关闭）、最近到期计算和前后台互斥、每次后台最多1项；iOS 调度非精确闹钟，仍须真机。E04 WebDAV PROPFIND Depth:1 目录备份列表（同源直接子文件，拒绝跨域、XML DTD、非备份后缀，选择后手动下载预览）。对照上游 AutoTaskSchedulePolicy.kt、AppWebDav.kt、ReaderProviderRoutes.kt、McpToolServer.kt：原版 Cron、脚本任务、按书同步、远程书籍、Web/MCP 写操作与调试、ReaderProvider 16 条路径尚未全等效。B/C/D/E 所有未验收项继续阻塞 F，用户明确要求等效验收后再进 F。此批统一 CI，不发行。


本轮按用户指令不更新 CI 请求、不发行。B03 网络授权桥支持 getZipByteArrayContent 的 HTTPS 输入，沿用配额及同源授权，CRC/64KiB 单条输出，hex 路径保留；C05 原 EPUB 离线排版预览（manifest 资源白名单、独立 WebKit scheme、外网拦截、禁 JS、CSS/图片/字体，独立于文字阅读器进度）；D03 Bilibili 风格 XML 弹幕解析、视频跳章跳过分卷及异步 seek 隔离；D05 替换规则 CAS 回滚持久化；E02/E03 按明确选择的书源/RSS/书架/目录快照提供六条只读 ReaderProvider 风格 HTTP 路径（非 Android ContentProvider 完整等效）；E04/E05 独立设置 JSON 迁移，校验后覆盖，所有联网任务重置关闭。CI #78 已全部通过，4d35688 及本轮未运行 CI；新功能仍须真实源、真机、系统差异与全量回归验收。未实现全部 Rhino/Java、登录、网络 WebView、字体映射、动态脚本、流媒体、MCP 写入、完整 ReaderProvider 及多设备进度同步等，不能标为等效完成。F 保持锁定。


D03 追加明确授权的同源未加密 MPEG-TS HLS VOD：严格解析媒体列表及简单主列表（选择首个清晰度），仅重写为本机临时令牌路径，回环 127.0.0.1:18766，最多4连接、3并发远端请求、12MiB单片、1GiB会话限额，不转发登录 Cookie/认证字段，不访问未授权域，拒绝加密、直播、字节范围清单、fMP4、分离音轨和未识别扩展；支持播放/跳转进度恢复及离页清理，新增纯解析和片段边界测试。未运行新 CI 或真机；系统播放及网络兼容待验收。按用户要求不触发 CI，不发行、不虚报 BCDE 完整等效。


本轮优先处理独立差异：D05/E01 自动任务新增替换规则订阅类型3，严格导入与去重追加、持久回滚，保持既有规则及显式授权；D02 32条自定义 HTTP TTS 引擎配置保存/编辑/删除、每批确认，AVAudioPlayer delegate 确认自然完成后才推进位置；新增回归测试，未运行CI。F仍锁定。


E04 单书进度文件与 WebDAV 新文件上传回读校验、下载预览、书籍/目录身份严格校验及 SQLite CAS 恢复，保留书签和正文。新增回归测试；未执行 CI 或真机，不发行。按剩余复杂度将未完成差异聚合为两个专项：① 原版规则、脚本、网络登录/字体/源协议兼容（含文件源、动态任务、段评、MCP 写入等）；② iOS 平台、媒体协议、同步、真机和全量验收（含 HLS 扩展、后台、完整 Provider/设置等）。聚合不表示仅剩两个具体功能，也不豁免其余差异；F 仍锁定。


两个专项集中集成：B03 新增 getZipStringContent（本地/授权网络、明确编码或 UTF-8/BOM/GB18030/Big5 尝试）、ajaxTestAll（最多6项，原请求授权、拒绝跳过限流、超时上限）、log 返回原值（不持久化用户脚本私密日志）；D03 HLS 主列表手动序号选择并修正条件；E05 设置迁移包含朗读引擎，旧文件不覆盖引擎列表。此前 4d35688 至 681d05c 的多批累计变更纳入本轮统一 CI。尚未实现完整 QueryTTF 字形反查、Rhino/Android 对象、复杂自动登录、所有原版脚本任务/文件协议、媒体扩展、Provider/MCP 写入、自动跨设备同步，及真机/真实源差分。F 未启用；CI 成功只证明自动化验收，不证明完整原版等效。


用户最新指令：未关闭差异不再阻塞 F 候选开发，但保留为完整等效与正式稳定版验收事项。详见 DEFERRED-PARITY.md，F 入口须 CI 同提交全通过。CI #79 277/277 tests，模拟器编译错误已修复，ARM64 尚未验收。不得将延期视为完成。
