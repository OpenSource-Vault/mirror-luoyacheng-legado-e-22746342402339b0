# CCSSNE iOS 源码问题台账 · 第二十九批

基准：上游 aa8819f；最近通过 CI：#95 e94e23f。新实现待 CI。仅为本轮已检查问题与现有阻塞，不是穷尽清单。

| 编号 | 代码位置 / 根因 | 本次处理 / 未完成 |
|---|---|---|
| C01 | ScriptRuleBridge：getString(rule,false) 误作不支持的参数 | 区分 getString 布尔重载与显式内容，测试 true/false |
| C02 | ScriptRuleBridge：缺少 AnalyzeRule.getString 末尾 unescapeHtml4 | HTML4Entities 单次替换，252 个标准名称及数字实体；不再次解析 HTML；未知实体保留。非法 Unicode、边界与 Android 差分仍需验证 |
| C03 | ScriptRuleBridge：普通选择器空 URL 返回空而非 baseUrl，单值 URL 与列表共用过滤逻辑 | 单值路径单独处理，仍限制 HTTP(S) 和无 URL 凭证；复杂选择器与重定向语义待核实 |
| C04 | SourceScriptNetwork：ajax 非 2xx 被归为 NETWORK_INVALID；RuleError/DecodingError 泛化；体积限额混为拒绝 | 分离 NETWORK_HTTP_STATUS / NETWORK_INVALID / NETWORK_BODY_LIMIT，错误不带私密数据 |
| C05 | SourceScriptNetwork.connect：Dictionary.merge 区分大小写，导致 Accept/accept 冲突；缺 NUL 校验 | 覆盖按大小写无关，拒绝重复字段与 NUL |
| C06 | StaticPageRequest：源级同名大小写冲突可能被字典迭代顺序掩盖 | 先检查源级重复，再按大小写无关应用请求覆盖；新增 SearchTests |
| C07 | SourceScriptNetwork：不可撤销的实例授权快照，批次内无法停止后续请求 | host-only revoke，入口/额度/发送前/轮询/返回检查；取消是尽力而为，无法撤回已发出请求；尚未接入持久授权、UI 或其他网络通路 |
| C08 | JavaUtilities/JavaUtilityBridge：Hutool 与 Android Base64/Hex 的 null、非法字符、奇数位、Java charset replacement 语义不同 | 上批已有 UTF-16、UTF-8 合成绿；仍需针对 Hutool 版本与原版执行结果逐项确认 |
| C09 | RuleEngine/OnlineRuleSession：仅支持受限 CSS/XPath/JSONPath/正则，@put/@get 与任意 {{JS}} 被拒；DOM 碎片失去父节点及真实 Rhino 对象 | 不放开任意正则或宿主反射；需语法解析器、变量事务、对象白名单和原版对照 |
| C10 | StaticRequestRule：仅接受严格 JSON 参数和少量字段，动态 js/webJs/charset/retry 等尚不完整 | 现有动态 source.header 独立离线执行；AnalyzeUrl 选项脚本与编码仍需统一契约 |
| C11 | SearchPermission / ScriptNetworkPolicy / LoginPolicy：各自授权快照，HTTPSOrigin 不是 DNS/IP 防火墙 | 需单一 host 授权存储、撤销接线、跨域与 HTTP 明确确认、重定向与地址安全；不全局关闭 ATS |
| C12 | SourceScriptSession：章节/书/源变量已实现，原版 ruleData 作用域、@put/@get 与完整 Rhino coercion 未完成 | 保持现有事务回滚，逐步接入原版规则语法 |
| C13 | Cookie / WebView：已有同源登录与 CookieVault；真实站点可能需要跨域、复杂登录脚本、验证码及重定向 | 需权限与会话隔离统一、真机验证；不上传 Cookie/凭证 |
| C14 | B03–B09：真实源、UI、Web、RSS、字体、媒体、备份仍有实现与验收差距 | 参见 CCSSNE-BLOCKERS.md 与 CCSSNE-USER-HANDOFF.md，非本批完成 |

