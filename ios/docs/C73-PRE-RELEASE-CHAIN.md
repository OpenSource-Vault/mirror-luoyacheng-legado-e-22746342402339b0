# C73 发布前阅读链路集中修复（仅基础设施，无真实 E2E）
用户要求完整 E4/E5/E6 后再由用户显式指令发布。当前不触发 F、不创建 tag/Release、不上传发行包。Android 主线不改。
- E6 三类媒体：AudioPlan/VideoPlan/ComicPlan 之前使用 SourceRequest(url:) 忽略 TOC 已保存的 readerChapterRequestRule。统一使用 RuleRequestAddress.request，重新检查请求身份与授权。三个播放器确认流程增加显式 POST 选项；视频 HLS 同样传递授权。只支持经过既有静态规则验证的 POST 清单请求；最终音视频文件、HLS 分片和图片的原有 GET/同源/独立匿名 CDN 限制保持不变。无清单规则的直连音视频 POST 明确拒绝，避免错误重放。AudioLoader/VideoLoader 在可选歌词/字幕请求之后再检查授权，不交付已撤销结果。三类计划各新增 POST 允许/拒绝回归。
- 真实 E4 0/5、E5 0/464：原始合集与 Android 参考结果仍缺；未宣称原版等效。E6 仍须完整 UI、Web 写入与同步、媒体协议、设备验证；新增代码未运行 Swift 测试。

- E4/E5：按原版 BookChapterList.kt 在最终多页合并、去重、排序、index 更新后执行 formatJs；显式脚本授权、局部共享运行时（1-based index、title、gInt 初值 0、只读过滤 metadata），每行100ms/全体20秒预算，出错保留原始标题，撤销/取消不交付。保持章节请求身份与已有 key；不允许格式化脚本额外网络或持久变量写入。同步单页接口拒绝有 formatJs 的源，避免静默返回未格式化标题。当前仅支持受限 JavaScript 及现有桥接，错误后共享作用域、Rhino 任意对象、preUpdateJs、完整原版变量与差分仍待验证。新增多页重叠、序号、gInt、拒绝授权回归，未执行 Swift 测试。
