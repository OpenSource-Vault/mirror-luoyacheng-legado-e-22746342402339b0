# 0.4 兼容性及安全验收清单

以 Android main @ 8b87c5a 为基准。此清单明确区分编写、CI 与真机实际验收。

| 能力 | iOS 实现 | 仍缺 |
|---|---|---|
| JS 基础 | QuickJS 独立上下文、周期中断、内存软上限 | 非进程级沙盒；完整 Rhino 语义 |
| jsLib / 变量 | 同次 eval、源/书籍/章节分层、SQLite CAS | 原版共享作用域、复杂混合规则 |
| Java 工具 | 基础编码、字节、时间、简繁、UUID | 全部重载及原版差分 |
| HTTP | 宿主授权 HTTPS origin、POST 独立授权、配额、限流、取消 | 原版全部响应/超时重载、DNS/IP 防护 |
| WebView | 用户手动登录、固定 HTML snapshot | java.webView / webJs 自动调用、动态资源捕获 |
| Cookie | 同源安全 Cookie、独立 client、可选 Keychain | getCookie 原版接口、自动会话刷新、真实网站及真机 |
| 登录 | 同源明确确认、用户手动操作、清除本地状态 | SSO/OAuth 跨源、loginUi、loginCheckJs、服务端注销 |

测试：模拟输入、虚拟 Cookie vault、WebKit 内容规则编译，不能代替实际 Android 运行差分。禁止把样例用例描述成真实站点验收。未完成：iOS 真机 Keychain、网络实际 cookie 往返、浏览器资源与导航拦截实测、Apple WebKit 内容进程异常恢复、授权注册器整合、自动脚本执行前安全审查。0.5 仅可先推进显式授权的非脚本功能；不得宣称 0.4 全量原版兼容。

安全决策：保留 TLS 正常校验，不模仿原版 unsafeSSL；拒绝跨域及非 HTTPS 登录、宽泛域 Cookie、脚本读取登录 Cookie、任意文件/进程访问。网络域名授权不防 DNS rebinding，真实不可信书源默认关闭。网页本身的 JS 与内容规则不是系统级隔离；不允许来源自动打开登录页。

参考：Android AnalyzeRule.kt、AnalyzeUrl.kt、JsExtensions.kt、BaseSource.kt；Apple WKWebView、WKHTTPCookieStore、WKWebsiteDataStore、WKContentWorld；WebKit Content Blockers。

收尾加固：统一 HTTPSOrigin、拒绝非默认 HTTPS 端口（保守兼容选择）、默认登录限流、关闭时保留 WebKit 拦截、提取器独立并添加本地动态 DOM 测试。网页内容规则并非进程级安全边界，且不保证所有网络路径被覆盖。仍需可信源授权与真实设备实测。