新代码未获本批构建结果；不标记 parity-tested，不发行 IPA。上游对照 AnalyzeRule.kt 163–329、740–770 与 AnalyzeUrl.kt 140–264。

## 第三十批补充

- C01–C07：CI #96 通过 iOS 合成回归；Android 实测未执行，不提升为 parity-tested。
- C08：本地 OpenJDK 21.0.12.1 参考探针证明 ASCII、ISO-8859-1 不可映射字符替换为 '?'（每个 Unicode 标量）；ASCII 非法高字节解码为 U+FFFD。补齐对应桥接与脱敏 UTILITY_* 错误，新增 JSON fixture。GBK 可映射字符、Hutool Base64/Hex 容错与 Android 对照仍待实测，不宣称完整。fixture 明确分开 JDK、源码/规范预期和 Android 未验证。
- C11：新增 SourceAuthorizationStore/Lease，有期限、按源和精确 HTTPS origin、代际撤销、独立 Keychain 服务（可选）。SearchPermission、OnlineRuleSession 脚本桥与 AnonymousSearchTransport 增加可选租约检查。旧调用不自动迁移；尚未接入 App 全局授权管理、全部 WebView/Cookie/媒体/RSS 出口。撤销阻止后续检查点，不保证撤回已发请求；持久撤销写入失败须由宿主处理。HTTP/跨域仍不新增例外。

## 第三十一批：C15–C19 授权链修复（第一部分）

| 编号 | 根因 | 实际改动与限制 |
|---|---|---|
| C15 | MainSourceEngine 新建匿名权限丢失 lease | anonymousScriptGrant 集中派生、保留 lease；发送前后验证；MainSourceEngine 脚本桥传入 lease。待 CI |
| C16 | InlineSourceLibrary 远程库丢 lease | 使用同一派生方法，预发送/响应后/合并前检查；fixture 在返回前撤销。待 CI |
| C17 | HTTP 限流、队列及响应期间不复查 | SourceHTTPClient 增加可选同步授权回调，入队、队列唤醒、限流后、发送前、响应头、每 4 KiB、返回前复查；收到响应时拒绝交付，不保证等待响应头期间立即取消或拦截已经发送的重定向。待 CI |
| C18 | 确认入口仍构造旧权限 | 新增 transport host authorize 方法，UI 尚未迁移。 |
| C19 | 登录与撤销未统一 | 尚未迁移登录 registry、WebView 和 Cookie 清理。 |

CI #97（9e67e13）已全绿。新回归：StageBTests.testDerivedAuthorizationAndRemoteLibraryRevocation、HTTPResponseTests.testAuthorizationCheckpointsRejectResponse。没有 Android 差分，不提升 parity-tested；不扩大 HTTP/跨域/内网授权，不发 IPA。旧 API（nil lease）仍为明确阻塞，不能宣称全入口强制授权。

## 第三十一批第二部分：交互入口与登录授权候选

- C18：ReaderApp 搜索与登录 registry 共用内存 store。用户确认的搜索、详情/封面、发现、检测和手动网页登录签发 30 分钟租约；后台刷新、正文、RSS、媒体、脚本登录与其它旧入口仍需迁移。重复签发会失效同源旧代际，可能干扰并行合法任务，待采用按操作租约与源级撤销代际分离。
- C19：LoginPolicy 保留 lease，认证传输在凭证注入前及 HTTP 检查点复查，Cookie 读取/保存及 WebView 初始化和导航检查；明确清除先撤销再清理 Cookie。直接 store.revoke 不会自动清除已有 jar；繁忙时清理可能失败，WebKit 子资源与脚本登录仍未闭环；不能标已完成。
- 新回归 LoginTests.testRevokedLoginLeaseRejectsCookiesAndRequests。候选未编译验收。维持旧 nil lease API，仍有旁路，必须在全迁移后移除。
- 设计复盘：局部合成用例和构建不能证明原版等效；需要固定原版执行向量、按书源导入→搜索→详情→目录→正文的端到端场景验收；安全限制与原版不兼容处独立标注，不能把有意限制当移植完成。逐步拆除旧授权入口后再集中推进 Jsoup、AnalyzeUrl、变量作用域；不发行 IPA。

