# 阅读 iOS：界面与阅读体验修复记录

日期：2026-12-25（Asia/Shanghai）  
开发分支：`codex/ios-reader-experience-20261225`  
目标版本：`1.0.0-rc.13`，Build `37`  
记录范围：第一轮缺陷修复、统一界面、阅读统计、发现与订阅合并、新翻页效果，以及后续验收和功能补齐。

## 1. 当前结论与交付边界

本轮已经修改实际应用代码，覆盖书架、搜索、详情、阅读器、目录、主题设置、发现、订阅、统计、文件管理和相关工具。底部一级导航调整为 **书架 / 发现 / 统计 / 搜索 / 设置**；发现与订阅共用一个入口，在左上标题菜单切换，右侧保留当前模式的操作。

本文件记录的是待原生验证的开发候选版本。已完成 42 个修改或新增 Swift 文件的 tree-sitter 语法检查、`native-ui-audit.py` 静态检查、workflow YAML 与内嵌 shell 语法检查，以及差异格式检查；尚未据此宣称 Swift 编译、模拟器操作、真实书源、真机安装或 IPA 验收通过。代码和本文已实际推送至 GitHub；当前构建阻塞与继续方式记录在第 13 节。

用户的完整目标是把 Android「阅读」的小说获取与管理功能，与优秀本地阅读器的阅读和排版体验结合。本轮先处理影响操作的故障和不一致界面，并加入有实际数据支持的统计和新翻页方式。**本轮不代表已经完整实现 Android 阅读全部功能，也不代表所有书源均已兼容。**

### 1.1 状态用语

| 状态 | 本文含义 |
| --- | --- |
| 代码已改 | 已落到本分支文件，尚需编译和行为验证 |
| 静态检查通过 | 语法树或仓库静态规则检查通过，不等于 SDK 类型检查或运行成功 |
| 已补测试 | 有可执行的单元或 UI 回归用例，本地未执行原生测试 |
| 待原生验证 | 需 Xcode、模拟器或真机确认 |
| 待真实源验证 | 需用户已有、有效且具备相应能力的书源或订阅源执行真实流程 |
| 后续阶段 | 尚未实现或尚未完成覆盖，不能在发布说明中写成已完成 |

### 1.2 上游与参考优先级

当前仓库开发规则采用 `CCSSNE/legado` 固定快照 `aa8819f383933923c4355801420e531aa80482f5` 作为 Android 功能语义基线。以最新 `DEVELOPMENT-RULES.md` 和 `CODEX-RESUME.md` 为准；早期 RC 文档里其他上游快照不应悄悄覆盖当前基线。

用户这次明确要求大幅调整界面，并要求搜索、参考其他实现。此前针对旧阶段的暂停开发或不修改界面要求，不应被误用于阻止本轮已授权工作。继续保留当前 Bundle ID、已有用户数据、书源权限边界和已知格式兼容性。

参考产品只用于验证功能组织和交互方案。不能把某一张静态截图当作当前仓库某个版本的运行证明，也不复制他人的专有代码、封面、主题图片和应用图标。

## 2. 全部 20 张截图的对应与取舍

以下沿用接手前记录的 20 张图对应关系。本次工作区未找到这些原图，未逐张复核视觉差异。按最新文字要求实现，实测截图来自本仓库的模拟器运行。“画面线索”表示可见的表现，不表示已在当前代码中复现了运行时故障。

| 编号与文件 | 画面内容 | 类型与本轮采用方式 |
| --- | --- | --- |
| 01 `IMG_6542.png` | 书架灰底、分组胶囊、封面和文件夹列表、悬浮底栏 | 视觉参考。统一页面底色、列表边距、分组选择与浮动导航；不照搬示例书籍内容 |
| 02 `IMG_6543.png` | 沉浸式正文、章节装饰、页眉页脚 | 阅读参考。保持正文清楚和阅读纸张独立；控制层收起后不留下多余说明 |
| 03 `IMG_6544.png` | 阅读控制展开，顶部三个分散胶囊，较大的进度滑块 | 参考兼问题线索。顶部合并为一个玻璃控制条，底部缩小滑块外观并保留可操作区域 |
| 04 `IMG_6545.webp` | 书籍与来源动作卡，封面、格式、进度、搜索、刷新、网页、换源、下载 | 功能组织参考。保留真实书籍操作，清理重复入口；操作必须接实际书籍与来源 |
| 05 `IMG_6546.webp` | 书源配置列表、搜索框、彩色卡片 | 发现列表参考。整行可进入二级页面；来源、分组和搜索信息应易辨认 |
| 06 `IMG_6547.webp` | 分类二级页，多处加载中，一处加载失败重试 | 状态问题线索。分类加载应可取消、重试和返回；不能让上一请求持续覆盖新页面 |
| 07 `IMG_6548.webp` | 书签设置、网格或杂志布局、首屏配置、榜单排列及关键词 | 设置组织参考。采用有层次的二级设置；不把该产品全部布局选项当作本轮已实现功能 |
| 08 `IMG_6549.webp` | 今日阅读环、本周、近 30 日图表及登录过期提示 | 统计参考。加入真实持久化阅读和听书数据；示例图中的账号状态不当作本项目的登录验证结果 |
| 09 `IMG_6550.png` | 章节插图和段落评论气泡 | 阅读内容参考。保留已有章节插图、段评样式入口；不生成虚假的评论数或内容 |
| 10 `IMG_6551.png` | 更多设置：排版、书源、翻页手势、显示内容、阅读习惯 | 信息层级参考。阅读设置归类，正文净化和较少使用的选项收进其他设置 |
| 11 `IMG_6552.png` | 排版实时预览、行段间距、边距、页眉页脚、数值步进与行高滑块 | 排版参考。使用同一套预览和数值行，参数调整可见，避免大滑块挤占页面 |
| 12 `IMG_6553.webp` | 短剧发现页的顶部分类搜索、精选、推荐网格和悬浮导航 | **仅布局参考**。借鉴标题切换和工具排列，不增加短剧业务，也不抓取示例影视图片 |
| 13 `IMG_6554.png` | 阅读设置面板、亮度、字号、间距、主题卡、翻页与更多设置 | 本地阅读交互参考。提炼常用调节与深入设置的层次；用户要求二级页面的项目仍使用页面推进 |
| 14 `IMG_6555.png` | 主题、配色、排版、字体编辑器，作用范围与紧凑数值控件 | 排版参考。体现参数可预览、作用范围明确；完整多范围样式系统仍需后续核对，不冒充已完全对齐 |
| 15 `IMG_6556.png` | 可搜索的更多设置，排版、划词等分类与选择菜单配置 | 深层设置参考。采用分组和明确入口；设置搜索和所有细粒度划词配置不列为本轮已完成 |
| 16 `IMG_6557.webp` | 阅读与翻页预览、水波纹圆与直等选项、速度调节 | 功能参考兼布局线索。加入真实页面过渡，预览与实际阅读使用同一效果能力；整理布局 |
| 17 `IMG_6558.webp` | 页眉页脚预览、系统状态栏和左右中字段，控制行可见裁切 | 明确布局线索。改为稳定的分组设置和字段二级选择，需在大字号、横屏下验收无裁切 |
| 18 `IMG_6559.webp` | 字体与排版预览，字号字重展开，字体和段落折叠 | 排版一致性线索。共享字体排版页面和返回路径，不承诺实现截图里每一种字重控制 |
| 19 `IMG_6560.webp` | 首行缩进、行距、字距、段距、底部对齐，滑块下出现多余数字 | 数值控件线索。统一数值与滑块呈现，移除旧面板重复布局，保留可读的单位和步进 |
| 20 `IMG_6561.webp` | 阅读更多菜单、左侧勾选、书签、预加载、评论、来源和登录入口 | 菜单问题线索。统一前置图标与末尾选中状态，常用操作保留，重复或旧入口整理；进度条采用紧凑样式 |

静态图片不能证明复制崩溃、返回失效、网络无结果或动画卡顿的具体原因。下文根因采用代码检查所得；这些运行表现仍有专门回归项。

## 3. 界面与导航规范

