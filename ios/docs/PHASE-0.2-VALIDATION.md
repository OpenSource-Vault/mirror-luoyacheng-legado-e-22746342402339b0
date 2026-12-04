# 0.2.1 验收门禁

基准 f52a4850d1b839d79bd202e7f20c43fa71a9b203。0.3 暂停。

本次修复：增量更新源表；保留旧 JSON；书籍与章节事务/外键；有界文件导入及非 UI actor；可选 Keychain 持久 Cookie；Apple AsyncBytes 读取上限；取消与体积测试。仍不执行书源脚本，不预置第三方源。

- [x] Swift 全量测试通过（SourceCore、StorageCore、NetworkCore）：8f6866f 上 16/16，0 failures。
- [x] macOS XcodeGen 与 iOS Simulator 编译通过（b5844c9，CI 47303786514）。
- [ ] iPhone/iPad 验证图标、导入、重启保存、无 UI 卡死。
- [ ] 真实 Cookie 持久化、Apple 编码和重定向兼容测试。
- [ ] 原版差分测试准备，记录仍不支持的功能。

CI [47302539510](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/47302539510) 已完成：Swift 16/16 通过；图标脚本缺 isPlanar 参数导致工程生成失败，模拟器构建跳过。本提交补齐该参数，须以新运行验证工程生成及编译。另独立运行 Linux Swift Cookie 快照与过期过滤、限流及取消、SQLite SQL upsert/回滚/级联删除专项检查均通过；非完整仓库测试。Swift 单元测试不能代替 iOS 真机测试。默认跨源重定向拒绝；后续应明确授权与凭据隔离后再支持。SQLite 与网络模块尚未连接规则引擎。

第二次 CI [47302869012](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/47302869012)：16/16 再次通过；AppKit 24-bit 位图上下文初始化失败。已确认源文件为 PNG（192×192），本次改用 ImageIO + 32-bit 无 alpha CoreGraphics 上下文，原图案不变。新 CI 待验收。

第三次 CI [47303219045](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/47303219045)：Swift 测试通过、图标和 Xcode 工程生成通过；iOS 链接失败，日志明确为 Homebrew macOS libsqlite3 被 pkg-config 引入 iOS Simulator。移除 CSQLite 的 pkgConfig 和 brew provider，让 Apple SDK 使用系统头文件及 libsqlite3.tbd。修复待新 CI 验证。

第四次 CI 47303786514：23/23 测试、图标转换、工程生成和 iOS 模拟器编译全部成功。真机和 Keychain 实际持久化等仍待验收。
