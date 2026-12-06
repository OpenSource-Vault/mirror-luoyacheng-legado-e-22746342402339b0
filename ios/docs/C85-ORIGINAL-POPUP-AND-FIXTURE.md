# C85 — 原版下拉菜单、底栏及私有源回归
基线 C84 f013a3d8f476defdd813068ecc7b4a23120cde62。九张用户截图继续对照：发现/订阅分组和书源管理更多/分组改为贴右平面滚动菜单，保留真实动作；底栏四枚原版模板图标、主题底色、无文字、保留无障碍标签，主页面 safeAreaInset，自定义底栏不应在推入详情时重复。主题高级选项移至日夜段之后。外部文件入口同样保持 security scope，关闭预览后才呈现结果。
私有源本地隔离验证（Linux Swift、C84 同等 JSONValue/SourceCodec、逐条复核、与 sources 表相同的 SQLite upsert/read SQL）：464 唯一条目，逐条编码总 6668311 字节，数据库插入 464，关闭后重新打开 464，全部解析字段相等。此为隔离测试，不是完整 SQLiteSourceStore/repository/Xcode/iOS 流程。原文件、数据库、规则和密钥未上传仓库；未执行网络及脚本。
新增可选 XCTest testPrivate464SourceFixture，以本机环境变量 READER_PRIVATE_SOURCE_FIXTURE 指定原文件；实际 repository/preview/commit/reopen/reimport 断言。未运行该 XCTest。
剩余：九张截图尚未在模拟器/真机渲染对照；iOS 系统状态栏/启动屏、Android 复杂脚本与任意跨域图标封面仍非等效。未触发 CI、Build、Release；不能宣称九张完全一致或用户手机导入成功。