### 3.1 统一外观

应用默认浅色画布统一为灰色；导航区域、列表滚动区域和安全区使用同一底色来源。列表不再额外绘制系统白色滚动背景。文字主次使用语义颜色，深色模式保持可读性；书籍正文仍遵从用户选择的纸张、背景图和日夜主题。

玻璃材质集中用于导航与操作层。系统支持时采用原生 Liquid Glass，较早支持系统使用既有材质回退。不能用一个不透明背景覆盖正文，或把文字本身模糊以制造“玻璃”效果。

菜单统一为“前置图标 / 文案 / 末尾状态”。选中勾放在末尾；整组无图标的书籍元数据行保持一致。浮出菜单锚定实际触发控件，先关闭旧菜单再打开下一目的页面，避免叠加失效和错误定位。

### 3.2 一级与二级页面

| 一级入口 | 内容与二级页面 |
| --- | --- |
| 书架 | 分组选择只负责筛选；分组管理留在更多菜单；书籍详情、目录与分组为清楚的二级流程 |
| 发现 | 左上标题下拉选择发现或订阅；右侧动作随模式变化；书源整行进入分类，订阅进入分类、文章列表和正文 |
| 统计 | 今日目标、阅读和听书、连续天数、趋势、最近在读、单书记录与统计设置 |
| 搜索 | 独立搜索入口；上方任务进度；排序、书源范围、书籍类型等进入二级选择 |
| 设置 | 原个人页改为设置；主题模式在主题设置内；文件、历史、工具、外部服务和关于继续按用途组织 |

每个主标签保持独立 `NavigationStack`。旧的 `feeds` 首页设置和路由映射到发现入口的订阅模式；不留下失效入口。发现和订阅任一启用时显示合并入口。阅读器由根部全屏入口承接，统计、历史和文件管理均可调用相同打开书籍流程。

### 3.3 阅读设置

阅读设置与应用主题内的阅读设置共享 `ReaderLayoutSettingsContent`。首页六项为：字体与排版、阅读与翻页、页面边距、阅读背景、页眉页脚、其他设置；按可用宽度和字体大小调整列数与卡片尺寸，可滚动容纳辅助功能大字号。

各项在同一个设置导航栈中继续推进，返回只回上一层。字体选择、主题样式库、背景图和页眉页脚字段不再依赖重复的嵌套导航栈。日夜模式与亮度在设置内，自动翻页参数在阅读与翻页内；阅读右上菜单保留开始或停止自动翻页的快捷操作。

## 4. 需求追踪矩阵

以下“待验”均指代码已修改但尚需原生行为确认，不能作为已经通过真机测试的表述。

### 4.1 书架、搜索与详情

| ID | 用户要求或问题 | 本轮实际处理 | 文件与验收点 |
| --- | --- | --- | --- |
| G01 | 上下灰白混杂，背景和间距不一致 | 共享画布、安全区与导航背景；隐藏 List 默认白底 | `ReaderUIComponents.swift`、`ReaderApp.swift`；待验各主页面、搜索展开和返回 |
| G02 | 选中勾统一放后面，菜单图标格式一致 | 新增共享选项行与锚定菜单，已用于本轮修改范围 | `ReaderChoiceRow`、`ReaderAnchoredMenu` 等；待验行对齐、选中状态和辅助功能 |
| G03 | 底栏悬浮液态玻璃 | 主导航保留原生玻璃路径，重排五个入口，统一背景 | `ReaderApp.swift`、共享组件；待验不同系统和屏幕尺寸 |
| S01 | 书架分类菜单只选分类，分组管理不要重复 | 分类菜单使用末尾勾；移除其中重复分组管理，保留更多菜单入口 | `BookDetailView.swift` 中 `LocalShelfView`；待验筛选和分组编辑 |
| S02 | 搜索排序在前，精准搜索等有统一图标 | 顺序调整为结果排序、精准搜索、书源管理、多选分组、书籍类型 | `BookSearchView.swift`；待验按钮、图标和勾选 |
| S03 | 全部书源、分组和类型二级选择 | 通过独立二级设置呈现排序、范围、类型和源管理 | `BookSearchView.swift`；待验选中后结果范围正确 |
| S04 | 已完成多少个书源单独显示在顶部 | `safeAreaInset` 进度区，含停止、失败与重试状态 | `BookSearchView.swift`；待验结果滚动与键盘不会覆盖进度 |
| S05 | 搜索结束、取消或返回行为异常 | 请求 UUID 约束回调归属；取消清任务且保留已有结果；旧请求不能结束新请求 | `BookSearchView.swift`；需慢源、快速连续搜索和取消测试 |
| D01 | 详情按作者、来源、最新、分组、目录、简介组织 | 元数据样式统一；使用一致的无图标行和主文字颜色 | `BookDetailView.swift`；待验在线与本地书籍 |
| D02 | 来源可换、分组可设置、目录可查看 | 来源进入实际换源流程；新增分组页面，支持选择和新建；目录进入页面 | `BookDetailView.swift`、`BookGroupingView.swift`；需真实换源链路验证 |
| D03 | 移除详情与目录已加载等常驻提示 | 删除成功后重复说明，保留实际错误状态 | `BookDetailView.swift`；待验无信息缺失或失败静默 |
| D04 | 目录正逆序并能直接到顶部、底部 | 目录加入顶、底及当前章节定位；排序末尾勾 | `BookDetailView.swift`、`ChapterReaderView.swift`；待验大目录和从中部跳转 |
| D05 | 分组不应导致阅读进度丢失 | 分组页仅改变分组；未入书架时保存并加入 | `BookGroupingView.swift`；待验已下载、已阅读书籍的进度保持 |

### 4.2 阅读器、选择复制与排版

| ID | 用户要求或问题 | 本轮实际处理 | 文件与验收点 |
| --- | --- | --- | --- |
| R01 | 顶部退出、来源和动作合为一条 | 顶部整合为单一玻璃控制条 | `ChapterReaderView.swift`；待验长书名、横屏和返回点击区域 |
| R02 | 点击中间及菜单出现要有连续感 | 控制层过渡和菜单组织整理；设置预览与新效果接入 | 阅读器及共享组件；视觉时长和原生玻璃需真机观察 |
| R03 | 底部重做，进度滑块太大 | 紧凑滑块保留 44 pt 操作区域和辅助功能；正常结束一次提交，取消拖动恢复原值 | `ReaderCompactSlider.swift`；待验拖动、取消、VoiceOver 和跳章 |
| R04 | 换源重复，日夜与自动翻页应归设置 | 删除底部重复换源；日夜在设置；自动翻页参数在翻页页，开始停止在更多菜单 | `ChapterReaderView.swift`、`ReaderLayoutSettingsContent.swift` |
| R05 | 右上保留书内搜索、书签、编辑正文、净化 | 菜单保留上述真实入口并统一格式 | `ChapterReaderView.swift`、`ReaderMenuSettings.swift`；需逐项功能验收 |
| R06 | 替换净化归正文净化，重复标题放其他设置 | 正文净化中有替换开关、重复标题开关、规则和简繁转换 | `ReaderLayoutSettingsContent.swift`；待验替换开启关闭和单书影响 |
| R07 | 章节插图移到设置 | 其他设置保留插图动作入口，已有内容能力不拆除 | `ReaderLayoutSettingsContent.swift`；真实带图章节待验 |
| R08 | 选中文字或复制直接退出 | 修复滚动页变化清空原生选区的竞态；分页选区把 CoreText 属性转换为 TextKit 接受的属性 | `OriginalInlineSelection.swift`、`OriginalNativeReadingModes.swift`、`ChapterReaderView.swift`；已补连续滚动和分页复制 UI 测试，未执行 |
| R09 | 删除摘录字典和旧书签摘录入口 | 移除阅读器旧入口，保留已有数据与仍需要的书签功能 | `ChapterReaderView.swift`；不能把移除 UI 误做删除用户记录 |
| R10 | 目录和书签底色统一，随时能顶底跳转 | 使用统一画布和导航；目录有顶、底、当前章动作 | `ChapterReaderView.swift`；待验切换目录书签和长列表 |
| R11 | 字体与排版返回应回上一层 | 新共享设置路由在一个栈推进；主题样式库支持嵌入 | `ReaderLayoutSettingsContent.swift`、`ReaderLiveLayoutPanel.swift`、`ReadingSettingsView.swift`、`OriginalStyleLibraryView.swift` |
| R12 | 字体、字号、间距和页眉页脚有一致 UI 与预览 | 字体选择、数值步进、紧凑滑块、正文边距、六处页眉页脚字段统一呈现 | 同上；待验小屏、辅助功能大字号、键盘和旋转 |
| R13 | 字体右侧能继续选择或替换 | 字体行进入系统与自定义字体选择入口；内置字体仍可直接切换 | `ReaderLayoutSettingsContent.swift`；自定义字体导入与实际字体文件需原生回归 |
| R14 | 六个设置入口合适铺满，不留下大空白 | 设置首页根据可用尺寸调整六卡高度，超出时可滚动 | `ReaderLayoutSettingsContent.swift`；不能只凭语法检查断言所有设备没有空隙 |
| R15 | 增加圆形水纹、直线波纹、破碎等翻页 | 加入圆形水波纹、直线水波纹、碎片、渐隐；保留旧翻页方式 | `ReaderPageTurnSurface.swift`、`ReadingPreferences.swift`、`ReadingState.swift`；已补存储和操作回归用例 |
| R16 | 新翻页不是仅改名字或显示装饰 | 使用前后两页真实排版快照过渡；动画结束提交逻辑与页面状态相连 | `ReaderPageTurnSurface.swift`；需真机流畅性、快速点击和跨章验证 |
| R17 | 自动翻页详细设置 | 支持间隔、跨章、点击与滑动开关、方向、时长和触摸阈值入口 | `ReaderLayoutSettingsContent.swift`；待验计时器与页面交互不重复翻页 |
| R18 | 口述中另有“自动翻译更多设置” | 未把翻译自动当作翻页。此次未新增网络翻译引擎或服务配置 | 后续单独列出语言转换和翻译能力；不要在验收中勾成已完成 |
| R19 | 朗读设置更详细，长说明折叠 | 系统朗读与 HTTP 引擎参数整理；速度、声音、定时、错误和帮助有清楚入口 | `SpeechReaderView.swift`、`HTTPSpeechView.swift`；真实引擎、路由中断和定时待验 |

