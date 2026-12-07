// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import SigmaCore

struct ReaderArchiveView:View{
    let book:LibraryRecord
    var currentText:String?=nil
    var currentChapter:ChapterRecord?=nil
    var digest:String?=nil
    var onRestore:((ReadingAnnotation)->Void)?=nil
    var onBookmark:((ReadingBookmark)->Void)?=nil
    @State private var bookmarkCandidate:ReadingBookmark?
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
                            Button("迁移到当前章（唯一原文匹配）"){candidate=match;bookmarkCandidate=nil;confirm=true}
                        }
                        if let currentText,let currentChapter,let digest,onBookmark != nil,
                           let match=AnnotationMigration.bookmark(item,text:currentText,chapter:currentChapter,digest:digest){
                            Button("迁移书签（正文完全一致）"){bookmarkCandidate=match;candidate=nil;confirm=true}
                        }
                    }
                }
            }.confirmationDialog("复制此记录到当前章节？",isPresented:$confirm,titleVisibility:.visible){
                Button("确认迁移"){
                    if let candidate{onRestore?(candidate);dismiss()}
                    else if let bookmarkCandidate{onBookmark?(bookmarkCandidate);dismiss()}
                }
            }message:{Text("保留原归档；摘录需唯一原文匹配，书签需章节标题与正文摘要完全一致。")}
            .navigationTitle("旧版书签与摘录").readerThemedNavigation().toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}}}
        }
    }
}
