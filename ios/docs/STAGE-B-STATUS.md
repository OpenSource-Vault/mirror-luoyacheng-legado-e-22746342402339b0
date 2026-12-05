# 阶段 B · 迭代状态

本次交付是阶段 B 的第一批集中实现，不是 B 完整验收。现有 RC.1 发行未改变。

| ID | 本轮实现 | 尚需 |
|---|---|---|
| B01 | 网络 HTTPS JSON 下载、预览、冲突选择、原有事务导入 | JS 源格式、二维码、外部分享、字段行为 |
| B02 | 同模式、有限分支 CSS/JSONPath 组合，保持静态安全校验 | 原版完整规则、节点上下文、XPath/Regex 线上隔离 |
| B03 | 显式授权整段 JS 计算搜索 URL，使用既有 SourceScriptSession | 脚本字段、mainJs、jsLib、动态分类进阶、Java 桥完整契约 |
| B04 | 网络导入限定 HTTPS、同源重定向、无 Cookie | 书源登录会话和真实搜索联动、授权跨域及代理 |
| B05 | 精确匹配、可选 JS URL；旧搜索去重与并发保留 | 原版搜索差分及换源端到端 |
| B06 | 静态目录分页（最多 8 页、5000 条，跨域/循环拒绝）、去重、倒序和索引；授权离线动态分类 | 动态发现网络脚本及动态详情/目录、更多规则 |
| B07 | 统计、反选、行滑动启停、网络导入入口、检测支持 JS 搜索地址 | 检测正文、错误分组、完整编辑调试 |
| B08 | 来源管理、搜索和发现选择/结果部分界面优化 | 全站统一风格、四栏及发现重构、iPad 真机 |

新增自动化测试覆盖 JS 授权、动态发现、规则组合、跨域拒绝、目录分页、倒序、循环；尚未执行 Swift/Xcode 全量测试。B 未达到完整验收标准，不触发 CI、不发行；后续同阶段集中完善后统一验收。

第二批：新增共享 OnlineRuleSession，允许用户显式授权整段 JS 搜索列表/字段、详情、目录、正文及分页链接；保留同步静态入口、付费章节拒绝、同源授权、配额与取消。详情/正文每次请求可分别授权，不自动运行；缓存读取不执行脚本。mainJs、jsLib、混合语法、登录和网络桥仍未完全接通。修复书源管理统计插值。尚未进行真实 Swift/Xcode 验收。

同一批新增：相册 QR 普通 JSON/HTTPS URL 识别并预览、手动确认导入；未实现实时摄像头与原版专有分享口令。书源列表按首要分组折叠（保留所有原始组标签），标题计数，选中集合随记录更新。补搜索→详情→多页目录与授权 JS 正文、付费标记回归测试，均未执行。


第三批：显式登录授权接入搜索、发现、详情、目录、正文、检测；RootView 共用既有 LoginRegistry；空会话拒绝、同源检查、与退出/保存操作串行；登录正文不复用/写入匿名缓存。现有登录客户端 256KiB 上限仍保留。内联 jsLib 接入三种脚本入口，保留独立 fresh runtime，拒绝远程 URL/map 和 mainJs，不声称上游共享 scope 完整兼容。新增相应测试，未执行。后续独立 mainJs 函数派发、远程库、脚本网络接口、动态登录、规则语义及完整 UI 仍待完成。


第四批：独立 MainSourceEngine，支持小说 JS 配置离线提取、保留 mainJs/默认停用、手动 .js 文件或粘贴预览导入；search/explore/getBookInfo/getChapters/getContent 接入搜索、发现、详情目录、正文及检测。独立授权的匿名同源 ScriptNetworkCore 接入，最多6次请求/函数、15秒脚本预算，拒绝登录会话混用，POST 仅在已有授权入口可用；HEAD 当前页面 transport 不支持。现仅小说、普通 URL 分类/章节、基本返回字段，未完整兼容变量写回、远程 jsLib、动态独立分类、登录/事件/批量/段评及媒体/file 源。测试已新增，未执行。B 仍未达到验收，不触发 CI。


第五批：线上 XPath 有界子集（单次前导 descendant、子节点、简单属性相等/索引、text()/属性输出）、JSONPath 负索引/切片/有限索引联合/简单引号键、纯字面量 regex 与替换规则。一般正则、XPath 任意函数及轴、混合模式仍拒绝。独立 mainJs 支持显式网络授权的单一同源远程 jsLib URL/map，匿名下载、128KiB 及总脚本预算，暂不支持多个远程库/跨域/持久共享；普通规则源外部库仍待联动。JS 导入新增 HTTPS 源码下载（不执行），另行确认解析。新增离线 fixtures，未运行全量 CI。