### 4.3 发现、订阅、统计与辅助工具

| ID | 用户要求或问题 | 本轮实际处理 | 文件与验收点 |
| --- | --- | --- | --- |
| E01 | 点击发现来源整行进入二级分类 | 从行内展开改为页面导航，整行命中；不要求只点右箭头 | `ExploreView.swift`；已补反复进入、返回用例 |
| E02 | 分类无结果、一直加载、返回不正确 | 分类与书列表各自管理任务和请求身份；取消清状态，返回可恢复；有效错误与重试保留 | `ExploreView.swift`；真实失效源与慢源待验 |
| E03 | 发现与订阅合并，左上切模式，右侧操作 | 新增 `DiscoverSubscriptionHub`，模式持久化，当前会话中筛选和列表状态独立保存 | `DiscoverSubscriptionHub.swift`、`OriginalRSSHomeView.swift`、`ReaderApp.swift` |
| E04 | 订阅根本不能用或返回不正常 | 源切换清旧任务；动态分类仍可显示缓存；文章打开不自动要求刷新；有正文规则时可加载全文 | `FeedReaderView.swift`；已补本地缓存文章路径，真实订阅规则未实测 |
| E05 | 模式切换不要重置所有内容 | 保留独立搜索、源分组、图标与发现分类缓存；缓存受源文档快照约束 | Hub 及两个首页；分类缓存限量，不保证跨进程全部页面状态恢复 |
| T01 | 底栏增加阅读统计 | 新增独立统计标签与页面 | `ReadingStatisticsView.swift`、`ReaderApp.swift`；待验真实数据刷新 |
| T02 | 看读了什么、读多久、趋势 | 今日阅读目标、阅读与听书、连续天数、7/30/90 日趋势、最近在读与单书页 | `ReadingStatisticsView.swift`；无记录时显示真实空态，不展示示例数据 |
| T03 | 时间记录必须实际有效 | 按单调时钟测量正文可见时间；按实际 TTS 播放测量听书；分别持久化 | `ChapterReaderView.swift`、两个朗读器、`ReaderActivity.swift`、`SQLiteSourceStore.swift` |
| T04 | 旧记录和备份不能丢 | v2 备份包含历史与每日活动；兼容 v1 导入且不因旧格式缺字段清空现有统计 | `BackupFormat.swift`、`SQLiteSourceStore.swift`；已补存储测试，待执行 |
| A01 | TXT 目录、字典规则选中后更多按钮可点 | 批量动作放入右上更多；清理失效选择；删除明确绑定目标 | `OriginalTXTTOCRuleView.swift`、`OriginalDictionaryView.swift`；待验多选与取消 |
| A02 | 点哪里删除就在哪里弹出 | 删除使用锚定触发控件的 popover，避免整个页面顶部弹出 | 同上及共享删除菜单；需 iPhone/iPad 实际定位检查 |
| A03 | 主题模式合并、六项主题设置都进入二级 | 主题模式直接位于主题页；应用图标、字号、默认封面、主题库、白天、夜间推进页面 | `AppearanceSettingsView.swift`、`OriginalAppThemeLibraryView.swift` |
| A04 | 更多主题、系统导航等不要混在主页面 | 更多主题、系统信息与说明进入二级；不把说明标签伪装成可操作开关 | `AppearanceSettingsView.swift`；待验入口层次 |
| A05 | 自定义应用图标 | 保留主图标与七个安装包内备用图标切换；自定义入口明确解释实际系统能力 | `ReaderAlternateIconSettingsView.swift`；任意图片设为系统图标未实现 |
| A06 | 外部服务授权进入二级 | 书源、RSS、书架权限分开；推入子页不清选择；服务启动错误可见 | `LocalReaderServiceView.swift`；原权限范围保留 |
| A07 | 阅读记录图标直观，返回与颜色一致 | 用时钟和记录中/已暂停状态；排序末尾勾，打开书籍统一交根部 | `OriginalLibraryRecordsView.swift`、`ReaderApp.swift` |
| A08 | 文件管理区分导入、缓存、临时等 | 增加导入、离线、缓存、临时四类实际清单，原文件导出及分项清理 | `StorageManagementView.swift`；不把原书或所有数据库文件搬入临时目录 |
| A09 | 关于包含版本、开源地址等正式信息 | 展示版本及 Build、支持平台、项目、问题、许可证和诊断信息 | `ReaderApp.swift`；链接和最终版本需包内核对 |

## 5. 已找到的代码原因与修复方式

### 接续 PR #3

- 阶段 0 核对远端 f852d3f、候选实现 a345254 和上一份包 b952898。未收到可读取的原图或崩溃日志，沿用第 2 节映射。旧包的验证不计入本轮。
- 阶段 1 修正分页选区与章节偏移的边界检查、空白长按回退和异步回调失效条件。子页移除整套设置关闭按钮，回归要求逐级返回。搜索范围从即时 ID 快照改成全部、分组或指定来源，输入新词立即取消旧请求。订阅切源清理旧授权提示和错误，缓存读取失败不再被刷新成功覆盖。更多菜单在弹层消失后触发一次操作。


这些是能在代码中确认的结构问题。对用户报告的“退出”“点击不了”“返回不了”，在拿到原生运行证据前，应称为“对应风险已处理”，不能宣称掌握唯一崩溃原因。

