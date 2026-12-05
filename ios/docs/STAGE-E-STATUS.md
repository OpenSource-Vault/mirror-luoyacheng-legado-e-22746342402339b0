# E 阶段 · 高级功能与平台集成

开发已启动，非完整验收。上游 AutoTaskScheduler.kt 使用 Android JobScheduler，iOS 前台任务为当前受限替代。

| ID | 模块 | 状态 |
|---|---|---|
| E01 | 定时任务 | 前台书源/RSS 任务候选，持久化、补跑、日志、去重；待 CI、真机和后台调度 |
| E02 | Web/MCP | 待实现认证、只读契约、显式授权、限流 |
| E03 | 平台集成 | 待实现 ReaderProvider 等效接口、URL Scheme、快捷指令 |
| E04 | 备份同步 | 已有逻辑备份与 WebDAV 基础；待加密、迁移、任务数据及真机 |
| E05 | 设置与诊断 | 已有基础；待逐项完善 |

B/C/D 剩余功能不豁免；全部验收后才允许正式发行。仅集中开发及统一 CI，不发 IPA。


按用户最新要求，开发顺序从 D 转至 E；D 剩余差异保留为跨阶段发行阻塞。D02 音频接入锁屏 Now Playing 元数据、播放/暂停/15秒跳转/进度遥控；真机后台未验收。D05/E01 新建可持久化前台定时任务，支持书源/RSS 订阅，每1/6/24/168小时、每轮最多3项，默认禁用且启用需确认；仅新增缺失来源、不覆盖本地配置、无脚本；重启保留尝试时间、到期补跑、取消/停用及防旧完成覆盖；iOS挂起时不保证运行。新增调度单测。CI #74 单测已通过，双架构仍待最终结果；E 新批统一 CI。未实现完整流媒体、跨域漫画、复杂 TTS/后台、替换规则自动更新、原版 JS 任务及系统后台调度，保留验收门槛。


E02 本机 loopback 127.0.0.1:18765 只读 HTTP/JSON-RPC MCP（临时随机 Bearer、限制4连接/16KiB/5秒、拒绝 Origin，离开页面/后台关闭，仅聚合计数，未验真机客户端）；E03 URL Scheme 白名单四栏导航与打开书架 AppIntent；E04 AES-256-GCM 加密备份（600000轮 PBKDF2-HMAC-SHA256、随机盐/nonce、密码不保存、完整性检查、WebDAV 密文回读）及测试；E05 自动任务总暂停、兼容页说明；D01 手工授权匿名图片 CDN、3072像素缩略图、无跨域凭据、保留大小限制。CI #74 已通过；#75 单测通过、构建尚待最终；本批统一 CI。未实现 HLS/流媒体、后台系统调度、完整原版 Web/MCP 与 ReaderProvider、全量迁移/设置同步及真机；不得标记全量完成。


CI #75/#76 已完整成功（模拟器与 ARM64）。本轮 E01 共享前台/后台任务执行器，加入 SwiftUI BGAppRefreshTask、系统授权开关（默认关闭）、最近到期计算和前后台互斥、每次后台最多1项；iOS 调度非精确闹钟，仍须真机。E04 WebDAV PROPFIND Depth:1 目录备份列表（同源直接子文件，拒绝跨域、XML DTD、非备份后缀，选择后手动下载预览）。对照上游 AutoTaskSchedulePolicy.kt、AppWebDav.kt、ReaderProviderRoutes.kt、McpToolServer.kt：原版 Cron、脚本任务、按书同步、远程书籍、Web/MCP 写操作与调试、ReaderProvider 16 条路径尚未全等效。B/C/D/E 所有未验收项继续阻塞 F，用户明确要求等效验收后再进 F。此批统一 CI，不发行。


CI #77 失败于 BackupTests.testDAVDirectoryListing（WebDAVDirectory 初始化 invalid）；Foundation URL.path 可能去掉末尾斜杠，改用 URLComponents.percentEncodedPath 判断。B03 对照 JsExtensions.kt 加入本地 hex ZIP getZipByteArrayContent（只读单条、CRC、64KiB、拒绝路径穿越；网络 ZIP/RAR/7z 仍待）。C05 EPUB2/3 目录多锚点映射，支持同一 spine 文档顶层锚点分章节，分配各段图片，保留前置文本；嵌套锚点与完整样式仍待。D02/D03 对照 BookContent.kt，支持静态 subContent 内联歌词/弹幕或同源 HTTPS 文本副文，256KiB；失败不阻断音视频，取消停止；音频 LRC、视频已有 JSON/VTT/SRT 格式，未兼容所有弹幕协议。新增回归测试，本批统一 CI，F 仍锁定。保留全部 B/C/D/E 真实差分与设备验收。


本轮用户要求集中开发、不主动 CI。B02 增加 JSONPath 分组括号及一元否定，沿用预算和全分支预检；C05 加入明确授权的 HTTPS TXT/EPUB 文件下载及现有预览确认、原文件保存通路（非完整 file 类型书源）；D02 在线 TTS 增加结构化 POST 表单/JSON、可选 speakSpeed 参数；E01 移植上游 CronSchedule.kt 五字段数字语法及 DOM/DOW 语义、八年搜索/时区、前后台共用调度；E02 按上游 MCP 增加 list_sources/get_source，仅本次明确选择的书源定义可读，默认统计，保留临时令牌和回环限制。新增回归测试，未执行。上次 CI #78 单测已通过、App 构建待确认；不修改 .github/ios-ci-request。尚未实现完整 Rhino/Android API、实际书源差分、EPUB CSS/字体、网络 WebView、HLS、完整评论及认证 TTS、原版 Provider 写接口及多设备同步；未验收的 B/C/D/E 不标完成，F 保持锁定。
