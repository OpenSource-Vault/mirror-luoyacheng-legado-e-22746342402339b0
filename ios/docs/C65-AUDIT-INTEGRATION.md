# C65 审计整合第一批（仅基础设施，无 E2E）
输入：E1-NETWORK-AUDIT.md（报告基线 2193e714f）与 FINAL-E1-E3-CONSOLIDATED.md（只读审计基线 228a41a8）。固定 Android aa8819f。实际远程基线 C64 d0e3965；完整 iOS CI 47623059553 成功。外部本地 0797a179c / ios-e1-audit 未在远端找到；两个上传件为 Markdown，不是源码补丁。此提交独立实施已核实缺口，非 cherry-pick。
| 分项 | C65 处理及剩余 |
|---|---|
| E1-01 | 五处裸 HTTP 调用迁移：替换规则、JS 书源、TXT 目录、字典导入与查询；短租约 ExplicitDownload。全仓静态审计与旧 API 可见性仍待。 |
| E1-02 | WebKit 动态 transport、子资源、真实平台验收仍待。 |
| E1-03 | C63 RSS 原子提交保留；书架与后台任务事务、持久撤销仍待。 |
| E1-04 | CookieSnapshot 持久 Secure 规范化，新增回归；Keychain/WK 注入、重启清理待。 |
| E1-05 | 共享 source 预算基础已在 C61；独立短下载限制，跨出口真实 fixture 待。 |
| E2-01 | live DOM ownText 与 base href 修复；新增 fixture；HTML repair/完整字段差分待。 |
| E2-02 | 复杂选择器 AST / golden 待。 |
| E2-03 | 类型化句柄与统一递归预算待。 |
| E2-04 | 签名 registry 与 Java 集合完整差分待。 |
| E2-05 | 多阶段变量事务待。 |
| E3-01 | 新增 bounded AnalyzeURLLexer，内联及 embedded JS 共用扫描，支持 regex/template/comment 与字符串中的结束符；8 个独立 Linux smoke case 通过。完整 JS lexical goal、统一 option split 与 QuickJS 集成待 CI。 |
| E3-02 | 统一求值 runtime/response context 待。 |
| E3-03 | 静态嵌套 JSON POST 请求可保存与重放；动态 descriptor 待。 |
| E3-04 | 书籍/章节 identity 与 SQLite/backup 迁移待。 |
| E3-05 | UTF-8 字面表单空格和非 ASCII 编码修复，保留既有转义；字段级 Android parity 待。 |
| E3-06 | 动态 WebView、选项及响应 context 待。 |
字典 POST 需要独立确认，不发送凭据；不因 base href 扩大网络授权。静态嵌套 JSON 的结构右括号不再被当成 JS 模板结束符，选项仍由原编译器校验。保留真实源与发行门禁。测试为候选，尚未执行。
