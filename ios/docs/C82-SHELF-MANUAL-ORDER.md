# C82 — 手动书架顺序与只更新已读
基线 C81 `04ebf5bcd31965d0fdb5a271d6518b3c9c4a2f89`。
- 新增书架菜单“手动调整书籍顺序”，全书架拖动列表，取消不写入；保存使用单一 SQLite 事务核对完整 ID 集合和旧 order 值，仅覆盖当前记录 order 字段，保留并发阅读进度和未知字段。手动顺序为全局，分组使用相同字段。不切换用户选择的排序。
- 对照 Android MainViewModel.addToWaitUp 和 Book.getUnreadChapterNum：只更新已读应排除仍有未读章节的书，而非判断是否曾打开过。使用 iOS 存储的实际章节数，修复批量刷新筛选与封面角标；尚未移植 Android 模拟章节数算法。
- 新增 SQLite 手动排序、旧快照冲突、重复 ID、并发进度保留及未读数回归。未运行测试、Build 或 Release。
- 剩余：Android 分组位掩码导入/恢复映射、完整原版备份及 UI 截图、464 条真实源、复杂规则真机验收。不能称全量 parity 已完成。
