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
