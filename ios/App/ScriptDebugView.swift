import SwiftUI
import JavaScriptRuntime
import JavaScriptBridge
import SigmaCore

struct ScriptDebugView: View {
    @State private var script = "java.base64Decode(java.base64Encode('阅读'))"
    @State private var result = ""
    @State private var work: Task<Void,Never>?
    @State private var runtime = ScriptRuntime()
    var body: some View {
        Form {
            Section("手动脚本") { TextEditor(text:$script).frame(minHeight:140).autocorrectionDisabled().textInputAutocapitalization(.never) }
            Section {
                Button("执行离线脚本") {
                    let source=script
                    work=Task { @MainActor in
                        defer { work=nil }
                        do {
                            let value=try await runtime.evaluate(source,utilities:JavaUtilityBridge())
                            let encoder=JSONEncoder()
                            encoder.outputFormatting=[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]
                            result=String(decoding:try encoder.encode(value),as:UTF8.self)
                        } catch { result=error.localizedDescription }
                    }
                }.disabled(work != nil)
                if work != nil { Button("取消",role:.cancel) { work?.cancel() } }
            } footer: { Text("仅手动运行纯数据脚本；不联网、不读取文件、不自动执行导入的书源。") }
            Section("结果") { Text(result).textSelection(.enabled) }
        }.navigationTitle("脚本调试").readerThemedNavigation().onDisappear { work?.cancel() }
    }
}
