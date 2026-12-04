# 0.4.1 + 0.4.2 验收

基准 066c3d0：33 项测试通过，模拟器编译成功。新代码：JavaScriptRuntime、JavaCompat、JavaScriptBridge、离线脚本调试页，12 项新增测试，待最新 CI。QuickJS-Swift 固定修订（见 Package.swift），两份 MIT 许可见 licenses。保留上一阶段差分缺口。

- [ ] 全量 45 项测试、iOS 模拟器编译
- [ ] 无限循环中断、取消、内存耗尽、错误恢复、无跨任务状态及特权全局（部分有专项用例）
- [ ] 真机运行及依赖安全评估；不宣称引擎内中断等同进程级硬超时
- [ ] 原版工具重载、编码、时间、简繁、错误值差分
- [ ] 0.4.3 书源变量与作用域、0.4.4 网络、0.4.5 WKWebView 登录、0.4.6 完整验收尚未开始

后续复核 AppConst.kt 的 dateFormat 实为 yyyy/MM/dd HH:mm、设备时区，已修正 timeFormat；补 randomUUID、取消、内存耗尽及输出体积专项测试。MD5/SHA256 为纯工具扩展，未证明与 JsExtensions 原版同名。不得宣称所有重载等价。

## 0.4.2 验收
544425f [CI 47317290942](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/47317290942)：45/45 测试，0 failures，完整模拟器构建成功。真机及原版差分保留。

## 0.4.3/0.4.4
新增 ScriptContextCore 和 ScriptNetworkCore，7 项集成测试，累计 52 项待 CI。变量按源实例隔离，书籍/章节分层，成功提交/失败回滚；持久化快照由宿主控制，未接数据库。jsLib 同次 eval，完整 Rhino 共享作用域及混合规则待补。网络默认关闭，宿主需显式批准 HTTPS origin，POST 单独授权；禁止任意敏感请求头、跨源重定向、跳过限流，单次预算和响应限制。ajaxAll 顺序执行，connect/get/head/post 返回简化响应对象；cookie 仅可由宿主启用独立会话自动携带，getCookie 与登录待 0.4.5。未接自动书源执行、真实网站、完整 DNS/IP 防护或全局限流注册器。模拟网络测试不代表真实网络验收。

第一轮 CI [47318151787](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/47318151787)：52 项，5 个断言/异常失败，集中在 java.get 同名重载。已按原版签名区分单参数变量读取与双参数 HTTP GET，响应包装同步调整；新增重载集成用例。53 项待新 CI。

补充可选 SQLite 脚本状态保存（源 ID 隔离、512 KiB 配额、revision CAS 防覆盖、失败不提交），默认调试仍使用内存变量，不自动持久化第三方脚本。变量可能含书源自定义数据，宿主必须决定是否保存；不作为凭据保险库。新增重开/隔离、版本冲突、NetworkCore HTTP 错误响应兼容三项测试，累计 56 项待 CI。

## 0.4.4 最终验收
255d2c5 [CI 47318593571](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/47318593571)：56/56，0 failures，iOS Simulator 完整编译成功。

## 0.4.5/0.4.6 初始实现
WebLoginCore：严格同源 HTTPS 手动登录、独立 nonPersistent WKWebView、导航/下载/弹窗限制、内容规则、固定隔离世界 HTML 提取、Cookie 显式同步至源绑定 HTTP 客户端及可选 Keychain。新增 7 项测试，累计 63 项待 CI。Keychain 真机、真实网站、实际内容拦截和网页运行尚未验收；不声称 WebKit 是网络防火墙。默认不执行来源脚本，java.webView/getCookie、跨域登录、JS 共享作用域、完整 Android 差分尚未完成。来源必须由用户确认可信；无 DNS/IP 防火墙，不支持不可信网站。Cookie 仅允许 exact host/secure，持久化只保存未过期非会话 Cookie；本地清除不代表服务端注销。脚本变量与网络客户端还未接自动书源流程。

补充安全收尾：脚本网络及登录统一 HTTPSOrigin（默认 443、精确 DNS 主机，不支持非默认端口），登录客户端按源 concurrentRate 或默认 2/1000；关闭 WebView 保留拦截规则并尝试载入空白页，不声称立即终止 WebKit 进程。渲染 HTML 提取独立模块及实际离线 WebKit DOM 动态内容测试、限流来源解析、统一来源策略三项新增用例，累计 66 项。首轮 63 项 Swift 测试步骤已通过，模拟器编译需实际完整 CI 验证。

0.4.6 最新 CI 47321970590 在进入 0.5.1 时已通过 Swift 测试及 XcodeGen 步骤；模拟器完整构建结果仍须以实际日志为准。
