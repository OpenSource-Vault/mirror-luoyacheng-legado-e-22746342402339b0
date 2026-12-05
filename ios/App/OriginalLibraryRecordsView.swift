import SwiftUI
import SigmaCore
import StorageCore

@MainActor struct OriginalLibraryRecordsView:View{
    let repository:SourceRepository
    let bookmarks:Bool
    @State private var books:[LibraryRecord]=[]
    @State private var failed=false
    var body:some View{
        List{
            if bookmarks{
                Text("全局书签界面尚未完成原版移植；请在对应书籍阅读界面管理已保存书签。").font(.footnote).foregroundStyle(.secondary)
            }else{
                ForEach(books.filter{$0.readingPosition != nil}){book in
                    VStack(alignment:.leading){Text(book.title);Text(book.readingPosition?.chapterTitle ?? "").font(.caption).foregroundStyle(.secondary)}
                }
                Text("目前仅显示已保存的阅读进度，原版阅读时长统计尚未实现。").font(.footnote).foregroundStyle(.secondary)
            }
            if failed{Text("读取失败")}
        }.listStyle(.plain).navigationTitle(bookmarks ? "书签":"阅读记录").navigationBarTitleDisplayMode(.inline)
        .task{do{books=try await repository.libraryBooks()}catch{failed=true}}
    }
}
