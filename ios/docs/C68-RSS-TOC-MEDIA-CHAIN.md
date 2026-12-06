# C68 真实使用链路集中修复（仅基础设施，无真实 E2E）
基线 C67 4d79ae6；前一 C67 0021add 全量 CI 成功。固定原版目标 CCSSNE aa8819f；镜像内 Android RssStar.kt 为独立 rssStars 表，无来源外键；BookChapterList.kt 读取 updateTime 到 tag 并保存 baseUrl。
- RSS：保留现有列表顺序与缓存；增加无来源外键的 rss_saved_favorites 脱离来源归档表。删除来源/旧 JSON 替换前同事务保存收藏、清掉普通缓存；已删除源收藏可读、移动组、取消；重新添加同源后刷新合并并去重。不是完整 RssStar 字段/身份迁移。备份逻辑加入新表、大小与互斥校验、事务恢复、空间统计；旧备份可读，含新表备份不保证旧版读取。既有已经丢失的收藏无法恢复。测试覆盖删除、备份、恢复、重新导入、取消收藏。
- HLS：授权丢失回调存于会话，同一停止路径至多一次通知，正常关闭不通知；连接、响应、分片及 watcher 共同调用。未真机验证 AVPlayer 缓存分片。
- TOC：updateTime 原样映射 tag、保存解析页 baseUrl，重复分页不因 baseUrl 差异重复；正文读取使用原已解析请求，不扩大网络权限。Android 可选字数提取、空链接分卷、formatJs/preUpdateJs 尚待。全链路 fixture 验证字段保留。
- C67 真正 5/464 样本和 Android 对照尚不可用，E1–E5 不标关闭。本轮只发 Stage E Builder，不发 F/Release。回归待同提交 CI。

补充：按镜像内 item_chapter_list.xml / ChapterListAdapter.kt 增加共享 OriginalTOCLabel，连接详情目录、书架文本目录和阅读器目录的 tag/锁定图标及既有选中标识；不改变原有导航、授权判断。尚未映射 tocCountWords 开关、完整行布局/缓存标记及分卷读取，待真机对照。新增 baseUrl/tag 可能使旧正文缓存键及章节快照不再匹配（保守失效，未删除用户原始书架）；同一版本刷新仍按现有规则。RSS 新归档表不会恢复此前已级联删除的收藏，备份兼容限制见上。
