# C62 恢复开发候选（仅基础设施，无 E2E）

基线：8fe9c4039a75254ae78c92043c5879d19eda832c；最近绿色 CI #117 对应 59914e35。恢复顺序遵循 README 的 E1–E5 门禁。

## 本批已核实的调用点

| 入口 | C61 实际调用 | C62 候选 |
| --- | --- | --- |
| App/NetworkSourceImportView.swift | 用户确认后独立短租约，直接 performAuthorized | 类型化 context + SourceRequestExecutor，保留逐地址授权与集合确认 |
| App/RuleSubscriptionView.swift | 手动获取，独立短租约 | 类型化执行，保留预览后确认写入 |
| App/HTTPSpeechView.swift | 用户确认后同源批次租约 | 批次共享同一 context，保留 POST 显式许可、次数及音频上限 |
| App/RuleTaskRunner.swift | 定时任务已持久授权并检查任务状态 | 类型化执行，保留 additionalCheck 及到期条件 |

上述旧调用已使用租约，并非已证明存在未授权请求。本批只统一执行边界，不增加权限、不改变默认授权、不实现新的自动续权。NetworkCore/HTTPResponseTests 新增禁止外部确认、跨域及撤销后不进入 URLProtocol 的回归；仅编写，尚未运行。

## 未关闭与下一步

- E1：生产目录的全部网络出口尚未穷尽；旧 perform API、RSS、外部文件、HLS、WebDAV、WebKit 子资源、Cookie 持久代际、在途撤销与存储提交边界仍须逐个核验。对各入口记录实际授权来源、租约/额度、撤销行为、测试和安全限制。不能以本批四入口迁移证明无旁路。
- E2/E3：Java/Rhino/Jsoup 与 AnalyzeUrl 兼容性未验收；继续按 CCSSNE-UNFINISHED.md 和 CCSSNE-BRIDGE-CONTRACTS.md 对照原版。
- E4/E5：无真实双端书源 E2E；仍需 Android 基准环境、至少五条合法可访问书源、后续 464 条离线样本的逐条验证。
- P0 UI 及 P1 Web、RSS、主题、媒体、备份：仍按 README 暂停快照逐项验收，不标完成。
- 验证：替换前已核对固定提交的实际源码和匹配唯一性；尚无本批 Swift/macOS/Xcode/真机测试结果。不触发发行、不降低 Stage F 门禁。