同批：书源检测新增可选首个未标付费/卷名章节的正文探测；普通规则仅首个响应解析，独立 JS 执行 getContent，不写缓存；区分正文通过、失败、无可读章节。书源管理新增独立 JS 筛选、类型/发现标识、滑动编辑。异常分类持久化、批量检测及完整字段编辑仍待开发。


第六批：书源检测支持用户明确选择最多12条顺序检测、取消保留已完成结果；本地保存最近500个源定义指纹对应的阶段和时间，编辑定义后不沿用旧结果；管理页按抓取/目录/正文异常等筛选，展示最近检测时间。新增分组字段编辑、原始未知字段及复杂 JSON 保留，仍保留完整 JSON 编辑；常见规则组并非穷尽上游字段语义。脚本变量 opt-in 接入搜索、详情、目录、正文、发现结果；SQLite CAS 及源定义快照检查，不给检测/预览自动持久化权限。动态登录表单、共享 JS 作用域及完整 UI/规则差分仍待开发。未运行 CI。


第七批：对照上游 LoginUiV2/RowUi/BaseSource 实现静态数组及 V2 动态 rows 解析、字段校验与离线 loginUi(state)/loginAction(action,state,form) 预览；支持 text/password/label/select/toggle/button，state/error/close，识别但不保存 login 命令。仅测试数据，禁止网络/凭证存储；真实脚本登录、动态登录头、倒计时、mainJs 登录、外部库仍未完成。实时二维码扫描采用 VisionKit，用户点击识别结果后复用导入预览，增加相机权限说明，设备不支持时保留相册入口。新增登录契约测试，未执行全量 CI。

同批 UI：发现 Tab 直接进入书源分类，右上角搜索入口；只显示真实声明发现地址的已启用来源，空状态提示导入，不再把发现与搜索互相嵌套。仍需进一步适配横向分类、全站样式和真机交互。Linux 无法解析 GitHub 域名，未克隆完整工程/未执行 Swift 全量测试或 Xcode 构建。


第八批集成：普通规则源的 JS 搜索 URL、搜索字段、发现结果、详情、目录、正文及分页接入同一匿名同源网络桥与单一远程 jsLib。每个 OnlineRuleSession 缓存本次库内容、共享最多6次脚本网络请求及20秒作用域预算，拒绝并发重入；分类生成仍离线（单独授权的远程库下载除外），默认无网络授权、不混用登录 Cookie。脚本网络或变量持久化场景不读写普通正文缓存。各页面显式授权入口及 fixture 回归测试已补。高级规则、真实动态登录、分享口令、完整原版差分仍有缺口。连接器无 workflow_dispatch 启动操作；建议在 Actions 手动执行 B 集成检查，不作为通过完整验收的声明。未实际运行 CI。


B 集成 CI #47（e4ddb17）：167 项 Swift 单元测试全部通过，XcodeGen 通过；模拟器编译失败于 SourceManagerView.body 类型推断超时、SourceQRImportView.scan catch 隐式 error 遮蔽状态属性；ARM64 未执行。集中拆分管理页列表、分区及呈现修饰符为独立 some View，二维码错误改 self.error。修复提交仍需重新启动 B CI 验证，不宣称通过。


CI #48（d214d6a）：167/167 单元测试通过，XcodeGen、模拟器、ARM64 无签名编译全部成功。该提交为已验证集成基线，不代表 B 完整功能验收或真机运行。后续批次实现 SourceSharePassphrase 上游七种类型、有效期三种精度、编码和解码（固定合法替换符，不复刻 Kotlin 随机序列）；书源/订阅源口令手动解析、生成、二维码导入与 HTTPS JSON 按类型过滤；其他五类仅识别，HTTP/ZIP/专有上传服务不支持自动导入。新增原版 fixture 测试，尚未执行新提交的 CI。
本地 Swift 6.2.1/Linux 对新增纯 Swift 口令模块进行独立编译及上游七种样本、七种往返、七种非法有效期、类型筛选断言检查，均通过；非完整 Swift Package/Xcode CI。