## E1 收口：撤销代际与操作租约

- 原因：原 grant 每次替换 UUID，合法搜索、详情、登录彼此撤销；改为 UInt64 源级代际与独立 operationID、expiresAt、purpose、最小权限快照。同源同域签发不旋转代际，revoke 或有效域变更旋转；持久记录不能凭空签发操作。新测试覆盖并行、过期、撤销、域变更。
- C18/C19：纳入候选 4b1768a 的确认入口；脚本登录也接入租约，POST 在启动确认时固定；登录 Cookie/手动凭据在新代际首次使用前清除，拒绝非同一 store 签发的租约。直接 revoke 后旧租约立即不能读取/发请求，物理 Cookie 清理仍是下次使用或显式 clear 时进行，不是即时同步清除。
- **有意限制**：默认禁止 HTTP/跨域/IP 字面量和任意 Java 类加载；HTTPS 域校验并非 DNS/IP 防火墙。
- **未移植/未闭环**：旧 nil lease 入口、后台阅读/RSS/媒体等全入口接线、全局额度、即时 Cookie 清理、WebKit 子资源撤销、在途取消、持久授权迁移、Jsoup/AnalyzeUrl/DOM。尚未进行真实 Android/iOS E2E；此提交仅基础设施，无 E2E。

## E1 后续候选：正文与离线授权迁移

- C20：ChapterReaderView 旧 grantedNetwork 布尔值不具备到期/撤销语义，正文、自动翻章与预加载可走 nil lease。改为用户确认时签发 readerLease，在线计划必须检查，自动翻章/预加载沿用同一 lease，不自动续期。缓存计划仍允许离线读取，不签发授权。
- C21：OfflineDownloader 每批重新构造 SearchPermission，丢失原租约；现在由明确确认的任务入口签发并传入，批量、单章、脚本网络和持久保存前复查。新回归 OfflineTests.testOfflineOperationRevocationStopsCommitAndFurtherRequests。对已进入缓存层或提交临界区的并发撤销仍需更深检查，不能保证原子撤销。
- 手动批量目录更新、目录刷新、音频加载也接入 lease。后台书架刷新、视频 HLS 独立客户端、漫画 CDN、RSS、规则订阅/HTTP 朗读仍有未迁移路径；旧 optional lease 构造仍保留。没有完成全入口强制授权、即时 Cookie 清理、统一额度、WebKit 撤销，E1 仍未闭环。
- 仅基础设施，无 E2E；不改图标，不发行。候选需在 #99 完整通过后更新分支并集中 CI。

## E1 媒体授权候选（C22/C23）

- C22 HLSLoopback 原来直接使用独立 SourceHTTPClient，未继承 VideoPlan 租约。现为强制传入 lease，主/变体清单、每段 TS 请求、回调与本地代理交付前复查；撤销或到期时拒绝新连接/新段，停止正在处理的失效会话。已交付 AVPlayer 缓冲无法撤回，等待服务器头期间仍非即时取消。30 分钟操作期限可能中断长视频，需要明确续期策略而非静默续期。候选待编译/真机 HLS 测试。
- C23 漫画匿名 CDN 原先只检查域名字符串。操作租约新增独立 anonymousImage 能力，只允许明确指定的单个 HTTPS CDN、无头无体 GET；普通 page/script/login 不因此获得跨域能力。ComicLoader 在缓存读取、HTTP 检查点、图像处理和写入/返回前复查。旧 nil lease 构造仍保留为迁移缺口。新增 SourceAuthorizationTests.testExplicitImageCDNIsNotGeneralCrossOriginGrant 和 ComicTests.testCDNRequiresScopedLeaseAndRevocationDeniesImage。候选待 CI。
- E1 仍未闭环：RSS/后台刷新/规则订阅/朗读/外部下载、旧 nil 入口、Cookie 即时清理、全局配额、WKWebView 子资源和在途取消；详见 CCSSNE-UNFINISHED.md。仅基础设施，无 E2E，不改 UI/图标，不发行。

