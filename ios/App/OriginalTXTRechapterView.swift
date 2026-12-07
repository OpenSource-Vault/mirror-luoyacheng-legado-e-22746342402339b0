// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import LocalBookCore
import SigmaCore
import StorageCore

@MainActor struct OriginalTXTRechapterView:View{
    let book:LibraryRecord
    let repository:SourceRepository
    let onSave:(LibraryRecord,[ChapterRecord])->Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage(OriginalTXTTOCRule.storageKey) private var rulesData=Data()
    @State private var encoding:TXTEncoding = .automatic
    @State private var chosen:Int64?
    @State private var original:Data?
    @State private var preview:TXTImport?
    @State private var busy=false
    @State private var confirm=false
    @State private var message=""
    private var rules:[OriginalTXTTOCRule]{OriginalTXTTOCRule.load(rulesData)}
    var body:some View{
        NavigationStack{Form{
            Picker("编码",selection:$encoding){ForEach(TXTEncoding.allCases,id:\.self){Text($0.rawValue).tag($0)}}
            Picker("TXT 目录规则",selection:$chosen){
                Text("自动识别").tag(Optional<Int64>.none)
                ForEach(rules,id:\.id){rule in Text(rule.name).tag(Optional(rule.id))}
            }
            Button("重新解析"){prepare()}.disabled(original==nil || busy)
            if let preview{
                Section("预览 · \(preview.chapters.count) 章"){ForEach(Array(preview.chapters.prefix(20)),id:\.url){Text($0.title)}
                    Button("确认更新目录"){confirm=true}.disabled(busy)
                }
            }
            Text("原始文件不变。相同正文按字符位置迁移书签及摘录；存在正文修改、无法验证的书签或跨新章节的摘录时拒绝替换。编码改变或无法确认进度时从开头阅读。").font(.caption)
            if busy{ProgressView()}
            if !message.isEmpty{Text(message).font(.caption)}
        }.navigationTitle("TXT 目录规则").readerThemedNavigation().toolbar{ToolbarItem(placement:.cancellationAction){Button("关闭"){dismiss()}.disabled(busy)}}
        .confirmationDialog("更新本书目录？",isPresented:$confirm,titleVisibility:.visible){Button("更新"){save()}}
        .onChange(of:encoding){_,_ in preview=nil}.onChange(of:chosen){_,_ in preview=nil}
        .task{encoding=TXTEncoding(rawValue:book.fields["readerTXTEncoding"]?.string ?? "") ?? .automatic
            do{original=try await repository.originalTXT(bookID:book.id);if original==nil{message="原始 TXT 文件缺失"}}catch{message=error.localizedDescription}
        }
        }.interactiveDismissDisabled(busy)
    }
    private func prepare(){
        guard let original,!busy else{return}
        busy=true;preview=nil;message=""
        let selected=chosen.flatMap{id in rules.first{$0.id==id}},encoding=encoding,name=book.title,author=book.author,defaults=rules
        Task{@MainActor in
            defer{busy=false}
            do{preview=try await Task.detached{
                if let selected{
                    if selected.rule.isEmpty{return try TXTImporter.prepare(data:original,title:name,author:author,encoding:encoding,mode:.fixed,chunkBytes:10*1024)}
                    var rule=selected;rule.enable=true
                    return try TXTImporter.prepare(data:original,title:name,author:author,encoding:encoding,tocRules:[rule])
                }
                return try TXTImporter.prepare(data:original,title:name,author:author,encoding:encoding,tocRules:defaults)
            }.value}catch{message=error.localizedDescription}
        }
    }
    private func save(){
        guard let preview,!busy else{return};busy=true
        Task{@MainActor in
            defer{busy=false}
            do{let updated=try await repository.rechapterTXT(expected:book,chapters:preview.chapters,bodies:preview.bodies,encoding:preview.encoding.rawValue);onSave(updated,preview.chapters)}
            catch{message=error.localizedDescription}
        }
    }
}
