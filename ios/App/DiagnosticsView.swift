import SwiftUI
import DiagnosticsCore
import UniformTypeIdentifiers

private struct DiagnosticFile:FileDocument{
    static let readableContentTypes:[UTType]=[.plainText]
    var text:String
    init(_ text:String){self.text=text}
    init(configuration:ReadConfiguration)throws{
        text=String(decoding:configuration.file.regularFileContents ?? Data(),as:UTF8.self)
    }
    func fileWrapper(configuration:WriteConfiguration)throws->FileWrapper{FileWrapper(regularFileWithContents:Data(text.utf8))}
}
@MainActor struct DiagnosticsView:View{
    @State private var entries:[DiagnosticEntry]=[]
    @State private var file:DiagnosticFile?
    @State private var exporting=false
    @State private var message=""
    @State private var confirm=false
    var body:some View{
        List{
            Section{
                Button("刷新日志"){Task{await reload()}}
                Button("导出文本日志"){
                    Task{file=DiagnosticFile(await DiagnosticsJournal.shared.report());exporting=true}
                }
                Button("清空本次日志",role:.destructive){confirm=true}
                Text("仅记录本次启动后的固定事件代码，最多200条；不含地址、账号、书名、正文、脚本或原始错误。重启后清空。").font(.caption)
                Text(message).font(.caption)
            }
            Section("事件（\(entries.count)）"){
                if entries.isEmpty{Text("暂无事件").foregroundStyle(.secondary)}
                ForEach(entries.reversed()){entry in
                    VStack(alignment:.leading,spacing:4){Text(entry.event.rawValue);Text(entry.date,style:.time).font(.caption).foregroundStyle(.secondary)}
                }
            }
        }.navigationTitle("诊断日志").readerThemedNavigation()
        .task{await reload()}
        .confirmationDialog("清空本次日志？",isPresented:$confirm){Button("清空",role:.destructive){Task{await DiagnosticsJournal.shared.clear();await reload()}}}
        .fileExporter(isPresented:$exporting,document:file,contentType:.plainText,defaultFilename:"reader-diagnostics"){result in
            file=nil;if case .success=result{message="已导出"}else{message="导出取消或失败"}
        }
    }
    private func reload()async{entries=await DiagnosticsJournal.shared.snapshot()}
}
