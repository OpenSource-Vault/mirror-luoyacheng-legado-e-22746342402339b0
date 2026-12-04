# 0.3.0 规则引擎初始实现与门禁

基准：Android main @ 8b87c5a；核对 AnalyzeRule.kt、AnalyzeByJSoup.kt、AnalyzeByXPath.kt、AnalyzeByJSonPath.kt、AnalyzeByRegex.kt、RuleAnalyzer.kt、AnalyzeUrl.kt。原版 %% 交错以第一组非空结果长度为准；|| 选择第一组非空；&& 合并。此阶段只支持受限离线求值，不能宣称完整书源兼容。

- CSS 基础选择器、text/html/outerHtml/属性和基础 class/id/tag 链式规则。
- XPath 1.0 libxml2；与原版 JXDocument 扩展不同。
- JSONPath 根、字段、数组索引、负索引、通配符、简单括号键；递归、过滤、切片、联合及复杂转义待补。
- Regex 匹配与 ## 替换；原版分组对象、首次匹配替换、多级正则待补，NSRegularExpression 无可保证的硬超时，不接在线自动执行。
- 单一组合操作符 &&、||、%%；混合优先级与组合跨模式、节点类型保存待补。
- 仅 {{key}} / {{page}} 静态 URL 替换，原版 POST/编码选项、JS 动态 URL 待补。
- 固定 HTML/JSON 测试为合成输入，不是 Android/iOS 实际差分；后续运行 Android 基准形成 golden fixtures。
- XML 禁止 DTD 与外部网络；输入上限 2 MiB，规则 8 KiB，结果 10000；解析内部资源与执行时间仍需要加固。
- 依赖 Kanna 6.0.0 MIT，使用 SwiftPM 精确版本。核实许可并附第三方声明。
- [ ] 全量 CI；[ ] iOS 编译及调试页真机；[ ] 原版差分；[ ] 完整兼容清单；[ ] 0.2 剩余真实登录/Keychain/重定向与真机验证。未全部完成不得进入 0.4。

## 0.3.1
0.3.0 基准 b5844c9 [CI](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/47303786514)：23/23，完整模拟器构建成功。
新增 JSONPath 递归、联合、切片、简单比较和逻辑过滤、引号键；正则首匹配替换、分组和多级列表；HTML/JSON 独立片段上下文。新增 6 项测试。过滤尚不支持正则、函数、完整嵌套表达式；DOM 父节点上下文、混合组合、动态脚本、Android golden 差分和正则硬超时仍待补。新 CI 待验收。

补充：静态 URL 请求编译器（GET/POST/HEAD、严格 JSON 选项、页码候选、UTF-8 表单/JSON 对象、请求头）和 4 项测试。拒绝脚本、WebView、未支持选项及非 UTF-8 请求编码；不直接联网。0.3.1 新增测试总数 10，累计 33，待最新 CI。

## CI 验收结果
提交 066c3d0 [CI 47314882987](https://github.com/OpenSource-Vault/mirror-luoyacheng-legado-e-22746342402339b0/actions/runs/47314882987)：33/33，0 failures；XcodeGen 和 iOS 模拟器完整构建通过。准许进入离线 0.4.1/0.4.2，保留 Android 差分、完整语法、Keychain 真机和实际书源验收缺口；未宣称功能等价完成。