## E1 #99 模拟器构建回归

- CI #99（3ec3b9b）：契约、Swift 单元测试、工程生成通过；模拟器编译失败，ARM64 未执行。日志在 WebLoginView.swift:13 报 generic parameter 'R' could not be inferred。审查发现新登录按钮 catch 内的隐式 error 与 @State error 同名，且错误位于 SwiftUI result builder 内。修复为独立 openLogin 方法、显式 self.error，减少 builder 内复杂推断。该根因判断仍待下一次 Xcode 编译确认；不将其视为已经验收。
- 先单独修复基线，不合入阅读/离线/媒体候选；候选重新基于修复提交，保留原修改及测试，待基线全绿再合入。仅基础设施，无 E2E。

## E1 强制书源出口与共享额度候选（C24/C25）

- C24：AnonymousSearchTransport 的真实 fetchPage/audio/video 出口要求同 store、同 sourceKey 的非空有效 lease，离线 SearchPermission 解析仍可为空。书架导入一次确认发一组租约，前台自动刷新仅使用明确开启时签发的租约，到期停止，不能静默续期。未迁移的真实书源调用现在将拒绝，而不是回退为无授权网络。仍需全仓检查并修复合法调用方；RSS/外部下载和 legacy 登录/脚本仍有独立旧接口。
- C25：SourceQuotaLedger 按源与 generation 绑定，所有同源操作共享最多 5000 次实际传输尝试、4 个并发保留位（暂定上限，需真实源校验）。SourceHTTPClient.performAuthorized 为非可选租约网络 API，实际发送前 reserve，defer 幂等释放并发位；已开始的请求即使取消也计一次，避免反复取消绕配额。普通网络、授权脚本登录、HLS、匿名 CDN、认证 HTTP 均接入；脚本自身短时额度保留，不重复扣源级次数。并发超额立即拒绝，不自动重试；累计字节、重定向逐跳计费、WebKit 和未迁移出口未覆盖。
- 新测试：SourceAuthorizationTests.testSharedEpochQuotaAcrossOperationsAndIdempotentRelease、HTTPResponseTests.testAuthorizedHTTPClientsShareQuotaAndRejectRevokedLease、SearchTests.testRealTransportRejectsNilForeignExpiredAndRevokedLease（foreign clock 项仅验证 store 不匹配，真实到期见已有 FixtureClock 测试）。尚待 CI。
- 即时撤销广播/Cookie 持久代际/WebKit 停止仍未实现。本轮仅基础设施，无 E2E；#100 全绿前保持候选，不发行。

## C26 撤销事件与登录会话候选

- SourceAuthorizationStore 提高代际后（含持久写入失败时）在锁外广播一次性 AsyncStream 失效通知；订阅时原子检查代际，晚订阅也收到失效。不同源隔离，旧事件不能清除新代际会话。
- LoginRegistry 真实认证 HTTP 入口强制 lease，注册旧代际监听，撤销后移除内存/持久 Cookie 与手动凭据、废弃 HTTP client 并取消该 client 的任务；持久清理失败记录阻塞并在再次使用前重试。仍需带代际持久记录、防崩溃复活及对无租约本地管理 API 的进一步审计。ScriptLoginSession 监听源级撤销并关闭临时会话。
- WebLoginSession.start 强制 lease；订阅代际事件和到期定时任务，关闭时 stopLoading/空白页/删除独立非持久数据，保存成功状态复查授权。WebKit 子资源不是逐请求代理，已交付内容不能撤回，删除数据异步且真机未测。
- 新增 testGenerationInvalidationPublishedAndLateSubscriptionRejected，扩展 testRevokedLoginLeaseRejectsCookiesAndRequests 验证不发新请求也清除 vault；修正 testRealTransportRejectsNilForeignExpiredAndRevokedLease 使用同一 store 可推进时钟，真实过期与撤销、外部 store、错误源分别验证。候选未执行。CI #100 已全绿，#99 UI 编译修复得到确认；本轮仅基础设施，无 E2E。

