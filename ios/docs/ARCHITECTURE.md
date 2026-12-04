# 架构与开发约束

基准：main @ 8b87c5aba4df91c39a3a0939a68a1180b9f2ee1c。开发分支固定 legado-E-iOS。名称阅读，图标沿用原版（只做 iOS 格式适配），iOS 17+。

现有模块：SigmaCore（JSON 值模型）、SourceCore（书源/订阅源导入、去重、临时文件存储）、App（SwiftUI 入口）。后续模块按需建立：StorageCore（SQLite/GRDB）、NetworkCore（URLSession/Cookie/编码）、RuleEngine（CSS/XPath/JSONPath/Regex 与组合规则）、JavaScriptBridge（JavaScriptCore/JsExtensions 与 WKWebView）、ReaderCore（Core Text/UIKit）、MediaCore、SyncCore。模块通过协议注入依赖，脚本默认不执行，不开放任意原生接口。

参考顺序：Legado-E 基准源码为行为准绳。Aminark/legado-ios、FactorCitrus/Juyue 参考书源、订阅、脚本桥接；CHANG-JUI-LIN/Yuedu-reader 参考阅读排版。逐项核查许可证与测试后才复用代码，记录来源与修改；不提前引入新功能。MD3、LegadoTeam、Archive、R 后续增强另行规划。不得将导入成功等同于兼容成功。

iOS 受沙盒、后台调度、App Store 动态脚本政策限制；用等价能力替代并记录差异。不预置书源，不绕过访问控制。后台下载需验证系统允许的任务与断点恢复。
