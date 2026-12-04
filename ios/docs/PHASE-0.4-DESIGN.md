# 0.4 JavaScript 兼容层 — 预研，不代表实现

原版基准：main @ 8b87c5a。已查阅 app/src/main/java/io/legado/app/help/JsExtensions.kt（1200 行）、model/SharedJsScope.kt、model/analyzeRule/AnalyzeRule.kt、AnalyzeUrl.kt。

| 组 | 原版接口示例 | iOS 计划 |
|---|---|---|
| 执行及上下文 | @js、<js>、{{}}、result、key、page、book、chapter、source、jsLib | 隔离运行时，按源作用域及显式上下文 |
| 数据及工具 | strToBytes、bytesToStr、base64、hex、encodeURI、timeFormat、t2s/s2t | 纯函数、参数限制、固定测试 |
| 网络 | ajax、ajaxAll、connect、get、head、post | 通过 NetworkCore，按源限流/权限，拒绝跳过限制 |
| 网页 | webView、webViewGetSource、webViewGetOverrideUrl | WKWebView 隔离、显式用户授权 |
| Cookie | getCookie | 源隔离、Keychain；不跨源导出 |
| 文件 | cacheFile、readFile、downloadFile、解压 | 受限沙盒路径；拒绝任意路径或无限制解压 |
| 原生 Java | java 类、对象、反射等 | 不暴露任意原生对象，逐项兼容或明确不支持 |

门禁：0.3 新增回归与 iOS 构建通过后开始运行时实现。不得以 JavaScriptCore 普通 JSContext + Task 取消宣称硬超时（同步无限循环无法靠 Task 取消）。先评估 WebKit 内容进程隔离和执行预算；没有安全执行边界前不自动执行导入书源脚本。先纯工具，再变量和规则上下文，再网络，最后 WebView/登录。真实 Android 差分、Keychain 真机验证仍列为未验收。

## 0.4.1/0.4.2 初始实现
决定采用 QuickJS-Swift 固定修订 50eb132d6bc89736f478cf8336948fb62133a264，MIT。理由：可设内存上限和中断回调，且不启用 std/os。每次全新上下文，单实例单任务，64 KiB 脚本、512 KiB JSON 输入输出，默认 1 秒、16 MiB 引擎预算。并非进程级安全沙盒；中断依赖引擎检查点及原生工具返回；仅手动离线调试。工具范围：Base64、Hex、有符号字节数组、字符编码、Java URLEncoder 形式、时间格式、ICU 简繁、MD5/SHA256。ICU/Java 日期格式与原版细节需差分；复杂重载及其他工具、作用域、网络、登录待后续。

0.4.2 复核：AppConst.kt dateFormat 按 yyyy/MM/dd HH:mm 和本地时区实现，randomUUID 返回小写 UUID。MD5/SHA256 属纯工具扩展；完整原版接口名与重载继续差分。新增取消、内存限制恢复、UUID、结果大小测试。

0.4.3/0.4.4 初版：源会话独立；result/key/page/book/chapter/source/baseUrl/title/src/nextChapterUrl/rssArticle/fromBookInfo 纯 JSON 绑定；java.get/put、source.get/put 和 jsLib 初版；ajax/ajaxAll/connect/get/head/post 通过独立 transport。响应方法子集，网络默认禁止，显式 HTTPS origin、POST 选择授权、限流、配额和取消。Cookie 直接访问、登录、原版共享作用域及真实差分仍待补。

后续完善：区分 java.get(key) 与 java.get(url,headers)，变量持久化可选 SQLite 及 revision CAS。真实站点和 Cookie 登录兼容仍在 0.4.5/0.4.6。

0.4.5/0.4.6：新增手动同源 WKWebView 登录和 HTML 提取，CookieRegistry 在宿主层桥接，提供受限 SourceHTTPTransport(client:)；原版自动 java.webView、webJs、getCookie、登录检查与跨站身份认证仍未实现，需在信任和权限设计后继续。完整差分及真机门禁保留。