| 问题 | 代码中的原因或风险 | 修改方式 |
| --- | --- | --- |
| 页面上下底色不同 | 统一导航没有同时处理 List 自身的系统滚动背景；部分根部标题与内容分别着色 | 共享灰色画布覆盖安全区，隐藏默认 List 背景；根部使用同一背景来源 |
| 设置返回跳过上一层 | 阅读设置和主题库混用 sheet、内嵌导航栈，目的页自身负责关闭整层 | 共享设置内容和路由；支持嵌入既有导航栈，区分返回一层与关闭设置 |
| 删除菜单出现在页面上方或目标错位 | 全页挂载确认弹窗，先改选择集合再由页面弹出 | 每个触发控件锚定 popover；动作持有明确目标，批量动作独立 |
| 选中文字后选区被清除 | 连续滚动报告当前页触发页面变化处理，变化处理又清空选区，干扰原生选择流程 | 保持同一 `UITextView` 的选择状态，区分滚动进度报告和主动换页 |
| 分页选择存在文本属性风险 | CoreText 排版属性直接交给 TextKit，二者需要的字体和段落属性类型不同 | 转换为 `UIFont`、`NSMutableParagraphStyle` 等原生文本属性后再用于选择层 |
| 搜索或分类取消后仍影响新页面 | 异步回调缺少足够的请求归属，旧任务结束可清理新任务或写入过期结果 | 每次请求赋独立 UUID；回调、defer 和存储前检查身份与取消状态 |
| 返回发现后卡在加载状态 | 视图消失取消任务却没有完整清理或重建恢复状态 | 明确暂停、取消、完成缓存、再次进入时的恢复逻辑；分类页与书列表分别处理 |
| 切订阅后显示旧源分类或空缓存 | 旧分类快照、源身份与列表过滤没有同步；未知动态分类导致过度过滤 | 切源重置归属；在缺少分类定义时仍允许显示该源已存文章 |
| 订阅文章摘要不能继续读取 | 有摘要即被当作已完成正文，隐藏全文动作 | 摘要与全文状态分离；有适用正文规则和有效来源时提供全文读取 |
| 外部服务子设置一返回选择就丢 | `onDisappear` 无条件清空选择；推进子页面也触发消失 | 推入子页时保留选择，真正退出服务页面才按既有逻辑停服务 |
| 阅读统计不能说明每天读了什么 | 原历史主要保存累计记录，缺少按日、按阅读类型的活动表 | 新增每日活动模型与 SQLite 表；旧累计记录保留，新趋势从可证明的数据开始 |
| 计时有少算或误算风险 | 固定定时脉冲容易把延迟、暂停或最后不足一个周期的时间处理错误 | 用单调时钟实际增量；定时器只负责刷写；切菜单、离开或失活时刷写已积累整秒 |

- 阶段 2 在设置中增加 TTS 管理，沿用原引擎存储，支持多选、编辑、删除和显式导出。批量删除捕获选中 ID。六个阅读设置入口按可用宽度调整列数，数值行统一单位和辅助功能调整。预览和正文共用 Core Text、页边距和页眉页脚组件。保留 Android 12 个位置内容码，本章进度在旧端回退为章内页码，新动效回退为滑动，iOS 扩展字段保留往返。

- 阶段 3 详情目录按章节 URL 定位。换源验证正文后只在章节唯一匹配且正文摘要一致或原段落唯一时迁移位置，其他情况说明回退到章首。新书与分组一起写入，已有分组保存前核对原分组，避免覆盖并发修改。

- 阶段 4 选字、工具层、弹窗和未排版状态暂停阅读计时。系统朗读只在合成器回调开始或恢复后计时。过午夜的延迟写入保留实际区间。滑块取消不提交，新动效在切后台和减少动态效果时停表，限制过渡期间的连续翻页。

- 阶段 5 TXT 新增带 BOM 的 UTF-32 大小端识别和手动选择，拒绝半个码元。EPUB 按导航角色区分目录与页码表，支持分节首个子元素为锚点的目录，保留章节插图归属。复杂表格、脚注和完整 CSS 仍按原版预览能力验收。

- 阶段 6 [首次 Stage E](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51662690797) 在 1df1031 通过 Swift 498 项，4 项因缺少外部输入跳过。模拟器编译在 ReaderApp.swift 第 78 行失败。统计页使用的 LibraryRecord 缺少 SigmaCore 导入，补齐后复验。本次运行未生成 IPA。

- [8474b35 的 Stage E](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51665164247) 通过编译。界面测试 iPhone 失败 5 项，iPad 失败 8 项。使用实际 UI 层级修复 iPad 顶部标签、搜索遮挡模式按钮、订阅分类点击和设置返回后关闭按钮缺失。此轮仅生成中间应用包。

- [a77808f 的 Stage E](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51670030569) 两端各 14/15 通过。改字号和旋转后，点击下一章关闭了浮层，界面层级仍显示第一章。不能仅靠日志认定手势分发的具体原因。更换两侧章节按钮为明确文字和完整矩形点击区，隔离底层手势，新增可点性和尺寸断言。实测发现页左上按钮只露出箭头，同时修正标题宽度。

- [3ed9e78 的 Stage E](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51678575138) 确认发现标题与筛选正常，但新增的透明关闭区域影响了打开阅读设置，两端各 3 项失败。移除透明层，让按钮自身定义完整点击区。再次核对设置返回、选字和跨章回归。

- [a1877b3 的 Stage E](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51686082242) 首次未分到执行器，第二次 Intel 两端超时，第三次 ARM 两端跨章与设置通过。iPad 全通过，iPhone 14/15。一次发现模式点按命中同标识的 Other 容器后菜单没有出现。改为等待来源和实际按钮，验证按钮可点击、弹层出现并且选择后标题变化。

- [096c3ff 的 Stage E](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51706330897) 第 1、3 次未分到 ARM 执行器。第 2 次 Intel 的 rsvg-convert 加载 libxml2.16.dylib 失败。第 4 次 ARM 完整通过，Swift 498 通过、4 跳过，双端各 15 项通过，98 张截图。下载核对了同次未签名 IPA 与设备包。复核警告发现书架「阅读历史」原回调只构造了 AnyView，没有展示。该包保留为中间验证记录。

- 书架阅读历史改用和统计相同的根级全屏阅读器。增加翻页、退出、从历史续读、滑动进度、再续读及回到历史的界面回归。进度控制现在区分拖动预览与阅读位置，统一处理取消、失效、重复松手和辅助功能调整。单章不再播报两章。新增 TTS 批量取消和指定行删除检查，删除按钮提供目标提示。三个导入入口保留 HTTPS 校验并移除未使用的局部变量。WSL 可移植子集通过 45 项。

- [b369c45 的 Stage E](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/51719150070) 通过编译及 501 项 Swift 测试，4 项跳过。两台模拟器均为 14/16。测试点击阅读记录行中心后仍停留在列表，点击 TTS 批量删除行中心后未出现确认。原生辅助功能框占整行，但实际按钮内容存在空白区。扩大按钮标签的矩形点击区，文件管理的清缓存整行也采用同样处理。保留原有点击与结果断言，未进入 IPA 打包。

## 6. 关键实现与兼容性说明

### 6.1 发现与订阅

`DiscoverSubscriptionHub.swift` 使用 `reader.discoveryHub.mode` 保存模式，值为 `discover` 或 `subscriptions`。两个模式持有独立浏览状态；在本次页面会话中保留关键词、源分组、图标加载状态和已完成的发现分类。分类缓存以具体源文档为依据并有限量，源变更后不沿用旧规则的结果。

发现流程为：来源列表 → 来源分类页 → 分类书籍列表 → 书籍详情。类别页和列表页均保留错误、取消与重试。分页能力沿用既有实现与边界，未扩大下载或解析上限来伪装完整兼容。

订阅流程为：来源 → 分类/文章列表 → 已缓存文章 → 按需读取完整正文。打开本地已缓存文章不会自动弹出刷新授权提示；需要网络读取或脚本能力时仍按原规则检查。执行前和提交结果前都检查来源身份，避免删除或改动来源后旧任务写回。

原有同源检查、源授权、受支持登录方式、脚本同意流程和分页上限继续存在。不以关闭校验来让故障“消失”，也不把不支持的登录、脚本或跨域行为写成已经兼容。

### 6.2 统计数据与备份

新增 `SigmaCore/ReaderActivity.swift`，区分 `reading` 与 `listening`。活动按“日期 + 类型 + 书籍 ID”记录，保留标题、作者、时长和最近活动时间；SQLite 新表为 `reader_activity`。