候选验证策略：专用 legado-E-iOS-e1-validation 分支仅阶段 E，禁止 F 和发行；保持已验证 b6451c8 开发基线，先执行候选单测、模拟器及 ARM64 构建。验证分支新增的 CI 入口不降低正式发布门禁。

## C27–C29：候选 CI 修复及 RSS/用户操作迁移

- #101 328项测试，327通过，1失败：StageBTests.testAuthenticatedTransportRequiresRegistry 原来不带租约，因此先被新入口拒绝为 authorizationDenied，未到 registry 检查。修复用同一 transport 明确签发 login lease 后验证缺失 registry 的旧断言，不放宽生产门禁。
- C27 FeedPlan/OriginalFeedContentPlan 及 FeedReaderView 单源、批量、正文刷新传递确认租约，响应、解析、保存前复查。新增 FeedTests.testRevokedFeedResponseNeverReturnsArticlesOrNextPage。缓存解析仍允许 nil，真实 transport 拒绝 nil。
- C28 用户直接确认的朗读、网络导入、订阅读取、远程文件、书架 JSON 下载使用各自短时本地授权与 performAuthorized；这些非书源操作不共享书源代际，规则任务自动执行仍未迁移，禁止宣称全部出口无旁路。
- C29 来源管理页禁用/删除前撤销源级代际，详情新增撤销操作，RSS 禁用/删除同样撤销。现有持久 Cookie 的文字提示需要与清理语义继续核对；源编辑/导入覆盖的自动撤销与持久凭据代际未关闭。
- 候选待 CI #102（编号以实际运行结果为准）。E1 未关闭，E2 未开始，真实源 E2E 未执行。仅基础设施，无 E2E。

## E1 收尾候选：C30–C32

#102（3868349）全部通过并提升至开发分支。C30 授权 HTTP 使用结构化任务竞争，源代际事件主动取消等待响应头/正文，100ms 复查到期及额外确认状态，退出释放额度；仍需慢响应真实取消回归和重定向逐跳验证。C31 Keychain 持久源代际，Cookie/手动凭据写入 EpochCredential；旧无代际数据拒绝恢复，用户需重新登录；跨进程恢复测试不代表 Keychain 写入失败时的强原子性。C32 定时规则任务采用明确30日用户授权、独立授权ID、执行期120秒短租约、暂停/删除/换授权后复查；旧启用任务需重新确认。E1 真实设备与全出口审计仍未完成，不声明闭环。仅基础设施，无 E2E。

## E2 候选（C33–C35）：Jsoup 读取链与节点句柄

- C33：QuickJS 新增固定 org.jsoup.Jsoup.parse / Jsoup.parse 入口，不加载 JVM/Packages。ScriptDOMArena 按单次执行持有强引用的 Kanna 文档及原始 XMLElement，返回随机句柄；父子/兄弟关系、select/selectFirst、attr/absUrl、text/ownText/html 等沿原节点求值。只读、有限选择器、文档/输入/句柄/调用次数上限；过期句柄显式错误。Kanna 与 Jsoup 的 HTML5 修复、空白、序列化及高级伪类未等效。
- C34：显式简单 @CSS getElement(s) 返回可用节点对象；getString/getStringList 使用节点作为输入时不再先序列化。旧 legacy/JSON/XPath 选择器与主 SearchPlan/BookDetailPlan/ChapterContentPlan 跨阶段仍可能字符串化；不能标整个 DOM 引擎完成。
- C35：响应 headers 只读 Map 方法，数组 List get/size/isEmpty，Elements eachText/text/attr；未实现通用 Java 集合构造、变更、重载/字节数组完整语义。契约 JSON 增加固定方法清单（name-only，Android 未运行）。新增 3 项集成测试，待 CI；真实源 E2 差分未执行。E1 尚有平台/全出口审计阻塞，E2 仅隔离候选实现，不提前标阶段通过。

