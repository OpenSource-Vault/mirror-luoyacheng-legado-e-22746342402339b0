// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import SigmaCore

struct ReaderArchiveView:View{
    let book:LibraryRecord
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
                    }
                }
            }.navigationTitle("旧版书签与摘录").toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}}}
        }
    }
}
