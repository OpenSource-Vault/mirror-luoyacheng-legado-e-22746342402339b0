# 功能对照（初步清单，尚未完整源码审计）

| 原版功能 | 参考路径（main 下 app/src/main/java/io/legado/app） | 当前状态 |
|---|---|---|
| 5 种书源类型及字段 | data/entities/BookSource.kt | JSON 导入及 SQLite 保存，未执行 |
| 订阅规则 | data/entities/RssSource.kt; model/rss | JSON 导入及 SQLite 保存，未执行 |
| 书源搜索/发现/详情/目录/正文 | model/webBook | 待移植 |
| 组合规则、JS、动态 URL | model/analyzeRule; help/JsExtensions | 初始离线 CSS/XPath/JSONPath/Regex 与组合规则、静态 URL；JS 待移植，差分待验收 |
| 书架/分组/书签/记录 | data/entities; ui/book | Book/Chapter SQLite 保存、读取、目录事务与级联删除；UI、分组与书签待移植 |
| 本地 TXT/EPUB、替换、字典 | model/localBook; ui/replace; ui/dict | 待移植 |
| 阅读/排版/仿真/滚动/段评 | model/ReadBook.kt; data/entities/rule/ReviewRule.kt | 待移植；原版未实现项另标 |
| 漫画/音频/视频/歌词/弹幕 | model/ReadManga.kt; AudioPlay.kt; VideoPlay.kt | 待移植 |
| 文件下载/缓存 | model/Download.kt; CacheBook.kt | 待移植 |
| 自定义 TTS | model/ReadAloud.kt; data/entities/HttpTTS.kt | 待移植 |
| 规则订阅、同步、API/URL Scheme | model/RuleUpdate.kt; model/remote; api | 待审计 |

验收字段后续细化为原版实现位置、iOS 模块、用例、结果、限制、证据。使用自建或合法授权测试源及固定响应，比较 Android 与 iOS 的搜索、目录、正文等输出。不承诺所有第三方源可用。

网络基础：URLSession GET/POST/HEAD、会话 Cookie、次数/毫秒限流、显式字符编码。尚未连接规则引擎，可选 Keychain 持久 Cookie 已编写，Apple 实测、跨站重定向及真实书源兼容待验收。

0.3.1：JSONPath 高级子集、正则分组/首次替换、HTML/JSON 片段、UTF-8 静态 HTTP 请求编译器已编写。未通过 Android 差分，复杂规则仍有缺口。
