# 未完成能力报告（长期开发纪律）

原版基准：CCSSNE/legado aa8819f383933923c4355801420e531aa80482f5。每个重点未关闭能力必须列出源码位置、已确认调用链/缺口、原思路问题、技术难点、拟解决路径、外部依赖、验收条件及证据。未知原因标为假设；不要将计划/候选/合成单测等同于完成。按 CCSSNE-E2E-GATE.md 实施真实双端验收。

## E1 尚未关闭

| 能力 | 代码缺口与实现难点 | 思路与关闭判据 |
|---|---|---|
| 强制租约 | SearchPermission、ScriptNetworkPolicy、SourceHTTPClient、LoginPolicy 仍有 nil 默认值；离线缓存构造与真实网络入口混在同一类型。后台刷新、RSS、规则订阅、HTTP 朗读及外部文件另走客户端。 | 区分离线解析与已授权联网类型；逐个迁移 host 确认边界后使网络构造强制非空；不能以自动签发替代真实授权。静态审计全部生产调用点，并以无 lease/跨源/revoke/expiry 回归证明没有旁路。 |
| 即时 Cookie 撤销 | LoginRegistry.cookieGeneration 仅下次使用清旧 jar，registry 是 actor，store 为同步加锁类型；WKWebView 和临时 ScriptLoginSession 有独立 jar，正在使用的凭据可能尚未清除。 | 先同步提高 generation，后异步通知各注册会话，停止新请求并清理内存/持久 Cookie；避免锁中 await，处理中断与持久化失败，保证下次启动不复活旧凭据。撤销与重新授权竞争测试，验证没有旧 Cookie 注入。 |
| 统一额度/取消 | SourceScriptNetwork 按 evaluation 计数，HTTP 客户端按单次正文上限与 RateGate，HLS 另有请求/字节限制。重复桥或新客户端可使累计额度不一致。URLSession 等待响应头时不能靠正文循环即时中止。 | 同一 OperationLease 持有线程安全累计账本；明确请求预留、实际流量、并发许可释放及错误映射。所有客户端共享账本；用可取消 task/受控 session 追踪活跃请求，按代际撤销。测试并发竞争、额度耗尽、慢响应和过期。不能收回已送出的字节。 |
| WebKit | WebLoginSession 导航代理不能覆盖所有 fetch/XHR、图片与已有网页脚本；内容规则是静态域限制。 | 保持同源白名单，撤销时关闭会话并清除临时数据；不可宣称 WebKit 是完整网络防火墙。真机测试主导航、子资源、Cookie、撤销和竞态。 |
| HLS/漫画 | 本轮候选已将 HLSLoopback、ComicLoader 接入 lease；播放器已缓存分片无法撤回，长视频可能超过 30 分钟；CDN 必须保持独立匿名权限。 | 不自动续期；显式续权策略另验收。验证 HLS 真机播放、切清晰度、撤销停止后续分片、CDN 拒绝带凭据/跨域脚本。当前仅合成测试候选。 |
| 后台刷新/RSS | BookDetailView.startAutoRefresh 使用旧静态权限；FeedPlan/OriginalFeedContentPlan 及各独立入口未统一。 | 把用户明确开启的后台授权与单次交互租约区分；到期停网络且保留本地数据；不能因定时任务自动复活撤销授权。RSS 列表/详情/批量刷新共享同一任务租约，缓存离线仍可读。 |

## 原版功能后续阻塞

| 能力 | 代码与技术难点 | 关闭判据 |
|---|---|---|
| E2 Jsoup/DOM | RuleEngine 目前部分通过 HTML 字符串分割和重解析丢失 parent/sibling；QuickJS 原生值无 Java 对象关系。 | 按调用链建立受限节点句柄和对象方法表，Document/Element/Elements 保留文档生命周期；未登记方法明确错误；至少 3 条真实源 Android/iOS 对照。 |
| E3 AnalyzeUrl | StaticRequestRule 主要静态模板，嵌套表达式/编码/动态 header 与 Android AnalyzeUrl 求值顺序不同。 | 受限模板分词、上下文求值、请求规范化和授权分层；固定规则与输入比对 method/URL/headers/body。 |
| E4 真实源 E2E | 当前 CI 是合成 fixture 和构建；无 Android/iOS 同源运行结果。 | 先 5 条简单 HTTPS 源导入→搜索→详情→目录→正文，记录真实差异，逐步扩至复杂登录与 464 源。 |
| UI/排版/外围 | SwiftUI/UIKit 与 Android XML、CoreText 与原版分页非天然等效；RSS、Web 服务、备份、媒体仍有未实现契约。 | 按原版逐页面布局/操作/数据语义对照，真机验收；不提前声称完整稳定版。 |

本轮仅基础设施，无 E2E。未执行的测试不得标为通过。默认 HTTP、任意跨域、任意 Java 类加载仍为有意限制，不与未移植混写。

## C24/C25 候选更新

- 强制租约：AnonymousSearchTransport 真正发送入口已经改成 guard let lease + store identity + sourceKey + capability。空租约保留在离线规则模型，不允许在此 transport 发送。合法旧调用仍须审计；前台自动刷新只在用户重新开启时授予 30 分钟租约，长周期更新仍需单独持久后台授权设计。待 CI；不得标全仓无旁路。
- 共享额度：SourceQuotaLedger 按源与撤销代际维护请求尝试/并发计数，SourceRequestReservation 幂等 release；performAuthorized 在发送前保留，退出释放并发；已预留尝试不退款。源级请求上限5000/并发4为暂定安全上限，脚本仍受单次小额度。字节数、重定向逐跳、WebKit/旧 transport 未覆盖。回归见 C24/C25 台账，待 CI。
- 即时 Cookie 清理：仍需事件广播、会话取消及带 generation 持久化，不把下次使用前清理称即时。WebKit 子资源限制仍存在。E1 未关闭，无真实 E2E。

