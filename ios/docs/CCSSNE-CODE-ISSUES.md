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