补充候选静态复查：修复 DOM JSONValue Bool 取值使用模式匹配；新增 HTTPResponseTests.testRevocationCancelsRequestWaitingForHeaders，模拟未返回响应头时 revoke，要求3秒内拒绝、底层 URLProtocol.stopLoading 被调用。尚未执行，不能标记通过。

## E2 跨规则候选 C36–C38

- C36 OnlineRuleSession 新增 JSONValue 规则值通道，响应级 ScriptDOMArena 共享强文档引用；SearchPlan.parseOnline、BookDetailPlan.parseInfoOnline/parseTOCOnline 保留 HTML CSS/XPath 列表节点到字段与 JS，JSON/普通字符串仍走旧路径。QuickJS 在显式 preserveDOM 范围内返回随机节点标记，下一字段重绑定对象；普通 SourceScriptSession 默认仍在单次调用结束失效。新增 DetailExploreTests.testOnlineSearchAndTOCRetainParentAndSiblingContext 和 testOnlineScriptListResultKeepsDOMForFieldRules。静态同步 parse、RSS、漫画等尚未迁移；不宣称全引擎无重解析。
- C37 受限 CSS 编译新增相邻/通用兄弟、first/last/only-child、正整数/odd/even nth-child、eq、单项 not、简单 has、有限 contains 和分组。全部编译为固定 XPath 语法；不开放任意 XPath 表达式。contains 仅 ASCII 大小写语义近似，复杂嵌套伪类、HTML5 和完整 Jsoup 差分仍缺。新增 ScriptIntegrationTests.testBoundedJsoupSiblingAndPseudoSelectors。
- C38 静态选择器也计入响应阶段预算（10000 次暂定，20 秒），保留节点上限、输入与输出限制。待 CI；仅基础设施，无真实 E2E。

C39 补充：同步搜索、详情、目录、RSS 自定义列表（含动态）、书评与回复列表使用同一 arena 的值接口；原生 XML/JSON 仍保留原有解析路径。静态 RuleEngine 高级 CSS 使用同一受限 XPath 编译。修正相邻兄弟条件；节点尺寸按真实片段校验而非 token 字节数；JSON.stringify 在用户 JS 内保持旧 HTML 表示，只在执行返回边界导出直接节点/数组句柄。新增 AdvancedRuleTests.testStaticBoundedSiblingAndPseudoFields。部分嵌套 JS 对象结果、完整 HTML5/CSS、所有规则阶段类型、通用集合和真实 Android 证据仍待完成；未执行 CI。E1 剩余旧网络接口审计和真机仍未关闭。

## E2 correction / E3 initial candidate C40

#106 339 tests, 338 passed: old testBoundedCSSAttributePredicates expected newly supported a:has(b) to be rejected. Replace with positive match and retain rejection of unsupported nested pseudo selectors and malformed attributes. InlineRequestExpression implements bounded pure JS expressions with balanced braces/quotes before page selection and strict request options. SearchPlan.prepare applies it to raw or whole-script-generated URL. Retains key/page context-aware encoding and existing validation. No additional network, persisted variables or remote library access in this expression path. Tests: testInlineAnalyzeUrlExpressionsBeforePageSelection and testInlineAnalyzeUrlPostOptions. Not yet run. E3 remaining: option.js, explicit mixed script segments, discovery category templates, charset/query encoding, retry/webView, detailed chapter URL options, Android differential. E2/E1 remaining audit and device evidence not closed.

## E3 C41–C43 候选