后续 B 批次：V2 动态登录新增显式授权的同源 Cookie 登录通路、临时独立会话、POST 单独开关、每动作最多6请求/15秒、每流程20动作，字段与倒计时校验；仅在 login 命令且 Cookie 非空且无字段错误时提示用户确认，确认后复用 LoginRegistry/Keychain 持久 Cookie。登录命令不是服务端认证证明；不保存密码或 login 对象，不支持 token/header 登录、原版 getLoginInfo/putLoginInfo、自动登录检查、远程脚本库及跨域登录。支持内联 jsLib 与 mainJs 登录函数的源码尝试。新增独立登录入口并保留离线预览和手动网页登录；真实脚本登录兼容范围仍有限。待完整 CI 与真机验证。
新增两项会话回归测试覆盖非法动作/字段、倒计时、无 Cookie 禁止提交、确认前不替换现有会话（使用隔离 host fixture，不是实际网站测试）。普通规则源后续显式认证请求已接入；独立 mainJs 的后续认证脚本网络仍未接入，RSS 实际使用亦未验收。


后续 B 批次：JSONPath 在线开放单级命名递归、单个有界过滤器、简单属性/索引谓词与标量比较，语法预验收全部分支，过滤共享全局200000步预算及4MiB输出限制；顶层组合使用原 lexer，避免误拆谓词中的 &&/||。新增 BoundedRegex 安全子集：简单捕获组、ASCII类、单个有限重复（1...32）、$n 替换与首匹配；仍不支持一般不受限正则、列表捕获上下文、混合模式。Java.toURL 对照上游 JsURL 提供 host/origin/pathname/searchParams，纯解析不联网。新增回归测试，未运行完整 CI。


B UI 集成批次：发现页分类横向切换、原页书籍列表/网格、数量和显式刷新，书源管理快捷筛选/底部批量栏/单源搜索检测，个人页共享统计与分组。图书封面仅本地占位；不代表六图或原版全部功能已完成。累计分享口令、动态登录、规则扩展、UI 调整待统一 CI；真实动态认证头等兼容缺口继续保留。


## 集成基线 #49

提交 `7cd16e335bfa8563a5a779850901f0625fcf332e`，运行 47410920196：176/176 单元测试通过，XcodeGen、模拟器及 ARM64 编译成功，CI 请求文件触发有效。未发行、未真机运行，B01–B08 仍为部分兼容，未宣布功能验收完成。

后续兼容批次：上游 SharedJsScope 的 jsLib 字符串 JSON map 多依赖按声明顺序解析，最多6个、总128KiB；全部 URL 预授权同源 HTTPS 后再按序请求，拒绝重复键与非字符串项，同 URL 本次只下载一次，执行拼接保持顺序。仍非 Rhino 共享可变作用域或 CryptoJS 完整兼容，不支持自动跨域与永久库缓存。新增依赖顺序、跨域预检查、重复键、合计预算回归测试，待下次集中 CI。


B CryptoJS 兼容批次：固定上游 330e606c4d57e08adc056ff8ab7a4132c784da9a 的 cryptojs.min.js 与 MIT 许可证作为 SwiftPM 本地资源，每个 QuickJS 新上下文先加载；随机字由 Swift 系统随机数生成器提供，每次执行累计最多256KiB，不暴露文件、网络、require 或其他宿主 API。新增 java.md5Encode16、digestHex/digestBase64Str、HMacHex/HMacBase64（CryptoKit MD5/SHA1/SHA256/384/512 子集）。新增已知向量、AES、随机限额、库上下文隔离测试。并不等于原版全部 Java 对称/非对称加密对象和签名接口；未执行新 CI。


后续 B/C 批次：动态分类脚本在单独明确授权后可使用匿名同源网络 GET（6 请求、15 秒脚本预算），网络分类结果仍校验 URL；离线默认不变。UI 增加显式授权，加载分类时需另行授权。新增网络授权及拒绝跨域分类/登录混用测试；待 CI。其余 B 原版契约缺口未关闭。

B 后续：发现脚本直接使用已授予的 allowScript，不必重复传入布尔参数；动态 JSON 分类结果先去除首尾空白。新增回归 fixture。B 仍缺完整规则、Java/登录、跨域显式授权等原版差分，未验收。

换源补充：独立摘录保存原版别、摘要与位置的惰性归档，不在新版本错误标记；归档 32 版/2MiB 上限，超过则拒绝换源。尚无恢复 UI。其他 B 兼容缺口未关闭。

B 详情初始化：对照固定上游 BookInfo.kt 的 getElement(init)，支持有界单节点上下文（取首个序列化节点，静态或显式授权 JS），缺失节点拒绝；不是完整 Rhino/DOM 上下文语义。新增详情 init 和目录刷新测试。

