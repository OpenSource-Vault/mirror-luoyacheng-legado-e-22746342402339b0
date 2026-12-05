# F 阶段 · 集中验收与候选发行

CI #79（6e99e7a）277/277 Swift tests、XcodeGen 通过；模拟器因 ReaderSettingsTransferView 多变量 @State 声明失败，ARM64 跳过。本批修复，F 入口须同一提交全量 Swift、XcodeGen、模拟器和 ARM64 成功后通过；然后执行候选包校验。失败不发行。

| 项 | 状态 / 验收要求 |
|---|---|
| F01 矩阵 | 延期清单保留未关闭差异 |
| F02 回归 | 同提交全量测试与双架构，实际 CI 为准 |
| F03 安全/数据 | 固定依赖、ATS、现有边界回归；人工安全复测待验收 |
| F04 性能/无障碍 | 真机用例已列出，未实测 |
| F05 打包 | 1.0.0-rc.2 / build 26，ARM64、Info.plist、CRC、SHA256、许可及构建证据 |
| F06 候选发行 | CI 成功才创建独立预发行标签 ios-v1.0.0-rc.2，不覆盖 RC.1 |
| F07 签名与真机 | 未执行，需要合法签名及设备测试 |

## 设备验收（尚未执行）
- iPhone/iPad iOS 17+ 安装、启动、重启、竖横屏、分屏、深浅色。
- 合法书源导入、搜索→详情→目录→正文、刷新/换源、断网取消；对照原版。
- TXT/EPUB 原文件、排版、进度、书签/笔记、下载暂停恢复、存储清理。
- 漫画横纵与缩放/CDN、音频锁屏/中断、TTS、HLS/PiP、RSS/评论/订阅。
- 定时任务前后台、MCP 授权、URL Scheme、设置迁移、加密备份、WebDAV 回读与恢复。
- VoiceOver、Dynamic Type、触控/键盘、冷启动、长书翻页、内存、网络、电量。
- 记录设备/OS、提交、用例、预期和实际及脱敏证据；未实测不标通过。

候选发行不等于 F 完整验收或 Android 原版完整等效。正式稳定版须实际设备及完整差分验收；见 DEFERRED-PARITY.md。


2026-12-05：CI #80 Swift 全量 277/277、XcodeGen 成功；模拟器失败（EPUBOriginalPreviewView.swift:28 catch 隐式 error 遮蔽 State，无法给 Error 赋值 String），ARM64、打包及 publish 跳过；修复为 self.error。用户提供新的阅读 read 图标：512×512 RGBA 原图裁到主体并延展边缘，保留文字、灰色、书页和书签；独立 404×404 不透明高质量 WebP 源（Git blob da55f8083b717ebf70e310913fc9d1c65a1bd226），构建生成 1024×1024 RGB PNG，不添加白色画布或圆角遮罩，不再从 Android 图标生成。F 门禁校验固定图标源及 PNG 尺寸/色型。重新统一 CI；真机与发行仍以实际结果为准。
