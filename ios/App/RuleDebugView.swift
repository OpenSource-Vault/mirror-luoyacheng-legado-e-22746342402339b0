import SwiftUI
import RuleEngine

struct RuleDebugView: View {
    @State private var input = "<html><body><a href='/chapter'>示例章节</a></body></html>"
    @State private var rule = "@CSS:a@text"
    @State private var output = ""
    @State private var busy = false
    var body: some View {
        Form {
            Section("离线输入") { TextEditor(text: $input).frame(minHeight: 120) }
            Section("规则") { TextField("CSS / XPath / JSONPath", text: $rule).textInputAutocapitalization(.never).autocorrectionDisabled() }
            Section {
                Button("执行规则") {
                    let snapshot = input
                    let expression = rule
                    busy = true
                    Task {
                        let result = await Task.detached(priority: .userInitiated) {
                            do { return try RuleEngine().strings(expression, in: snapshot).joined(separator: "\n") }
                            catch { return "错误：\(error.localizedDescription)" }
                        }.value
                        output = result.isEmpty ? "无匹配结果" : result
                        busy = false
                    }
                }.disabled(busy)
                if busy { ProgressView() }
            } footer: { Text("只解析手动提供的内容，不联网、不执行脚本。当前规则引擎为兼容子集。") }
            Section("输出") { Text(output).textSelection(.enabled) }
        }.navigationTitle("规则调试").readerThemedNavigation()
    }
}
