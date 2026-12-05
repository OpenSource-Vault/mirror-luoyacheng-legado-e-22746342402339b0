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
                ForEach(books){book in
                    if !book.readingBookmarks.isEmpty{
                        Section(book.title){
                            ForEach(book.readingBookmarks){mark in
                                VStack(alignment:.leading,spacing:4){
                                    Text(mark.position.chapterTitle)
                                    if !mark.note.isEmpty{Text(mark.note).font(.subheadline)}
                                    Text(mark.created.formatted()).font(.caption).foregroundStyle(.secondary)
                                }.swipeActions{
                                    Button("删除",role:.destructive){remove(mark,from:book)}
                                }
                            }
                        }
                    }
                }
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
    private func remove(_ mark:ReadingBookmark,from book:LibraryRecord){
        Task{@MainActor in
            do{_=try await repository.updateReading(expected:book,position:nil,bookmark:.remove(mark.id));books=try await repository.libraryBooks()}catch{failed=true}
        }
    }
}
