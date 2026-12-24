import SwiftUI
import UniformTypeIdentifiers
import LocalBookCore
import StorageCore

@MainActor struct TXTImportView:View{
    let repository:SourceRepository
    var localOnly=false
    var networkOnly=false
    @Environment(\.dismiss) private var dismiss
    @State private var picking=false
    @State private var bytes:Data?
    @State private var filename=""
    @State private var title=""
    @State private var author=""
    @State private var encoding:TXTEncoding = .automatic
    @State private var mode:TXTSplitMode = .automatic
    @State private var customHeading=""
    @AppStorage(OriginalTXTTOCRule.storageKey) private var tocRulesData=Data()
    @State private var preview:TXTImport?
    @State private var busy=false
    @State private var message=""
    var body:some View{
        NavigationStack{
            Form{
                if !networkOnly{Section("本地文件"){
                    Button("选择 TXT 文件"){picking=true}.disabled(busy)
                    if !filename.isEmpty{Text(filename)}
                    Text("最大 16 MiB；导入后保留解析文本和原文件，可原样导出。不上传任何内容。").font(.caption)
                }}
                if !localOnly{RemoteBookFileSection(extensionName:"txt",maxBytes:16*1024*1024){data,name in
                    bytes=data;filename=name+".txt";title=name;preview=nil;message="网络文件已下载，请解析预览"
                }.disabled(busy)}
                Section("导入配置"){
                    TextField("书名",text:$title)
                    TextField("作者（可选）",text:$author)
                    Picker("编码",selection:$encoding){
                        Text("自动（可能误判 GB18030 / Big5）").tag(TXTEncoding.automatic)
                        Text("UTF-8").tag(TXTEncoding.utf8)
                        Text("UTF-16 LE").tag(TXTEncoding.utf16LE)
                        Text("UTF-16 BE").tag(TXTEncoding.utf16BE)
                        Text("UTF-32 LE").tag(TXTEncoding.utf32LE)
                        Text("UTF-32 BE").tag(TXTEncoding.utf32BE)
                        Text("GB18030 / GBK").tag(TXTEncoding.gb18030)
                        Text("Big5").tag(TXTEncoding.big5)
                    }
                    Picker("分章",selection:$mode){Text("自动识别章标题").tag(TXTSplitMode.automatic);Text("固定大小分节").tag(TXTSplitMode.fixed);Text("自定义章标题").tag(TXTSplitMode.custom)}
                    if mode == .custom{
                        TextField("有界标题正则",text:$customHeading).autocorrectionDisabled().textInputAutocapitalization(.never)
                        Text("例如 ^CH[0-9]{1,4}$；不支持无界重复。").font(.caption)
                    }
                    Button("解析并预览"){prepare()}.disabled(bytes==nil || busy)
                }.disabled(busy)
                if let preview{
                    Section("预览 · \(preview.chapters.count) 章 / \(preview.encoding.rawValue)"){
                        ForEach(Array(preview.chapters.prefix(10)),id:\.url){Text($0.title)}
                        if let chapter=preview.chapters.first,let body=preview.bodies[chapter.url]{Text(String(body.prefix(500))).font(.caption)}
                        Button("确认导入书架"){save(preview)}.disabled(busy)
                    }
                }
                if busy{ProgressView()}
                if !message.isEmpty{Text(message).font(.caption)}
            }.navigationTitle("导入本地 TXT").readerThemedNavigation()
            .toolbar{ToolbarItem(placement:.cancellationAction){Button("关闭"){dismiss()}.disabled(busy)}}
            .fileImporter(isPresented:$picking,allowedContentTypes:[.plainText]){result in
                busy=true;preview=nil;bytes=nil
                Task{@MainActor in
                    defer{busy=false}
                    do{
                        let url=try result.get()
                        let data=try await Task.detached{try TXTImporter.read(url)}.value
                        bytes=data;filename=url.lastPathComponent;title=url.deletingPathExtension().lastPathComponent;message=""
                    }catch{message="文件读取失败或大小超过限制"}
                }
            }
            .onChange(of:title){_,_ in preview=nil}
            .onChange(of:author){_,_ in preview=nil}
            .onChange(of:encoding){_,_ in preview=nil}
            .onChange(of:mode){_,_ in preview=nil}
            .onChange(of:customHeading){_,_ in preview=nil}
        }.interactiveDismissDisabled(busy)
    }
    private func prepare(){
        guard let bytes else{return}
        let name=title,writer=author,encoding=encoding,mode=mode,heading=customHeading,rules=OriginalTXTTOCRule.load(tocRulesData)
        busy=true;preview=nil;message=""
        Task{@MainActor in
            defer{busy=false}
            do{preview=try await Task.detached{try TXTImporter.prepare(data:bytes,title:name,author:writer,encoding:encoding,mode:mode,customHeading:heading,tocRules:rules)}.value}
            catch{message=error.localizedDescription}
        }
    }
    private func save(_ value:TXTImport){
        busy=true
        Task{@MainActor in
            defer{busy=false}
            do{try await TXTImporter.save(value,repository:repository);dismiss()}
            catch{message="导入失败：相同文件可能已在书架中，或数据库写入失败。不会覆盖已有进度。"}
        }
    }
}
