# 0.2.1 验收门禁

基准 f52a4850d1b839d79bd202e7f20c43fa71a9b203。0.3 暂停。

本次修复：增量更新源表；保留旧 JSON；书籍与章节事务/外键；有界文件导入及非 UI actor；可选 Keychain 持久 Cookie；Apple AsyncBytes 读取上限；取消与体积测试。仍不执行书源脚本，不预置第三方源。

- [ ] Swift 全量测试通过（SourceCore、StorageCore、NetworkCore）。
- [ ] macOS XcodeGen 与 iOS Simulator 编译通过。
- [ ] iPhone/iPad 验证图标、导入、重启保存、无 UI 卡死。
- [ ] 真实 Cookie 持久化、Apple 编码和重定向兼容测试。
- [ ] 原版差分测试准备，记录仍不支持的功能。

CI 在前次检查中尚无运行记录；请以 GitHub Actions 实际结果为准。Swift 单元测试不能代替 iOS 真机测试。默认跨源重定向拒绝；后续应明确授权与凭据隔离后再支持。SQLite 与网络模块尚未连接规则引擎。
