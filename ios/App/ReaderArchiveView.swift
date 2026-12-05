// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import SigmaCore

struct ReaderArchiveView:View{
    let book:LibraryRecord
    var currentText:String?=nil
    var currentChapter:ChapterRecord?=nil
    var digest:String?=nil
    var onRestore:((ReadingAnnotation)->Void)?=nil
    @State private var candidate:ReadingAnnotation?
    @State private var confirm=false
    @Environment(\.dismiss) private var dismiss
    var body:some View{
        NavigationStack{
            List{
                Text("这些记录来自换源前的书籍版本。保留原文、备注与位置，不自动定位到不同版本的正文。").font(.caption).foregroundStyle(.secondary)
                ForEach(book.archivedReadingNotes){item in
                    VStack(alignment:.leading,spacing:5){
                        Text(item.position.chapterTitle).font(.headline)
                        Text(item.origin+" · "+String(item.position.offset)).font(.caption).foregroundStyle(.secondary)
                        if !item.quote.isEmpty{Text(item.quote).textSelection(.enabled)}
                        if !item.note.isEmpty{Text(item.note).textSelection(.enabled)}
                        if let currentText,let currentChapter,let digest,onRestore != nil,
                           let match=try? AnnotationMigration.candidate(item,text:currentText,chapter:currentChapter,digest:digest){
                            Button("迁移到当前章（唯一原文匹配）"){candidate=match;confirm=true}
                        }
                    }
                }
            }.confirmationDialog("复制此摘录到当前章节？",isPresented:$confirm,titleVisibility:.visible){
                Button("确认迁移"){if let candidate{onRestore?(candidate);dismiss()}}
            }message:{Text("保留原归档；只在当前正文唯一匹配时创建新摘录。")}
            .navigationTitle("旧版书签与摘录").toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}}}
        }
    }
}
