# C69 阅读链路集中实现（仅基础设施，无真实 E2E）

基线 C68 5aba80a；C67 4d79ae6 全 CI 成功，C68 Swift 全量测试与 XcodeGen 成功（设备构建查询时进行中）。用户要求减少 CI/Build/Release，仅大版本触发。本次不改 .github/ios-ci-request，不触发完整 iOS CI，不发布。

## 原版语义与实现
- 镜像 Android BookChapterList.kt：无链接卷标题采用 title+index；WebBook.kt：一级目录正文不解析规则、返回 tag。iOS 此前直接丢弃无链接项。共享 chapterFields 保留原始卷占位、明确 readerVolumeHeading 标记、离线展示 tag、恢复阅读位置及自动阅读通过该页。空 tag 用卷标题构造非空显示页（iOS 分页适配）；不为卷标题签发网络授权。带链接的二级目录、普通空链接 fallback、完整原版字数提取与 formatJs/preUpdateJs 仍待。
- 正文分页：旧 URL 集合无法区分当前 URL 下的不同 POST 章节。使用已有 RuleRequestAddress.fingerprint 识别同地址的其他请求，保留其他 URL 的保守边界；不扩大授权。仅覆盖可静态重放且现有 permission 可验证的请求，不是完整动态 descriptor。原版 Android 对 URL options 的语义需双端确认。
- 正文缓存：真实授权联网结果在 ChapterCache actor 内、同一授权 commit lock 下写入，返回前再次校验；登录/脚本联网/变量存储仍不使用匿名缓存。离线缓存本身不需要新授权；撤销前合法提交的数据不追溯删除。缓存文件 I/O/剪裁持锁时间需关注，未实测设备性能。
- 新增 linkless volume、同地址 POST 分页边界、撤销缓存提交三项回归；本轮未运行 Swift 全量测试。平台真机、E4 真实 0/5、E5 真实 0/464，E1–E6 不标关闭。

后续大阶段：动态 request descriptor / 书籍身份迁移，原版 Web 读写与授权、RSS 完整独立收藏字段、主题/备份互通、真机和差分。集中完成后再明确触发完整 CI、Builder；发行门禁不变。

## POST 交互到执行链
现有搜索/发现 UI 已支持明确 POST 授权，详情、手动目录更新、批量更新、正文读取却未传入 allowPOST，导致实际 POST 书源无法完整阅读。新增与现有确认流程一致的显式选项；租约与 SearchPermission 同时传递。默认保持 GET，正文新授权前/失败/关闭时清除本次 POST 状态；离线只读缓存计划允许重建 POST identity，但不联网、不签发租约。封面、自动目录更新、预加载、离线下载不自动扩大 POST 权限；需要独立后台授权设计。新增确认选项是安全平台适配，不是 Android 原版默认自动授权的精确 UI 复刻。既有 POST 请求规则及拒绝回归覆盖核心，实际 UI 尚待大版本验收。未改 CI marker。
