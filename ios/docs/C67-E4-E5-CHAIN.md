# C67 模块化全链验收（仅基础设施，无真实 E2E）

用户要求一比一移植功能、交互和原版行为；代码结构允许 iOS 平台实现差异。先 E4/E5，再 E6。开发规范已更新，原 Android 基线 aa8819f 不改。

## E4
五个合成 fixture 覆盖导入→真实生产请求 plan→搜索→详情→目录→SQLite 重开→正文→缓存→撤销后的联网拒绝。包含 JSON GET、POST、动态模板、HTML DOM、双重分页。测试使用注入式 replay transport，不连接任何真实站点。测试待 CI；不把 5 个 fixture 冒充 5 条真实源或 Android 运行。真实源 E4 0/5 已验证。

## E5
SourceCompatibilityAudit 静态检查新增搜索 URL、POST/动态入口、必要规则组缺失；不执行 JS、不授权、不发送请求。合成 464 条报告逐行测试，并提供可选私有合集输入：
在 ios 目录执行：
LEGADO_E5_SOURCE_FILE=/private/path/sources.json LEGADO_E5_REPORT=/private/path/report.json swift test --filter SourceCompatibilityAuditTests/testExternalCorpusOfflineAudit
未提供变量时测试跳过；不上传原文件，输出仅脱敏序号/分类/字段。历史 464 条聚合统计不代表逐源实测。原始合集当前不可见，真实 E5 0/464 逐源双端验证；离线报告也不等于在线成功。

## 后续链条
固定原版与 iOS 同样本同关键词，逐阶段记录 Android 与 iOS 版本/运行环境、脱敏 ID、规则输入版本、请求及结果摘要/哈希和失败点。先真实 5 条，再按缺口归类扩展 464；E6 依次书架/阅读器、发现/书源管理、媒体/RSS、Web/备份/设置，最后真机、签名和发行。E1–E3 尚未完成真实差分；不得关闭 E4/E5 或触发 F。Stage E Builder 为未签名 .app，不是 Release。

## 真实 E4 可选对照入口

新增 RealSourceChainTests/testExplicitFiveRealSources，仅人工显式开启；按原始合集的 1-based ordinal 选择 5 个不同来源，不批量联网，逐个独立租约及预算。匿名 HTTPS 文本、可显式允许 POST/离线脚本，不启用登录、脚本网络、付费正文或跨域绕过。读取用户在固定 Android 版本独立捕获的参考 manifest；参考来源由操作者证明，测试本身不启动 Android，不代表独立双端证据。仅匹配唯一搜索标题、详情标题、目录数量、选定章节序号/标题和 iOS 最终正文 UTF-8 SHA-256。Android 参考正文需采用同样的最终文本及换行约定；其他请求字节、完整目录与变量差分仍须补齐。报告仅输出序号、失败阶段、匹配与基线，不保存原文或网址。
本地执行（环境变量路径由操作者指定）：
```sh
LEGADO_E4_REAL=1 LEGADO_E5_SOURCE_FILE=/private/sources.json LEGADO_E4_MANIFEST=/private/android-reference.json LEGADO_E4_REPORT=/private/e4-report.json swift test --filter RealSourceChainTests/testExplicitFiveRealSources
```
manifest 格式：androidCommit（固定完整 SHA）、cases（恰好五条），每项 ordinal、keyword、searchTitle、detailTitle、chapterIndex（0-based）、chapterCount、chapterTitle、contentSHA256（小写64 hex）、allowPOST、allowScript。请勿提交私有 manifest 或原始书源。缺少输入时跳过，不算通过。
