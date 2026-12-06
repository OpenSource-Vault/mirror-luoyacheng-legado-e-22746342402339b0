# C71 E4/E5 集中证据链（仅基础设施，无真实 E2E）
基线 C70 aa3b466；C68 最后完整 CI 成功。用户优先 E4/E5、E1–E3 少量阻断修复、E6 小范围。原始 464 书源文件仍不可见；不替换为其他网络合集。
## E4/E5 私有 v2 manifest
schemaVersion: 2, androidCommit: aa8819f383933923c4355801420e531aa80482f5, corpusSHA256: 原始文件字节 SHA256（小写64 hex）, cases 数组。每项 ordinal（1-based 原始顺序）、keyword、searchTitle、searchAuthor、detailTitle、detailAuthor、chapterIndex（0-based）、chapterCount、chapterTitle、tocSHA256、contentTitle、contentSHA256、allowPOST、allowScript、可选 allowScriptNetwork（默认 false）。E4 恰好5条；E5 每批1–20条且原始合集恰好464条唯一 book ID。旧 v1 manifest 需要独立采集新增参考字段，不自动升级或伪造摘要。
TOC SHA256：按 Android 显示顺序逐行拼接 index（十进制）、title、tag（空缺为空字符串）、isVolume、isVip、isPay（1 或 0），每个字段 UTF-8 字节数的十进制 ASCII + ":" + 原始 UTF-8 字节；全体拼接后 SHA256。正文哈希使用最终正文原始 UTF-8（相同换行规则），另比对正文标题。
iOS 运行前在 ios 目录设置 LEGADO_IOS_REVISION 为实际 checkout 完整 SHA；测试只校验格式，操作者负责真实性。LEGADO_E5_SOURCE_FILE 指向私有合集。
- E4：LEGADO_E4_REAL=1 LEGADO_E4_MANIFEST=/private/e4.json LEGADO_E4_REPORT=/private/e4-result.json swift test --filter RealSourceChainTests/testExplicitFiveRealSources
- E5：LEGADO_E5_REAL=1 LEGADO_E5_MANIFEST=/private/batch.json LEGADO_E5_REPORT=/private/batch-result.json swift test --filter RealSourceChainTests/testExplicitCorpusBatch
- E5 静态：另行设置 LEGADO_E5_REPORT，swift test --filter SourceCompatibilityAuditTests/testExternalCorpusOfflineAudit
先验证输入摘要、唯一序号、范围，再按显式选择的样本逐条独立预算和租约执行；包括生产导入、SQLite 重开、搜索（含 mainJs）、详情、完整目录标题/序号/标记、书籍目录重开、正文、匿名缓存。仅限合法有权访问的匿名 HTTPS 文本源；可显式授权同源脚本网络，不支持登录/付费或跨域绕过。报告含阶段和固定分类，不含 URL/名称/关键词/正文。Android 参考由操作者独立采集，本工具不运行 Android；iOS 版本亦为操作者声明；完整请求字节、UI、真实设备与所有章节正文差分尚未覆盖。真实 E4 0/5、E5 0/464。离线报告增加缺口频次、输入摘要、停用源静态预检及原版尚未支持字段分类，不等于联网成功。新增 Swift 测试尚未执行，未触发 CI。

## 跨批汇总
在 ios 目录运行 python3 scripts/evidence-summary.py /private/static.json /private/batch1.json /private/batch2.json > /private/summary.json（输出路径必须是独立文件）。严格校验 464 行、同一 corpus SHA、同一 iOS revision、Android 基线、阶段前缀与成功条件；重复序号或版本不一致拒绝合并，重试时操作者只保留该 ordinal 最新且同版本的唯一批次（必要时重新划分批次）。报告区分已尝试、匹配、失败、未运行，按阶段及固定分类统计。即使464行全部匹配也不自动认证独立双端或真机等效。该 Python 脚本在本地用合成报告完成10项检查（空、部分、全覆盖、7类拒绝），未执行真实书源。UI 静态检查明确显示未联网和无已知静态差异的数量，未新增产品功能。