计时数据来自实际行为：

- 阅读：正文在前台可见时以 `systemUptime` 累积，设置、菜单、朗读或场景失活等状态停止本段阅读计时；五秒只作为刷写节奏。离开、取消、打开控制层或应用失活时刷写整秒，余数留在本次会话测量中；不伪造不足一秒的时间。
- 系统朗读：依据语音代理的实际播放状态和单调时钟，暂停、停止和未开始播放阶段不计时。
- HTTP 朗读：依据播放器 `currentTime` 增量，不把下载或等待期间计成听书。
- 每次持久化脉冲最多 60 秒，存储调用串行；旧任务 token 失效后不得重复计时。
- 跨本地午夜的脉冲按实际日期拆分；读取趋势补齐零天数，连续阅读天数允许“今天还没读、昨天有记录”的正常情况。

阅读累计继续兼容旧历史；听书使用独立活动数据，不混入旧的阅读累计字段。书籍从书架删除后，不级联删除历史和活动记录。没有旧的每日数据时，不用累计时长倒推历史趋势。

备份格式升级为 `READER-BACKUP-2`，包括历史和每日活动，仍能读取 v1。v2 还原使用新格式携带的统计；v1 本身没有这些表，导入时不会因此清空设备当前统计。v1 恢复后由导入书籍的 `readingPosition` 补入缺少的零秒历史，使用 `INSERT OR IGNORE` 保留本机同 ID 已记录的时长，不把只有位置的数据伪造为阅读时长。旧库和 v1 备份的回归范围见第 8 节。

备份解析另已增加真实 Gregorian 日期校验，并拒绝 v1 格式携带 v2 的历史或每日活动行，避免接受格式版本与内容不一致的数据。相关新增用例覆盖 v1 导入空库、导入已有统计的设备、日期校验和版本行约束；仅完成静态检查，尚未执行 XCTest。

当前统计页面提供今日目标、阅读、听书、连续天数、7/30/90 日趋势、最近在读及单书活动。任意日期筛选、热力图、报表导出、跨设备统计合并并非本轮已完成范围。

### 6.3 新翻页效果

`OriginalPageAnimation` 保留旧值 `simulation`、`cover`、`slide`、`scroll`、`none`，新增 `circularRipple`、`linearRipple`、`shatter`、`fade`。单书偏好校验已接受新值；没有擅自给 Android 样式交换格式分配不存在的新编号。

`ReaderPageTurnSurface.swift` 用两张真实 CoreText 排版页面快照实现过渡：圆形或直线波前逐步揭示下一页，碎片效果通过分块位移、旋转和透明度变化退出，渐隐采用页面交替淡入淡出。效果不是放在正文上方但不参与换页的装饰动画。

快速连续翻页会终止旧动画，不重复提交目标页；跨章或旋转后快照版本不同的情况安全直接切换，避免过期页面残影。视图离开窗口时结束显示刷新；系统“减弱动态效果”开启时直接切页。

仍需验证真实设备的帧率、发热、长时间翻页、不同字号、跨章和前后台切换。不能用静态截图证明水纹已经流畅，也不能宣称截图参考产品原本就有所有新效果。

### 6.4 选择、返回与数据保护

复制修复同时覆盖连续滚动和分页文本选择；这两条路径使用不同渲染与选择机制，因此各自新增 UI 回归。应检查选区保留、复制内容、取消选区、页码与阅读位置，以及整个阅读器是否仍在前台。

删除摘录字典或旧归档入口只意味着界面整理，不清空既有书签、注释和历史。修改分组、换源和目录导航应沿用现有书籍身份与阅读状态；换源仍需真实来源验证，不以新建一本空进度书替代正确的状态衔接。

### 6.5 应用图标的实际能力

本包可切换默认图标和已声明的七个备用图标 `Launcher1` 至 `Launcher7`。iOS 的 `setAlternateIconName` 使用安装包和 Info.plist 声明的图标名称，不能把用户在运行时选取的任意照片直接变成应用图标。

“自定义图标”当前是能力说明入口，不伪装成已完成的图片导入功能。若后续需要新的专属图标，应先准备图标资源、加入包内声明并重新构建。主题背景图、默认书籍封面与系统应用图标是三种不同功能，不能混用。

### 6.6 文件管理

导入、离线、缓存、临时是基于实际资源的管理视图。已有导入文件和离线正文不因本次 UI 分类被无条件移动或删掉；临时项只识别应用自己的分享和播放中间文件。导出使用真实 TXT/EPUB 原文件或已有导出路径，缓存清理只针对所选分类。

需要真机核对文件分享、导出文件可读性、清理后的书籍可继续阅读，以及 iOS 文件选择器授权后的访问行为。

## 7. Android 功能基线与参考产品

### 7.1 小说功能核查矩阵

