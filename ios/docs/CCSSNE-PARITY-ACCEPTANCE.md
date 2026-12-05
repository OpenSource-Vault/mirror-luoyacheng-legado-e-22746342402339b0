# CCSSNE/legado iOS 原版一致性验收清单

基准：CCSSNE/legado aa8819f383933923c4355801420e531aa80482f5。
目标：原版功能、菜单名称及排列、交互、数据和 UI 一致；唯一用户指定例外为启动图标。iOS 必需的平台差异必须记录并验证。不能以提交次数、编译成功或主观百分比替代验收。

状态：**未完成**。第十八批 CI 47531889295 完整通过；第十九批 CI 47534265111 因 RSS 两个模块未导入 SourceCore 在单测编译处失败；已补导入，第二十批仿真及滚动等待统一编译。以下是已知差异清单，不是穷尽后的功能数量统计。

| 功能域 / 原版参照 | 当前实现 | 仍须验证或补齐 |
|---|---|---|
| 原版四页签 / main_shelf, main_explore, main_rss, pref_main | 原始部分图标、布局、入口 | Android 对照截图、所有菜单位置、交互、色彩、横屏 |
| 书源管理 / BookSourceActivity、BookSourceViewModel | JSON、本地、URL、QR、预览、批量、分组、排序 | 用户 464 源文件真机完整导入；拖动、动态请求、兼容旧格式、原版界面 |
| 书源引擎 / AnalyzeRule、AnalyzeUrl、AnalyzeByJSoup | CSS/XPath/JSONPath、受限正则、索引、JS 运行与分级授权 | Rhino/Java API、动态组合、HTTP/编码/复杂请求、完整 JS 兼容，代表性规则回归 |
| 书架 / BookshelfViewModel、BookGroup | 分组、排列、书架交换、搜索、缓存 | 分组 bitmask、内置分类与开关、封面、批量换源、自动更新、精确 UI |
| 搜索/详情 / BookSearchActivity、BookInfoActivity | 搜索、来源选择、列表、目录、保存和换源 | 搜索源规则真实成功率、完整封面、源变量/书籍变量、原版菜单 |
| 阅读器 / book_read.xml、view_read_menu.xml、PageFactory | 分页、滚动、仿真、跳章、编辑、书签、摘录、换源、朗读 | 仿真手势、无缝跨章、原位选字、进度同步、翻页动画、WebDAV、书籍独立选项、真机 |
| 本地书 / LocalBook、TxtTocRule | TXT、EPUB、原文件、目录规则、重新分章 | 大文件/编码边界、EPUB 样式和图片、原版其他格式与阅读行为 |
| 发现 / ExploreFragment、ExploreAdapter | 静态与授权动态分类、搜索、分页 | 全部 style 字段、源变量、原版列表、图片与交互 |
| 订阅 / RssSortActivity、RssParserByRule、ReadRssViewModel | 多分类、正文独立请求、缓存、收藏、图片字段 | HTML 正文、图片加载、自定义图标、单 URL、PAGE、动态网络、独立收藏分组与历史 |
| 主题与设置 / ReadBookConfig、pref_config_theme、pref_config_other | 日夜色、原版预设及背景图片、排版设置 | 样式库完整导入导出、封面、字体文件、所有设置生效、系统行为 |
| 替换/目录/字典 / ReplaceRule、TxtTocRule、DictRule | 管理、导入导出、基本执行 | 完整 Java 正则、变量、字典网页、备份互通、真实规则 |
| Web / HttpServer、WebSocketServer | 授权本机只读原版 GET 子集 | Web 前端、写入审批/事务、WS 调试及搜索、局域网授权 |
| 备份与迁移 / AppWebDav、BackupRestore | iOS 本地备份与部分 WebDAV | Android 数据结构完整互通、所有配置及登录会话边界、恢复回归 |

## 发行前门槛

1. 建立原版完整页面、菜单、规则接口的逐项清单并用实际 Android 版本复核；每项标记已实现、已测试、平台差异或未实现，并附证据。
2. 原版兼容性测试覆盖用户样本书源、已知常用 CSS/JSON/XPath/JS/复合规则，不能只用合成数据验证导入。
3. 统一 CI：全部单测、模拟器编译、ARM64 编译成功；核心路径实际 iOS 安装运行。
4. 原版与 iOS 对照验收书架、搜索、导入、发现、订阅、阅读、设置及所有菜单，不接受仅能进入页面但功能不可用。
5. 不发布完整稳定版，直至全部条目完成并由用户完成真机验收；不可避免的平台差异必须明确确认。
6. 保持指定启动图标原始 blob da55f8083b717ebf70e310913fc9d1c65a1bd226 不变。

详见 CCSSNE-PORT-CONTRACT.md 的分批实现与限制记录。

第二十一批补充：第十九至二十批 CI 47534747440 完整通过；规则引擎新增原版内嵌 JSONPath 和受限末尾函数，尚需本轮测试验证。真实书源和 iOS/Android 界面对照仍未完成。

## 用户真实书源样本离线统计（2026-12-05）

重新读取此前用户提供的 JSON 文件（不上传原始文件或规则）：6,732,526 字节，464 条记录、464 个唯一 bookSourceUrl，459 条 enabled=true；地址前缀 HTTPS 336、HTTP 108、其他标识 20。基于搜索/发现/书籍/目录/正文等字符串字段的词法模式统计：显式 JS 标记 349，双花括号 443，JSONPath 内嵌花括号 162，@put/@get 标记 61，CSS 属性样式 207，## 替换标记 347，XPath 37；非空 jsLib 48，loginUrl 129。类别重叠且可能误匹配，不是支持率或运行成功率，也未发出网络请求。

第二十二批增加受限 CSS 属性存在/字面量相等匹配、真实搜索流水线中的内嵌 JSON 与属性规则合成回归，待编译。后续优先使用这份样本在真机做逐源验证，特别区分数据可导入、静态前置检查、授权执行与实际搜索/目录/正文可用性。HTTP 与非 URL 标识仍未具备完整原版执行兼容；不降低网络和脚本安全边界，也不声称 100%。

第二十三批：原版样式 JSON 子集、可持久化样式库及独立 RSS 收藏分组已实现，待集中验证。Android 外部文件引用、EInk、独立收藏表和全部原版功能仍未达到完整等效。

第二十四批：修正第二十三批测试原始字符串分隔符，增加应用主题六字段 JSON 交换、主题库保存删除、阅读提示原版编号映射（电量图标仍以文字百分比近似），修正收藏移动弹窗状态。详细原因、所需条件及逐项验收门槛见 [CCSSNE-BLOCKERS.md](CCSSNE-BLOCKERS.md)。本批尚未验证，不标记100%。