CI 47423792249（7b6e8c7）单元测试、XcodeGen、模拟器与 ARM64 构建全部通过。后续新增显式授权的单段静态选择器→终端 <js> 变换，列表 result 为序列化节点数组；不支持任意多段混合及完整 Rhino 语义，待下一次集成 CI。

后续补充：匿名脚本网络桥兼容 ajax(url,timeout)、connect/get(url,headers,timeout) 的毫秒参数，仍受原有权限、次数与10秒上限；不扩大访问范围。完整 Java/Android 对象、动态登录、共享作用域仍未等效。

CI 47427167327（ea6a8de）：单元测试、XcodeGen、模拟器与 ARM64 构建成功。后续换源保留多分组字段，不影响原版 group 字段；未宣布 B 完整兼容。

新增有界多段选择器/JS 管线（最多8段，全部预校验，链内共用变量会话和预算；不等同原版全部语法、Rhino 持久对象或 Android API）。新增多段和非法授权测试。待集成 CI。

对照上游 JsExtensions.kt，补齐 head/post 显式 timeout 重载，保留原权限与上限。尚未实现全部 Java / Android 接口。

修复授权脚本 HEAD 请求在页面权限适配器中被错误拒绝；仍限定同源、显式脚本网络授权，POST 权限不变。新增测试。

CI 47477066007（0a2579a）全部集成步骤成功。新增可选响应级共享 QuickJS 上下文：静态匿名授权脚本之间保留库闭包、函数与全局对象，逐次刷新 host bindings/预算，异常或取消销毁上下文；网络、登录与持久变量模式保留隔离执行。不是跨请求 Rhino 全局池或 Android Java 对象等效。新增共享、隔离、异常重置回归。待集成 CI。

新增 BaseSource 独立变量 getVariable/putVariable/setVariable 与 getKey 兼容，命名变量和独立变量分离；事务回滚测试。修复静态列表规则的前缀传递。待统一 CI。

CI 47477486305（631ef75）全部成功。CI 47477978999（fc7adbd）失败，RuntimeHardeningTests.testCancellationAndRecovery 在 JS_FreeRuntime 的 gc_obj_list 断言触发 SIGABRT。撤回新共享 VM 至已通过的 fresh runtime 路径，保留变量及历史；共享 VM 缺口重新打开，不删取消测试。新增共用有界选择器、getString/getStringList/getElement/getElements 子集及合成回归。内联 jsLib 256KiB，远程库总量仍128KiB。待 CI。

CI 47478776554（d507b6e）仍在取消测试触发 JS_FreeRuntime GC 断言，说明共享 VM 回退不足以解决。改为仅用户代码阶段启用 QuickJS 中断，可信模块初始化不在中断区，进入用户执行前检查取消，退出时解除中断。保留原测试并新增多时点取消恢复。新增 source-local cache.get/put/delete（TTL 秒、null miss、CAS、配额、无跨源共享），以及显式授权纯 JS 动态头（静态计划预检、实际 transport 执行、仍限同源及允许字段；不支持认证头或动态头中的 Java/网络）。待集中 CI。

新增旧版动态 loginUi 离线渲染及 chars/default 兼容，按钮无动作按标签处理；不执行旧版任意登录动作。纯离线动态 header 可与显式授权的 Cookie 会话共同使用，仍拒绝敏感头。混合规则逐项检查取消和时限、恢复列表前缀由上层处理。CI 47479166622 已通过 Swift tests 和 XcodeGen，完整构建尚待确认。

书源管理新增全量离线兼容性检查入口：识别非受支持HTTPS标识、非文本、mainJs、登录、动态头、远程库、JS字段和已知静态规则差异；不运行JS，不联网，不输出原代码或凭证。规则预检与实际加载状态分离；新增464条/6MiB以上合成集合导入及SQLite往返回归。待集中CI。

CI 47479730616（a31a89e）：215/215 Swift tests 与 XcodeGen 成功，模拟器因 ChapterReaderView 的可选 origin 传入 String 参数失败。修正 nil 处理；在已验证的 bootstrap 中断隔离基础上重新引入可选 response-local 共享 VM（每次替换绑定与 host provider，首次库加载，取消/异常销毁；仅匿名无网络、无持久变量场景启用）。新增共享取消、库变更、host cache/变量回滚与隔离测试。未声明 Rhino 跨请求共享完全兼容；待本轮 CI。