规则语义以固定快照为准。源字段、规则解析、目录分页、更新前脚本、内容订阅和累计记录分别核对了 [BookSource](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/data/entities/BookSource.kt)、[AnalyzeRule](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/analyzeRule/AnalyzeRule.kt)、[BookChapterList](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/webBook/BookChapterList.kt#L49-L120)、[WebBook](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/webBook/WebBook.kt#L199-L235)、[Rss](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/model/rss/Rss.kt#L21-L66) 和 [ReadRecord](https://github.com/CCSSNE/legado/blob/aa8819f383933923c4355801420e531aa80482f5/app/src/main/java/io/legado/app/data/entities/ReadRecord.kt)。官方说明另用于核对用户操作。[导入来源](https://gedoor.github.io/docs/get-started-quickly/add-sources)、[搜索和停止](https://gedoor.github.io/docs/get-started-quickly/search-book)、[本地书籍](https://gedoor.github.io/docs/get-started-quickly/add-book)。

下表将参考行为与本轮验证范围分开。代码从 ios/ 起算，省略 .swift 后缀。测试名称可在 Stage E 的 swift-test.log 或模拟器日志中逐项检索。所有本地样例均为生成数据。

| 参考行为 | iOS 现状和问题 | 主要代码 | 验收用例与结果 |
| --- | --- | --- | --- |
| 1 书源文件、链接、分组、启停、检测与更新 | 部分支持。导入保留未知字段，登录、复杂脚本检测仍依赖具体来源 | App/SourceManagerView、SourceCheckView、SourceCore/SourceManagement | OriginalSourceImportTests、ManagedSourcesTests，复查禁用源与订阅并发回滚 |
| 2 多源逐步返回、精准、范围、排序、取消 | 部分支持。新查询失效旧请求，按实际书源集合求范围。逐源权限仍独立 | App/BookSearchView、BookSearchCore/SearchGrouping | SearchTests、SourceManagementTests，慢源与搜索返回位置仍需交互验证 |
| 3 书籍详情、来源、封面和分组 | 部分支持。分组和入架一次写入，已有书校验分组冲突。跨域封面需授权 | App/BookDetailView、BookGroupingView、ReaderUIComponents | BookShelfTests、ReadingJourneyTests，跨域图床及完整页面交互待验 |
| 4 目录下一页、多地址、避免循环 | 部分支持。限制章节与页数，超限报错，按稳定 URL 定位 | BookSearchCore/BookDetail、App/ChapterReaderView | SourceChainTests、OfflineBatchTests，一万章样例及翻页链 |
| 5 正文分页、章节衔接和规则 | 部分支持。CSS、XPath、JSONPath、正则、脚本各有边界。文件书下载链接和更新前脚本不能等同普通章节 | ContentCore/ChapterContent、RuleEngine、BookSearchCore | SourceChainTests 的 JSON、POST、DOM、脚本、分页和显式页列表，StageBTests 的受限 XPath/JSONPath |
| 6 同书换源、章节位置延续 | 部分支持。作者缺失需确认，重名不盲猜。换源保留原书及下载 | BookSearchCore/SearchGrouping、ContentCore/ParagraphAnchor、StorageCore/SQLiteSourceStore | GroupingSwitchTests、SwitchBookTests、ReadingJourneyTests，检查唯一段落和重复回退 |
| 7 下载、失败重试和恢复 | 部分支持。范围、整本、分组、当前章与额度等待。iOS 不保证后台持续 | OfflineCore/OfflineBatchRunner、App/BatchDownloadActivity | OfflineBatchTests、ReaderNavigationTests，断网、挂起、重启、冲突 |
| 8 断网阅读和清缓存 | 已实现待验证。明确下载的正文独立于临时缓存 | StorageCore/SQLiteSourceStore、App/StorageManagementView | ReadingJourneyTests.testImportThroughOfflineReopen、testOfflinePagingAndRestoration |
| 9 本地 TXT、EPUB | 部分支持。新增 UTF-32 与分节目录，原版资源隔离。复杂脚注、图文混排和表格待验 | LocalBookCore/TXTImporter、EPUBImporter | TXTTests、EPUBTests，编码截断、目录锚点、插图、原书与级联清理 |
| 10 书架、分组、历史、书签 | 部分支持。保留旧位置和累计时长，日统计从实际活动开始 | SigmaCore/ReadingState、ReaderActivity、App/ReadingStatisticsView | BookShelfTests、ReadingStateTests、ReaderActivityTests，旧库模拟迁移和历史保留 |
| 11 净化与替换 | 部分支持。独立正文编辑及作用域规则，简繁转换。未实现自动语言翻译 | ContentCore、App/ReaderLayoutSettingsContent | CleanupPagingReviewTests，启停、作用域和分页合并后替换 |
| 12 系统语音和第三方朗读 | 平台差异。AVSpeechSynthesizer、HTTPS 引擎和本地管理。Android 系统插件不能直接运行 | App/SpeechReaderView、HTTPSpeechView、AudioCore/HTTPSpeechPlan | AudioTests、ReaderActivityClockTests，音色、打断、实际播放及自动跨章待验 |
| 13 发现、RSS 内容与规则订阅 | 部分支持。共享入口，缓存、收藏与源订阅分别存储 | App/ExploreView、FeedReaderView、RuleSubscriptionView | FeedTests、DiscoverSubscriptionNavigationTests、ManagedSourcesTests，联网与登录待验 |
| 14 备份恢复、同步 | 部分支持。v2 带真实活动，v1 补缺失位置记录。WebDAV 服务需另验 | StorageCore/SQLiteSourceStore、BackupCore | ReaderActivityTests、BackupTests，旧版、空备份、冲突与失败 |
| 15 导出本地书、正文与设置 | 部分支持。原文件与重建 EPUB 分开，正文为空不导出，TTS 只导出所选 | LocalBookCore/EPUBExporter、AudioCore/HTTPSpeechPlan、StorageCore | EPUBTests.testReconstructedEPUBRoundTrip、ReaderTextToolsTests.testExportRequiresTextAndRespectsLimit、AudioTests |

Android 专有 Java、WebView 和脚本网络接口按签名逐项验证。iOS 使用受限脚本运行时、DOM 与显式授权的同源请求。静态清单含 157 个条目，其中 69 个只核对名称，报告标记为等价测试的条目为 0。按站点运行跨页与登录用例后才能扩大兼容结论。

### 7.2 已核实的 iOS 参考

| 项目或产品 | 可借鉴的已核实能力 | 使用边界 |
| --- | --- | --- |
| 小浣熊阅读 `Aminark/legado-ios` | Swift/SwiftUI 实现、书源导入搜索、离线与 TXT/EPUB、RSS、统计、备份；公开版本有未签名 IPA | 可参考真实代码与测试组织；项目自己的支持声明不等于本项目已验证兼容，也不是所有脚本与登录能力的证明 |
| Reeden | 官方文档有主题/配色/排版/字体、正文/标题/页面/页眉/页脚、作用范围和实时调节 | 适合作为本地阅读排版与设置层级参考，不复制专有界面资产或把其完整功能算作本轮完成 |
| Readest | 官方 iOS 说明包括本地书籍、阅读定制、选择与笔记、统计及跨设备能力 | 适合参考本地内容模型与阅读体验；不能作为 Legado 书源兼容的证明 |

用户此前称呼为 **iEDEN**，本次口述出现 iEDN/IEDN。当前工作区没有这 20 张原图，按文字和第 2 节映射继续实现。Reeden 仅作独立参考。**这不等于已经确认用户所说 iEDEN 就是 Reeden。** 产品身份暂不做武断归一，也不阻塞当前仓库的缺陷修复。

Reeden 官方可核查的翻页类型不等于本轮新增效果清单。圆形水纹、直线水纹和碎片按用户本次要求设计，不应对外表述为某产品现成功能的完整移植。

## 8. 测试记录与证据要求

### 8.1 当前状态

| 项目 | 本文创建时状态 | 证据与限制 |
| --- | --- | --- |
| Swift tree-sitter 语法检查 | 通过 | 本轮修改 Swift 文件已解析，无语法树错误；不是 Swift 编译器类型检查 |
| `native-ui-audit.py` | 通过 | 仓库原生界面静态约束检查；不能证明所有菜单实际可点或动画流畅 |
| `git diff --check` | 通过 | 修改内容无差异格式错误；文档最终仍需检查 |
| Swift Package 单元测试 | 待运行 | 当前本地环境无 Swift/Xcode；新增测试不得标为已执行 |
| Xcode 模拟器构建 | 待运行 | 需 Stage E macOS runner |
| iPhone/iPad UI 测试 | 待运行 | 需原生测试目标，保留 xcresult 与截图 |
| ARM64 Release 构建 | 待运行 | 需 `build_device=true`，验证设备架构与包内容 |
| 新翻页真机表现 | 待运行 | 静态快照与构建均不能代替性能和交互确认 |
| 真实书源/RSS 全流程 | 尚未实测 | 本轮生成的测试源是本地 fixture，不能写成真实平台已兼容 |
| 真机签名安装和升级 | 待运行 | 开发 IPA 为未签名产物；尚无实际安装证据 |
| IPA 生成、下载与验证 | 待运行 | 第 13 节填写真实产物信息后才能交付对应链接 |

### 8.2 本轮新增与扩展的回归

| 测试文件 | 覆盖内容 |
| --- | --- |
| `Tests/StorageCoreTests/ReaderActivityTests.swift` | 跨午夜不丢秒、不重复；阅读听书独立持久化；书架删除后保留统计；趋势零值与连续天数；旧位置迁移；v1 在空库与已有统计设备上导入；真实日期及格式版本行校验；v2 空备份替换；备份预览后发生新阅读应拒绝过期覆盖 |
| `Tests/StorageCoreTests/ReadingStateTests.swift` | 单书新翻页方式可保存与读取，旧偏好兼容 |
| `Tests/TypographyCoreTests/PreferencesTests.swift` | 新枚举值与偏好解析持久化，旧模式不改名 |
| `UITests/ReaderNavigationTests.swift` | 连续滚动复制、分页复制；设置逐级返回；目录跳转；圆形水纹快速操作及重启后位置；原有导航与旋转回归 |
| `UITests/DiscoverSubscriptionNavigationTests.swift` | 发现/订阅独立筛选；发现分类反复进入返回；缓存订阅文章打开及回到分类 |

`ReaderSimulatorLibrary.swift` 新增发现/订阅 fixture 仅在 DEBUG 模拟器及专用环境变量 `READER_UI_TEST_DISCOVERY=1` 下启用，并使用独立准备流程。数据为专门生成的源、分类和缓存文章，不借用真实小说或外部网络状态。测试不得关闭源授权，也不得通过放宽生产传输规则让 fixture 成功。

## 9. 手动 Stage E、ARM64 与 IPA 验收

当前工作流为任务分支开放手动 Stage E 及设备构建，普通推送不触发整套流水线。Intel 重试分支的工程生成条件也需与任务分支白名单保持同步，本轮已同步调整该条件。

复验时遵循以下步骤，实际执行情况见第 13 节。

1. 记录当前候选提交，确认 `project.yml` 为 rc.13、Build 37，Bundle ID 未更改；不回写旧版本历史和标签。
2. 使用任务分支手动触发 `ios-ci.yml`，`stage=E`、`build_device=true`。
3. 查看 runner 的实际 Xcode 与 SDK。当前工程的 Liquid Glass 分支要求对应 SDK，检查门槛为 Xcode 26+/iOS 26 SDK；部署最低版本继续由项目配置控制。
4. 核查静态界面审计、桥接约束报告、Swift 单元测试、XcodeGen、Debug 模拟器构建、Release ARM64 设备构建均有真实结果。
5. 构建 UI 测试目标并在 iPhone、iPad 模拟器运行既有 smoke 脚本。当前脚本测试整个导航测试 scheme，新增文件应被纳入；不能只跑旧四标签用例。
6. 下载并查看截图、日志与 xcresult。若失败，区分编译错误、测试失败和 runner 资源错误；只修复具体原因后重跑必要步骤。
7. Stage E 设备包成功后检查 `Payload/*.app`、主可执行文件的 ARM64、版本/Build、图标与资源，再验证 IPA ZIP 完整性及 SHA-256。
8. 交付实际 `.ipa`，并附构建信息与校验。GitHub artifact 的外层 ZIP 是下载容器，需让用户能得到里面的 IPA，不能以 `.app.zip` 冒充可签名 IPA。

等价的手动命令为：

```bash
gh workflow run ios-ci.yml \
  --ref codex/ios-reader-experience-20261225 \
  -f stage=E \
  -f build_device=true
```

预期开发产物命名为 `Reader-iOS-dev-<实际提交前 12 位>-unsigned.ipa`，配套 `SHA256SUMS.txt` 和 `BUILD-INFO.txt`。构建器 `.app` 压缩包可以作为诊断产物，不能替代用户要求的 IPA。用仓库的 `scripts/verify-ipa.py` 对生成包核对当前渠道和 Build，不使用旧 RC.12 的硬编码参数。

Stage F 与旧 RC.12 发布逻辑不属于本轮默认执行范围。不要为了获得文件而创建错误版本标签、发布历史版本，或跳过 Stage E 的失败结果。

## 10. 原生与真机回归清单

表内每项需要记录设备、系统、场景、结果和证据。没有截图、日志或可重复操作记录的项保持“待验”。对于网络源，记录源名称或匿名 ID、规则版本和具体失败位置；避免把 Cookie、令牌或个人资料写入日志。

| 编号 | 操作与环境 | 通过条件 |
| --- | --- | --- |
| V01 | iPhone 小屏/大屏、iPad；竖屏与横屏；浅色与深色 | 标题和内容底色统一；原生玻璃不盖住正文；安全区、底栏和键盘不遮关键内容 |
| V02 | 正常字号与辅助功能大字号，减少透明度与减弱动态 | 行内容不裁切；选中状态可辨认；菜单可操作；减弱动态时不强制播放新效果 |
| V03 | 书架选择分组，新建分组，修改已阅读书籍分组 | 分类菜单仅筛选；管理入口有效；书籍进度、书签、缓存不变 |
| V04 | 连续搜索两个关键词，中途停止、返回、重新搜索 | 旧请求不覆盖新结果；顶部进度正确；已获得结果保留；失败源可重试 |
| V05 | 在线详情到分组、目录、换源；选择新源再阅读 | 作者/来源/目录顺序一致；操作确实生效；阅读位置和书籍身份合理保持 |
| V06 | 长目录从顶部、中部、底部排序和跳转 | 顶、底、当前章均可达，正逆序一致；书签和目录背景不割裂 |
| V07 | 连续滚动中长按选词，扩大选区，复制，收起菜单 | 剪贴板文字正确；阅读器不退出；选区不会被滚动进度报告清除；位置可继续阅读 |
| V08 | 分页模式重复选择与复制，包括不同字体和多段 | TextKit 选择层稳定；复制不崩溃、不跳回书架、不丢当前页 |
| V09 | 逐级打开阅读设置、字体、样式库、背景和页眉字段，再返回 | 每次只返回一层；明确关闭才退出设置；原正文位置保留 |
| V10 | 调整字号、行距、段距、字距、左右上下边距及六个页眉页脚字段 | 预览与真实正文一致；数值与单位不重复；不同尺寸不重叠或裁切 |
| V11 | 圆纹、直纹、碎片、渐隐和旧模式，前后翻、快速连点、拖动、跨章 | 页面与动画对应；无双重跳页、黑帧或残影；最后落点正确，重启恢复同一位置 |
| V12 | 动画中旋转、打开设置、后台再前台；启用减弱动态 | 旧快照被正确丢弃，无刷新线程残留；位置正确；减弱动态直接切页 |
| V13 | 拖动进度条正常松手、被中断取消，以及 VoiceOver 调节 | 正常动作只提交一次；取消恢复原值，不意外跳页；触摸区域易用 |
| V14 | 阅读 20 秒、开菜单等待、回正文、后台、切书 | 只计实际正文前台时间；菜单和后台不增加；离开前已计整秒保存，无固定五秒倍数误差 |
| V15 | 系统朗读开始、暂停、继续、停止；HTTP 下载等待后播放；拔耳机或中断 | 只计实际播放；等待与暂停不计；阅读和听书不重复；停止和错误可理解 |
| V16 | 跨本地午夜、零记录日、昨天读今天未读、删除书籍 | 日期分配与连续天数正确；图表有零值；累计和历史不因删除书架条目消失 |
| V17 | 新 v2 备份恢复；旧 v1 导入；旧 readingPosition 导入；空备份；预览后新增阅读 | 新统计可恢复；旧格式不清空现有统计；旧累计历史可见；过期预览不能覆盖新记录 |
| V18 | 发现来源进入分类，立即返回再进入；慢加载时换模式 | 无无限加载占位；取消和重试有效；两个模式的过滤状态独立保留 |
| V19 | 订阅已有缓存、动态分类、列表摘要、全文规则、失效源、登录要求 | 缓存直接可读；全文有真正动作；失败给出有效原因；权限边界没有放宽 |
| V20 | TXT 目录规则/字典规则多选、更多、单行删除、底部删除 | 操作可点，弹出位置跟随触发按钮，删除对象正确，取消不更改选择之外的数据 |
| V21 | 外部服务授权子页往返，启动失败，再离开设置 | 选择不因子页推入丢失；失败有提示；真正离开按原逻辑停服务 |
| V22 | 导入 TXT/EPUB，导出，清缓存、临时项目，回到阅读 | 导出能打开；清理目标准确；原书和离线内容不会被误删 |
| V23 | 更换七个备用应用图标，重启；查看关于及项目链接 | 系统图标切换正确；显示 rc.13 Build 37；不存在任意照片切换的虚假承诺 |
| V24 | 旧安装升级到此开发包，已有书架/源/进度/主题/书签 | 数据完整，旧翻页值继续有效；旧订阅首页能打开合并后的正确模式 |

## 11. 尚未宣称完成的事项

- 至少五个获授权的真实书源的完整搜索、目录、正文、换源、下载、离线和恢复链路。本轮没有把生成的模拟器 fixture 当作真实平台测试。
- 所有 Android 阅读规则、复杂 JavaScript、登录或验证页面的完全兼容。遇到超出支持能力的规则，应给出可诊断结果，不静默空白，也不关闭授权限制。
- 用户所指 iEDEN 的身份确认及与该软件的完整功能逐项对应。Reeden 已作为可核查参考，不等同身份确认。
- 下载引擎全面重构、所有目录分页、断点续传和任意源的整本导出。本轮修复入口不等于完成全部下载能力。
- 完整高级本地排版：任意字体字重与可变字体、所有全局/单书/主题作用域、复杂 EPUB 样式、脚注、表格、竖排/双栏和完整本地格式矩阵。
- 自动翻译服务、可搜索的全部高级设置、任意日期统计导出或跨设备统计合并。
- 任意图片直接设为系统应用图标。当前只能切换包内图标；真正新增图标需要新包。
- 真机图形性能、签名安装、覆盖升级和真实设备断网恢复。必须等对应证据，不用构建配置或源代码推断已通过。

## 12. 后续开发顺序与完成标准

### 阶段 A：完成本轮候选的原生闭环

先完成 Stage E、ARM64 和第 10 节关键回归。优先关闭编译错误、选词复制、返回、发现分类/订阅、数据保存和旧数据迁移问题，再调整视觉细节。交付与实际提交对应的 rc.13 Build 37 开发 IPA、校验和测试记录。若仍有失败，发布记录应逐项说明，不能用“全面优化完成”掩盖未通过项。

### 阶段 B：逐项补齐完整小说流程

以固定 Android 基线建立逐功能和逐规则样例表，至少覆盖普通文本源、目录分页源、需要合法登录的源、带插图源、仅发现或仅搜索能力源。每个源都执行“导入 → 搜索 → 详情 → 全目录 → 正文 → 换源 → 下载 → 断网 → 重启继续阅读”，记录成功、明确不支持或错误原因。

重点补齐目录完整性、下载任务状态、失败重试、章节缓存与离线恢复、换源章节匹配和进度延续。具体源有具体限制时准确说明，不用示例数据替代空结果，不把失败页当成正文保存。对无法支持的脚本能力提供可读诊断和能力说明，保持权限边界。

完成标准是整个链路有测试数据与真机结果，且原有书架、进度、书签、规则和备份无回归。页面有下载按钮、任务数量增长或生成一个空文件均不算完成。

### 阶段 C：本地阅读体验融合

在小说主链路稳定后，以用户展示的本地阅读习惯补齐 TXT 与 EPUB 体验：编码与目录识别、元数据和封面、字体导入、单书与全局样式、段落排版、页眉页脚、章节插图、图文混排、选择复制、正文搜索、书签与笔记。对复杂 EPUB 保留内容语义，不能用简单纯文本化牺牲脚注、图片和结构来冒充格式支持。

先用一个共享排版模型让预览、正文和导出相关显示一致，再增加高级参数。每增加一种效果或格式，都验收返回路径、位置恢复、长书性能、横屏和辅助功能；不重新堆叠多种互不一致的设置面板。

### 阶段 D：统计与整理能力完善

在真实计时和备份稳定后，再考虑日期筛选、热力图、导出、阅读目标提醒及跨设备合并。优先保住数据语义：实际阅读与听书分开，历史来源清楚，导入不虚构精确日期，合并不重复计数。

## 13. 接手与最终交付记录

接手者先读取本文件及仓库最新开发规则，检查本分支的现有差异，不重新从旧 RC 分支实施同一改动。本轮拟以 `codex/ios-legado-completion` 为 PR base 单独评审这次增量，既有 PR #2 尚未合并，不重复纳入此前整批差异；主线 `legado-E-iOS` 保留。实际 PR 链接与提交待负责人补充。新增代码文件包括：

```text
ios/App/BookGroupingView.swift
ios/App/DiscoverSubscriptionHub.swift
ios/App/ReaderCompactSlider.swift
ios/App/ReaderLayoutSettingsContent.swift
ios/App/ReaderPageTurnSurface.swift
ios/App/ReadingStatisticsView.swift
ios/Sources/SigmaCore/ReaderActivity.swift
ios/Tests/StorageCoreTests/ReaderActivityTests.swift
ios/UITests/DiscoverSubscriptionNavigationTests.swift
```

其余修改分布在本文件各需求行列出的既有页面、存储模型、备份格式、偏好测试、原生审计、IPA 验证脚本、`project.yml` 和手动工作流。最终以提交差异为准，不能只交接新文件而遗漏旧文件中的修复。

以下字段由完成构建与交付的负责人填入真实结果：

| 字段 | 当前值 |
| --- | --- |
| 候选代码提交 SHA | `a345254c0266806389a1cd08efe951d48ad75f94` |
| 草稿 PR | [#3：iOS rc.13 阅读交互与统计](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/pull/3)，以 `codex/ios-legado-completion` 为 base，仅审阅本轮差异 |
| Stage E 运行 URL / Run ID | 未启动；新代码与文档提交查询均无工作流运行，见下方具体阻塞 |
| Swift 单元测试结果 | 待运行 |
| iPhone UI 测试与设备信息 | 待运行 |
| iPad UI 测试与设备信息 | 待运行 |
| ARM64 构建与包验证 | 待运行 |
| 开发 IPA 实际文件名和下载链接 | 尚未生成，不能用 rc.12 旧包代替 |
| IPA SHA-256 | 待生成 |
| 包内版本/Build 核对 | 目标 rc.13 / 37，待验证产物 |
| 真机签名安装、升级与核心回归 | 待运行 |
| 真实书源和订阅验收清单 | 待补 |
| 本轮剩余问题与证据链接 | 依据实际回归补充，不以空表表示全部通过 |

### 13.1 当前构建阻塞与继续方式

GitHub 连接已成功创建分支、上传 46 个代码文件及本文、创建草稿 PR #3。该连接当前可用工具没有 `workflow_dispatch` 启动接口；本机没有已登录的 GitHub CLI 或 Xcode。因此转到 GitHub 的手动工作流页面继续。

云浏览器显示 GitHub 登录页，本轮未提供可用的 ChatGPT Passwords 工具，无法自动完成密码登录。没有尝试读取凭据、改变发布门禁或用推送触发器替代已经约定的手动验证。需要在已打开的云浏览器完成 GitHub 登录后继续。

启动参数已准备好：

| 项目 | 值 |
| --- | --- |
| 工作流 | [iOS CI](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/workflows/ios-ci.yml) |
| Branch | `codex/ios-reader-experience-20261225` |
| Stage | `E` |
| build_device | `true` |
| 代码基线 | `a345254c0266806389a1cd08efe951d48ad75f94`；之后的文档提交不改变代码 |
| 期望产物 | 当前提交的 ARM64 开发 IPA、Swift/模拟器测试日志及截图 |

继续工作时先读取 PR #3 最新 HEAD，再手动启动上述构建；根据失败日志修复和复验，取得真实产物后填写上表。不要重新实施本轮已经提交的修复，不要把“存在工作流配置”写成“已运行成功”。

## 14. 可核查资料

以下采用正式 URL，便于接手者复查；它们提供功能或平台依据，不代替本分支运行证据。

- 当前 Android 语义基线：[CCSSNE/legado 固定快照](https://github.com/CCSSNE/legado/tree/aa8819f383933923c4355801420e531aa80482f5)。
- Android 阅读官方：[添加书籍](https://gedoor.github.io/docs/get-started-quickly/add-book)、[添加书源](https://gedoor.github.io/docs/get-started-quickly/add-sources)、[搜索书籍](https://gedoor.github.io/docs/get-started-quickly/search-book)。
- 原项目公开入口：[gedoor/legado](https://github.com/gedoor/legado)。当前公开入口的内容变化不应导致本仓库静默切换固定语义基线。
- 补充核查源码：[LegadoTeam/legado 固定快照](https://github.com/LegadoTeam/legado/tree/7eefb136ea53ed39d16b45e8faed6a63afa9b962)，其中应用帮助、规则帮助、`ReadRecord`、`RssSource` 用于核对阅读记录和订阅语义；这是社区参考，不替换本项目基线。
- iOS 书源参考：[Aminark/legado-ios](https://github.com/Aminark/legado-ios)、[公开构建产物](https://github.com/Aminark/legado-ios/releases)。
- Reeden：[官网](https://reeden.app/)、[主题与排版](https://docs.reeden.app/layout_theme)、[阅读排版](https://docs.reeden.app/reading_layout)、[官方下载](https://reeden.app/download)、[App Store 页面](https://apps.apple.com/us/app/reeden-reader-epub-ebook/id6727013910)。
- Readest：[官方 iOS 介绍](https://readest.com/zh/download/ios)。
- Apple：[Liquid Glass 概览](https://developer.apple.com/documentation/technologyoverviews/liquid-glass)、[WWDC 原生界面材料](https://developer.apple.com/videos/play/wwdc2025/323/)。
- Apple：[备用图标 API](https://developer.apple.com/documentation/uikit/uiapplication/setalternateiconname(_:completionhandler:))、[备用图标支持状态](https://developer.apple.com/documentation/uikit/uiapplication/supportsalternateicons)。

