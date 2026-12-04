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