#107 全量测试及双架构编译通过。新增受限 URL 混合 <js> 与 @result、option.js 的纯脚本二次求值、授权发现分类的内嵌表达式；所有结果继续通过原书源权限验证，未增加网络出口。内嵌脚本可用本地 jsLib，不允许远程库或新增持久变量能力。GBK/GB2312/GB18030 的 key 百分号编码和 Java form key 编码接入，响应 charset 不再由请求 charset 覆盖。尚不等效：原版完整 queryEncoder、非 key 字面文本编码、escape、宽松 JSON、复杂 JS 分词、retry/WebView、详情及章节 URL options 的持久化语义；待 CI 与 Android 差分。仅基础设施，无 E2E。

C44 有限 GET retry：SourceRequest 携带 0...2 次额外重试；performAuthorized 每次独立调用原有授权检查、请求额度及限流，只对 502/503/504 和指定暂时性网络错误重试。非 GET、超额、撤销、取消不重试；旧 perform 不提供自动重试。option.js 保留 retry。测试 testAuthorizedRetryConsumesSharedQuotaAndOnlyRetriesTransientGET / testRetryCannotBypassQuota / testBoundedRetryOptions，待 CI。原版 retry 全方法、错误分类与 WebView 策略未等效。

## E1–E3 reference-guided candidate C45–C47

Reference only: Aminark/legado-ios main 47175e18a6ae1665452b72b73a4b63155b2cbda6 (GPL-3.0), LegadoURLBuilder.resolvedRuleURL, HTMLRuleEvaluator.compoundClassSelector and WebView lifecycle/test separation. CCSSNE aa8819f remains sole product/behavior baseline. No reference-app features, branding, proxy/DNS or security challenge automation imported. C45 OnlineRuleSession rechecks lease before/after selectors and JS and search response delivery (offline fixture nil still permitted; real HTTP requires lease). C46 legacy multi-class selector matches same element; upstream AnalyzeByJSoup.getElementsByClass confirmed. C47 RuleRequestAddress separates validated static request suffix from URL identity; search hit, detail/toc and chapter records retain optional reader*RequestRule, revalidate on replay; chapter cache identity already includes fields. POST requires explicit permission. No lease or Cookie persisted. New tests testOriginalCompoundClassMatchesSameElement, testStaticLinkOptionsSurviveSearchDetailTOCAndRoundTrip, testStoredChapterRequestRuleRevalidatesPostAndIdentity. Pending CI. Remaining: distinct same-URL search hits, imported raw option addresses, dynamic option replay, pagination options, all UI POST grant wiring, WebView runtime, true Android differential and remaining E1 exit audit. Only infrastructure, no E2E.

## C48–C51 reference-guided closeout candidate

#108 passed all unit and simulator/ARM64 builds. Reference Aminark/legado-ios 47175e1 LegadoURLBuilder options and legacy encoding, not product scope. C48 adds bounded data-only RequestOptions parser (single quotes, bare keys/values, comments, trailing object comma, =/=>, duplicate keys rejected); static and option.js paths use it, no evaluating JSON as script. C49 encodes literal non-ASCII legacy query and form characters while keeping existing escapes, separate request/response charset; not full Android escape/query semantics. C50 preserves static options on TOC/content pagination and uses full effective request fingerprint, with same-URL distinct POST bodies and canonical fragments; source authorization rechecked before result delivery. C51 uses registry authorizationStore by default for its transport and fixes static compound class dispatch, preserving prior lease checks. Tests added: testLenientRequestOptionsAndDuplicateRejection, testLegacyLiteralQueryAndBodyPreserveEscapes, testRequestFingerprintSeparatesSameURLPostPages; previous candidate tests retained. Remaining dynamic request replay, same-address books/Android exchange, complex lexer, @put/@get scoped transactions, full Jsoup, WebKit, redirect quota and real-source differential. Pending CI; no E2E or release.

## C52–C53：逐跳授权与 URL 表达式候选