### C26 撤销事件候选

已实现源级一次性 AsyncStream 失效通知、注册表旧代际清理、登录 HTTP client 永久失效与取消、脚本临时会话及 WebView 关闭/清临时数据；候选待测试。未完成：Cookie/凭据持久化代际标记及跨进程崩溃恢复、WebKit 子资源真机对照、登录清理竞争、全部旧 API 迁移及统一字节额度。不能宣称即时物理清除或全入口无旁路。#100 已全绿；强制租约测试等待候选 CI。

### C27–C29 候选更新

#101 唯一测试失败已定位为旧测试未传强制 lease，改测试验证正确边界而非放宽授权。RSS 刷新/正文、多项显式用户下载/朗读、管理页禁用删除撤销接线已修改。仍未完成：RuleTaskRunner 长周期授权、源编辑/覆盖自动撤销、旧 SourceHTTPTransport/perform 调用审计、Cookie 持久代际、WebKit 真机及在途取消。直接用户下载短租约彼此隔离，不代表全局书源授权统一。E1 候选待 CI，E2 不提前启动。

### E1 最终收尾候选 C30–C32

已编写 HTTP 结构化取消与到期检测、持久凭据代际封装、长周期定时任务明确授权。Keychain 旧无代际数据需重新登录，旧定时任务需重新确认；新测试待 CI。剩余：真实慢响应取消验证、WebKit 子资源真机测试、来源编辑/覆盖撤销的原子化、全仓旧网络调用审计、累计字节/重定向额度和真实 E2E。

### E2 候选 C33–C35

已实现 Jsoup 只读对象链、单次执行 DOM arena、显式 CSS 嵌套规则节点引用及常用 List/Map 读方法；未完成主规则引擎跨阶段 DOM 句柄迁移、完整 CSS/Jsoup HTML5 语义、Java 通用对象与 Android/真实源差分。验收必须运行固定 Android 原版与 iOS 同输入，至少3条真实源调用链；当前仅合成 fixture 候选，不是 parity-tested。

### C36–C38 跨规则候选

在线搜索/详情/目录的 CSS/XPath 节点现在通过响应级 arena 的类型化值传递，JS 结果可保留受控节点。仍需同步解析、RSS/媒体列表及所有混合规则的审计；非 CSS/XPath 数据的旧字符串化不能泛称完全等效。高级选择器只实现有限子集；Kanna/Jsoup HTML5 差异、通用 JVM 对象、Android 真实源执行证据仍未关闭。新回归待 CI。

C39 补充候选：同步搜索/详情/目录、自定义 RSS、评论/回复迁移至节点值；静态高级 CSS 同编译器；实际节点尺寸限制保留，脚本内 JSON 序列化语义不因跨阶段导出而改变。仍未完成全部混合规则（尤其任意嵌套对象与 XML）、Jsoup HTML5/高级选择器、Java 对象全契约及真实源差分。待 CI；不标 E2 完成。

### E3 initial candidate

InlineRequestExpression adds pure expressions to search URL and request option templates; no new network path. Balanced braces and quotes, no regex/template literals/comments; original AnalyzeUrl evaluates broader JS and option.js, and uses Java query/form encoding. Those and discovery/detail/TOC/content URL option handling remain incomplete. Test against Android generated method/URL/headers/body before parity status. #106 CSS test corrected; candidate pending CI.

### E3 C41–C43

新增混合 URL 脚本、option.js、发现模板与有限传统字符编码；代码仍使用严格 JSON 和受限纯脚本，混合脚本网络/持久变量、复杂分词、完整 query/form 编码、retry、WebView、正文与目录 URL options 尚缺。原版 Android 请求差分未执行，不关闭 E3。新增测试待 CI。

C44：有限 GET retry 已编写；每次重新计费，POST 不自动重试，最多两次，暂定工程策略。原版完整重试及传输适配器重新构造请求时的 retry 传递仍需核查。新增测试待 CI。

### Reference-guided C45–C47

Aminark/legado-ios 47175e1 is implementation reference only; CCSSNE original product scope unchanged. Added lease checks for rule result delivery, compound class semantics and static book/toc/chapter request-option metadata. The latter keeps current URL IDs stable and revalidates stored options, but same URL different search requests can still deduplicate; Android export/import of the iOS-specific metadata, pagination and UI POST authorization need more tests. No complete WebView, SwiftSoup migration or original Android runtime evidence; not closed. Candidate pending CI.

### C48–C51

Added bounded request option grammar (not arbitrary GSON or JS evaluation), literal legacy encoding, static TOC/content pagination options, request fingerprint and result delivery checks. Existing URL identity and offline cache semantics retained. Still need complete query/escape semantics, dynamic pagination with book/chapter variables, same-URL book identity, full scoped @put/@get and DOM parser parity, WebView/real-device evidence and full network exit audit. Tests pending CI; Android parity not claimed. Reference Aminark only, CCSSNE sole product baseline.

C52–C54: leading static @put and standalone @get share variable bridge with java.get/put, transient list scopes and pre-commit authorization. Remaining mixed directive syntax, full transaction across multiple rule stages, identical JSON item scope, dynamic URL replay, WebKit and network audit require further evidence. New references are implementation study only; no added features. Candidate pending CI.

C55–C56: dynamic extracted TOC/content pagination passes current book/chapter variables and page into bounded request evaluator. Supports comments and non-interpolating template literals; nested interpolation, regex and division lexer remain partial. No new network access. Tests pending. Still no complete WebView request execution or real-source parity evidence.
