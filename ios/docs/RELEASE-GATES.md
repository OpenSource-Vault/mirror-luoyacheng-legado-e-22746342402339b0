# 1.0 RC 发行检查

> 2026-12-24 已恢复开发。当前范围、优先级和验证证据见 [CODEX-RESUME](CODEX-RESUME.md)。下文保留历史差分，界面沿用原生导航，书源语义以 CCSSNE/legado aa8819f 为准。本轮不发行。
- 0.9.4 上次工作流失败/任务取消/日志404：必须重跑全量 Swift 测试与模拟器编译。
- 真实设备：iPhone/iPad 竖屏横屏、宽度变化、深色模式、Dynamic Type/VoiceOver、文件导入、存储清理、备份恢复及安全副本。
- 书源：静态规则及用户授权；原版复杂动态 JS、登录联动、正则替换、跨域 CDN、段评/弹幕协议均仍有限制。
- 本地阅读：EPUB 原版版式、行内图、固定版式、原文件保留未实现；TXT 编码猜测需用户预览。
- 媒体：漫画位置/高清缩放、音视频流媒体、后台/锁屏、TTS 实际设备，尚需完善；离线下载不是系统后台任务。
- WebDAV：真实服务 HEAD/GET/PUT、拒绝覆盖、失败恢复；备份未加密、不含设置及Keychain/脚本变量，96MiB文件上限。
- 发行：保留 Android main；固定依赖、许可证、设备 Release 编译、IPA 签名方式和实际安装验证。无设备验收不得称完整稳定版。

## RC.1 自动门禁
Swift 全量测试 → XcodeGen → unsigned simulator build → Release iphoneos arm64 → IPA 压缩包及 Info.plist 校验 → SHA256 → artifact → GitHub prerelease。发布 job 才有 contents:write。未签名 IPA 需自行合法签名，不等于安装成功。0.9.6 run 47356820687 在进入 RC 时仍 queued；0.9.4 failure/cancelled 日志404，不能推断原因。
发布前原子创建固定 tag 指向通过构建的 GITHUB_SHA，拒绝已存在 tag；若 tag 创建后发行 API 失败，保留 tag，不强制移动；管理员先核验 tag 指向及原构建附件，再手动完成该预发行或使用新 RC 编号。

## A 阶段起

上述 RC.1 门禁仅历史记录，已完成发行且冻结。新 ios-ci.yml 手动触发，普通 push/PR 不运行，权限只读，无 publish job，不产生 IPA。旧打包/校验脚本固定 RC.1，保留但新 workflow 不调用。后续明确版本交付时集中更新项目版本、打包/校验/发行脚本；绑定验证提交、SHA256、拒绝覆盖标签、显式发布，正式版需完整矩阵及真机验收。

## F · RC.2 候选门禁（当前）
用户授权延期原版功能至 F 后。CI #79：277/277 tests；模拟器失败、ARM64 跳过，已修复多变量 @State 声明。本批入口须同提交全量测试、XcodeGen、模拟器和 ARM64 成功，再做 IPA、SHA256、许可、证据、独立预发行。失败不打包不发行。未签名、未真机、不覆盖 RC.1，不宣称稳定或完整等效。详见 DEFERRED-PARITY 与 STAGE-F-STATUS。

## RC.3 自动候选门禁
C75 T 已通过（404项，401通过、3私有输入跳过、0失败）。RC.3 / build27 必须同提交重跑，保留失败/跳过明细，允许的三项仅为私有输入实测；双平台编译、IPA 元数据、CRC、SHA256、证据与许可成功后创建独立 prerelease，不覆盖旧标签。完整原版等效与设备签名安装门禁仍未完成，不发布稳定版。
