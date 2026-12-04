# 0.5.1 来源管理

原版字段参考 BookSource.kt / RssSource.kt / AppPattern.kt：enabled、enabledExplore 默认 true；分组分隔符 [,;，；]。复用 SourceCore、StorageCore；新增独立 UI 与管理模型，保留未知字段。默认导入保留已有，可显式覆盖；文件内重复最后一项生效。删除定义与对应脚本变量，不删除书籍和 Keychain 会话。导出原始定义可能包含令牌，UI 明确提示，不导出独立 Cookie/变量。新建默认停用。全量 JSON 编辑不能变更身份，检查旧记录避免丢失并发修改。新增 7 项核心测试，累计 73 项待 CI。尚缺真机 UI 操作、远程导入、网络检查、在线搜索、书源可用性验证、原版差分；启用不等同网络授权。0.4.6 遗留验收继续保留。

首轮 CI 47322769073 在测试编译阶段失败：Swift 参数顺序 groups 必须早于 enabled。已修正测试调用；新 CI 待验收。