CI 47480920210（83a084c）：218/218 tests、XcodeGen、模拟器、ARM64 全通过。新增由用户主动输入的 Bearer/X-API-Key（独立 Keychain 可选持久化、同源、禁止来源脚本读写、拒绝覆盖及CRLF，非自动脚本登录），显式登录会话复用；认证响应限额同步至512KiB。新增合成 URLProtocol 认证、隔离、删除回归。补原版 java.toNumChapter 纯工具及有限数字转换。待下一轮 CI；完整原版登录信息接口仍未等效。

CI 47482566651（dddb148）：219/220 tests，唯一失败 StageBTests.testSelectorThenScriptPipeline（Swift JS exception，未证实具体栈原因）；构建跳过。检查固定依赖发现 DispatchEventLoop 的串行队列不保证系统线程固定，新增 response-local VM 专用线程、同线程创建/运行/重绑/释放及80次跨任务压力回归；fresh 路径保持。此为针对潜在线程亲和性问题的候选修复，不宣称已验证根因。

CI 47484842885（adb5e82）：222/222 tests、XcodeGen、模拟器及 ARM64 全通过。新增正文规则审计 title/subContent/replaceRegex 和显式记录尚不支持的 webJs/sourceRegex/imageDecode/payAction/callBackJs/contentBatch，避免静态检查漏报。正文单页各字段及分页链接使用同一 response-local JS 会话，传入 page 与 nextChapterUrl。

B07 审计新增批量正文授权提示，非法 maxBatchSize 或不支持类型继续报告。未完成原版全部接口。

独立 JS 书源离线导入检查新增 maxBatchSize 与 getContentBatch 配对校验；原版动态运行时完整性仍待实测。

旧版显式脚本登录：识别脚本+旧版表单、同源临时 Cookie 流程、用户点击行按钮执行 action，新增 login() 提交；本次表单 result、临时 getLoginInfo/getLoginInfoMap（仅授权动作，不持久化）；用户确认后才保存 Cookie。旧版动态表单使用内联登录脚本、离线生成。未实现自动 loginCheckJs、密码存储、自定义认证头自动写回、自动输入回调、跨域/代理和完整 Android API。待CI及真机。

CI 47489351380（62ab434）：228/228 tests、XcodeGen、模拟器及 ARM64 全通过。B04 新增显式登录与脚本授权下的 loginCheckJs 受限响应适配（body/code/url/header/isSuccessful、返回原对象/true）；保持原响应、拒绝失败、不自动重登、不读取或传输凭证。尚无错误响应重试、自动 login()、原版完整 StrResponse API；WebView、跨域、代理未关闭。

CI 47490600626（320d6c6）：230/230、XcodeGen、模拟器、ARM64 全部成功。参考 Aminark/legado-ios 47175e18a6ae1665452b72b73a4b63155b2cbda6 的 WebKitSourceExecutor.swift 与 ContentWebViewTests.swift（GPL-3.0），采用独立 WebKit 会话、超时、导航生命周期；自主实现受限离线 DOM 渲染，明确拒绝外部资源、登录/网络桥/持久变量混用。不是完整原版联网 WebView/sourceRegex 兼容，待 CI。


CI #67（b89923b，47492384582）确认 Swift tests、XcodeGen、模拟器及 ARM64 无签名构建全部通过。C05 新增 TXT 原文件事务保存、SHA-256 校验、原样导出、备份恢复、删除级联及占用统计；旧版未保存原文件仍可重建导出。B02/C06 有界正则允许单 Unicode 字符的字母/数字类（包括中文章标题），保留单有限重复、禁止嵌套/交替的安全约束；新增备份与中文标题回归。新提交待统一 CI。文件类网络源、字体映射、重复 URL 章节身份及原版/设备差分仍未关闭，D 门槛不变。


本轮 B06/C02/C07：目录合并按完整条目定义去重（忽略排序索引与本地生成键），同 URL 不同标题/标记保留并生成确定性 SHA-256 本地键；原始 URL 保留在交换字段与脚本/网络请求中。普通唯一 URL 继续使用旧键。SQLite、书签和下载沿用本地键；批量回存对象以索引+原 URL 匹配，歧义字符串回存拒绝。增加静态/在线解析及稳定性回归。相同 URL 与相同全部元数据的条目仍按分页重叠去重；旧单键变为多条时不自动迁移歧义下载，真实源与设备需进一步验收。未关闭完整 B/C 门槛，D 锁定。
