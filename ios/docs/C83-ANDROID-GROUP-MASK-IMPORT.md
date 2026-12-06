# C83 — Android 分组位掩码导入候选
基线 C82 `98642b50f18c388f634f69df58b5dad561b562f1`。
- 对照原版 Backup.kt、BookGroup.kt、BookGroupDao.kt：书架菜单新增“导入原版分组”，本地选择解压后的 bookGroup.json 和 bookshelf.json。解码签名 64 位单比特 ID 与多分组 mask，忽略内置过滤组，明确报告未识别位；拒绝重复 ID、重复名称、组合 ID 或重复书籍 URL。
- 预览后仅以完全相同的 bookUrl 匹配已在 iOS 书架的书，单 SQLite 事务追加分组，保留阅读进度、已有分组、来源、正文；旧归属冲突回滚。新分组按原版 order 添加，继承排序/刷新/显示/只更新已读配置，既有同名分组不覆盖。原版 cover 路径不读不下载。
- 新增高位 mask、多分组、未知位、精确匹配及事务冲突回归候选。未执行。
- 此为单向本地分组桥，不是完整 Android ZIP 恢复或双向位掩码同步；不自动新增未匹配书籍，不保留未知位为 iOS 归属，也不迁移外部封面路径。AppStorage 显示设置与 SQLite 归属是分离存储，配置超限时明确提示。
- 尚需 C77–C83 统一 CI、Build、真机 464 源和完整 UI 对照；未触发 CI 请求标记、Build、Release。