- C52：每个真实 URLSession 请求使用独立 RedirectGuard，同源且无 URL 凭据、最多十跳；重定向发送前检查 lease、请求方法、能力和外部确认，沿用原 active slot 逐跳计入共享 request quota。拒绝后不向解析层交付 3xx 正文。新增纯 delegate/ledger 回归。尚未运行真实重定向网络夹具；逐跳限流、DNS/IP、WKWebView 子资源及旧出口仍待独立检查。
- C53：AnalyzeUrl 内联表达式支持操作数后的除法、块/行注释（注释内分隔符不结束表达式）；保持脚本授权及长度限制。新增搜索请求回归。正则字面量、模板字符串和完整词法仍不等效。
- 本次源码候选未执行 CI；不得将 E1/E2/E3 标记关闭，无真实双端 E2E，不发行。上一批 ec1ca96 的 #111 需独立检查。

- C54 E2: bounded CSS attribute prefix/suffix/substring operators (^=, $=, *=) compiled to literal XPath predicates with ASCII case folding; validator, static and live DOM paths share compiler; empty needles, regex operators and arbitrary expressions still refused. Added static/live DOM regression. Full Jsoup/HTML5 and real differential evidence remain pending.

## C55–C57 E1–E3 集中候选

- #113 (1f58b26) 全绿。C55：SearchPermission 派生脚本会话附授权检查，执行前及变量/缓存提交前拒绝失效授权；测试模拟提交时拒绝，验证数据库及内存未变。仍非撤销与 SQLite 提交原子事务，不能宣称消除全部竞态。
- C56：修复 live DOM ownText 多个直接文本节点连接语义及 java.getString 的 HTML4 单次反转义，布尔重载 false 禁止反转义；空规则保持旧返回契约。新增集成测试。
- C57：目录/正文分页统一使用实际下一页上下文及请求选项，保留原授权、循环检查和章节边界；目录字段与下一页规则共享同一响应 session，实际 page 传入。只对显式脚本规则输出允许二阶段动态表达式，不把普通远端数据当脚本；原有 POST 限制不变。新增分页上下文和授权测试。尚未实现动态书籍/章节记录完整持久重放、全量 Jsoup、WebKit 与 Android 真源差分；不标 E1–E3 完成，不发行。

## C58–C60 unified runtime hardening candidate

#115: 360/361 tests passed; live DOM raw overload fixture omitted preserveDOM. Corrected fixture. C58: non-optional AuthorizedRequestContext at production anonymous page/audio/video transport; source and issuer checks plus revalidation after dynamic headers. Other independent network exits not claimed migrated. C59: lease.withAuthorizedCommit serializes synchronous SQLite script-state commit with in-process revoke/grant under the authorization lock; no await or recursive store access. SQLite expected source/revision preserved; lock ordering authorization -> SQLite. Does not provide cross-process Keychain/SQLite atomicity, and expiry is checked at entry to commit. Added revoke-after-precheck regression. C60: remove second-stage evaluation of returned pagination strings, including from @js selectors; source-defined URL scripts still execute through existing prepare. Plain unresolved extracted book/TOC/chapter URLs rejected. Bind detail rules to book identity. Tests added. WebKit full dynamic execution, typed DOM backend, full variable transaction, identity migration, real Android/iOS differential remain open. No release.

## C61 concentrated network runtime candidate

Based on the 16-part external audit (baseline 228a41a), retain the prior C58–60 implementation. Add a typed SourceRequestExecutor for the primary page/audio/video and authenticated HTTP paths, check capability at the narrowed script transport, eliminate concrete SourceHTTPTransport's nil-lease fallback and make production ScriptLoginSession initializer require a lease. Fixture-only login initialization has an explicitly local test grant. Add shared application-observed response body byte budget (default 1 GiB per in-process source epoch), no refunds; reject on exhaustion, do not claim socket-byte, redirect-body or WebKit accounting. Preserve non-following get/head/post script semantics; original request method/body/header retained in final response authorization check. HLS segment limit uses remaining local cap. New regression fixtures; pending CI. Independent non-source download APIs, WebKit, full per-source rate registry, true URLSession redirect server fixture and real device E2E remain open. No E4 or release.
