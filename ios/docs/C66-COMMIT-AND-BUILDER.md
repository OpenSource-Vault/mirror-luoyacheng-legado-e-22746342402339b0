# C66 集中修复及 Builder（仅基础设施，无 E2E）
C65 CI 47625014263 实际日志：375 项、1 失败，StaticRequestTests.testUTF8LiteralFormAndEscapedKey 实际 47 字节、期望 38；期望漏写“文”的 UTF-8 百分号编码 %E6%96%87。修复 golden，不降低实现。DOM、regex/template、嵌套 POST 回归通过。
- E1：书架手动/批量/自动目录刷新绑定同一授权锁、源快照与书籍 CAS，SQLite 事务内检查来源是否被编辑。后台书源/RSS 任务导入前后检查任务代际，保留 keepExisting；UserDefaults 任务状态与 SQLite 仍非跨存储原子。WebKit setCookie 迟到后删除该 cookie；仍须真机子资源与 Keychain 验收。
- E2：脚本结果返回前再次验证 commit lease，即便变量未改变。跨阶段变量事务、类型化 DOM、签名桥仍待。
- E3：修复 UTF-8 golden；完整 runtime/descriptor/identity 仍待。
- Builder：Stage E 成功后上传 ARM64 未签名 Reader.app ZIP、SHA256 和提交信息；不是 IPA、不是 Release、未真机安装。保留 Stage F 原有门禁及 RC.2 历史标签。
- 外部 ios-e1-audit 尚未推送；真实 464 源、双端与设备缺失。C66 验证以新 CI 结果为准。

补充回归：保留原有脚本撤销错误类型，新增只读结果撤销、书架源修改/撤销、任务提交末端回滚三项测试。扩展 Java Map 的 isEmpty/containsValue/values 与 List 的 contains/indexOf/lastIndexOf/subList/toArray，只承诺基础标量行为，不宣称完整 Java equals/反射或可变集合语义。测试待新 CI。
