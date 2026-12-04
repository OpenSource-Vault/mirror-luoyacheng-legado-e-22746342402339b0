# 0.4.1 + 0.4.2 验收

基准 066c3d0：33 项测试通过，模拟器编译成功。新代码：JavaScriptRuntime、JavaCompat、JavaScriptBridge、离线脚本调试页，12 项新增测试，待最新 CI。QuickJS-Swift 固定修订（见 Package.swift），两份 MIT 许可见 licenses。保留上一阶段差分缺口。

- [ ] 全量 45 项测试、iOS 模拟器编译
- [ ] 无限循环中断、取消、内存耗尽、错误恢复、无跨任务状态及特权全局（部分有专项用例）
- [ ] 真机运行及依赖安全评估；不宣称引擎内中断等同进程级硬超时
- [ ] 原版工具重载、编码、时间、简繁、错误值差分
- [ ] 0.4.3 书源变量与作用域、0.4.4 网络、0.4.5 WKWebView 登录、0.4.6 完整验收尚未开始

后续复核 AppConst.kt 的 dateFormat 实为 yyyy/MM/dd HH:mm、设备时区，已修正 timeFormat；补 randomUUID、取消、内存耗尽及输出体积专项测试。MD5/SHA256 为纯工具扩展，未证明与 JsExtensions 原版同名。不得宣称所有重载等价。
