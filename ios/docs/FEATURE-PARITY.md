# Android 基准功能对照 · RC.1

以下是源码范围，不是实际书源/真机验收结果。

| 原版领域 | iOS 对应 | 限制 |
|---|---|---|
| 书源 | SourceCore, StorageCore | 文件类型未完整执行 |
| 搜索/发现/详情/目录 | BookSearchCore | 静态同源子集，复杂 JS、动态分类、目录分页有限 |
| 规则/Java/JS | RuleEngine, JavaCompat, JavaScriptRuntime, JavaScriptBridge, ScriptContextCore, ScriptNetworkCore | 不自动执行任意导入脚本，无完整 Android 差分 |
| 登录 | WebLoginCore | 手动同源 HTTPS，未自动联动抓取 |
| 书架/进度 | StorageCore, SigmaCore | 无多设备合并 |
| 小说正文及评论 | ContentCore, TypographyCore | 静态正文、原生分页、只读评论扩展；协议兼容有限 |
| TXT/EPUB | LocalBookCore | 不保留原文件；无原版 CSS、行内图、固定版式、DRM |
| 下载 | OfflineCore | 前台按章，目录替换可清除旧下载 |
| 漫画 | ComicCore | 同源缩略图，动态解密、CDN、高清缩放、持久位置未完整实现 |
| 音频/TTS | AudioCore | 8MiB 完整音频文件，系统语音；后台/锁屏待真机验证 |
| 视频/弹幕 | VideoCore | 24MiB MP4/MOV，无HLS/直播；定时纯文本 |
| RSS/Atom | RSSCore | 无后台刷新、动态脚本或原文二次抓取 |
| 备份/同步 | BackupCore | 未加密96MiB，手动WebDAV，无增量合并、Keychain或设置 |
| UI / iPad | SwiftUI, DiagnosticsCore | 旋转、VoiceOver、真机待验收 |
| 字典、规则订阅、外部API、URL scheme | 未完成 | 后续专项移植 |

0.9.2 CI 141项及模拟器构建通过；0.9.4 工作流失败、任务取消且日志不可用；0.9.6 进入 RC 时排队。RC.1 结果以实际 CI 和设备验收为准。
