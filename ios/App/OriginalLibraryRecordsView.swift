import SwiftUI
import SigmaCore
import StorageCore
import UniformTypeIdentifiers

@MainActor struct OriginalLibraryRecordsView:View{
    let repository:SourceRepository
    let bookmarks:Bool
    var openBook:((LibraryRecord)->Void)?=nil
    @State private var books:[LibraryRecord]=[]
    @State private var records:[ReaderHistoryEntry]=[]
    @AppStorage("reader.history.enabled") private var recording=true
    @State private var keyword=""
    @State private var sort="time"
    @State private var reverse=true
    @State private var searchVisible=false
    @State private var failed=false
    @State private var exporting=false
    @State private var file=SourceJSONFile()
    private var visible:[ReaderHistoryEntry]{
        let filtered=records.filter{keyword.isEmpty || $0.title.localizedCaseInsensitiveContains(keyword) || $0.author.localizedCaseInsensitiveContains(keyword) || $0.chapter.localizedCaseInsensitiveContains(keyword)}
        return filtered.sorted{a,b in
            if sort=="name"{let r=a.title.localizedStandardCompare(b.title);if r != .orderedSame{return reverse ? r == .orderedDescending:r == .orderedAscending}}
            if sort=="duration",a.seconds != b.seconds{return reverse ? a.seconds>b.seconds:a.seconds<b.seconds}
            if a.lastRead != b.lastRead{return reverse ? a.lastRead>b.lastRead:a.lastRead<b.lastRead}
            return a.id<b.id
        }
    }
    var body:some View{
        List{
            if bookmarks{
                if books.allSatisfy({$0.readingBookmarks.isEmpty}){ContentUnavailableView("暂无书签",systemImage:"bookmark")}
                ForEach(books){book in
                    if !book.readingBookmarks.isEmpty{
                        Section(book.title){
                            ForEach(book.readingBookmarks){mark in
                                VStack(alignment:.leading,spacing:4){
                                    Text(mark.position.chapterTitle)
                                    if !mark.note.isEmpty{Text(mark.note).font(.subheadline)}
                                    Text(mark.created.formatted()).font(.caption).foregroundStyle(.secondary)
                                }.swipeActions{Button("删除",role:.destructive){remove(mark,from:book)}}
                            }
                        }
                    }
                }
            }else{
                if visible.isEmpty{ContentUnavailableView("暂无阅读记录",systemImage:"clock")}
                ForEach(visible){entry in
                    if let openBook,let book=books.first(where:{$0.id==entry.id}){
                        Button{openBook(book)}label:{
                            historyRow(entry)
                                .frame(maxWidth:.infinity,alignment:.leading)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .accessibilityIdentifier("reader.history.resume")
                    }else{historyRow(entry)}

                }
            }
            if failed{Text("操作失败").foregroundStyle(.red)}
        }.listStyle(.insetGrouped).navigationTitle(LocalizedStringKey(bookmarks ? "书签":"阅读记录")).readerThemedNavigation()
        .modifier(ReaderRecordSearch(enabled:!bookmarks,keyword:$keyword,presented:$searchVisible))
        .toolbar{
            if bookmarks{
                ToolbarItem(placement:.topBarTrailing){Button("导出",systemImage:"square.and.arrow.up"){exportBookmarks()}.disabled(books.allSatisfy{$0.readingBookmarks.isEmpty})}
            }else{
                ToolbarItem(placement:.topBarTrailing){Button{searchVisible=true}label:{Image(systemName:"magnifyingglass")}.accessibilityLabel("搜索")}
                ToolbarItem(placement:.topBarTrailing){
                    ReaderAnchoredMenu(title:"排序",symbol:"arrow.up.arrow.down",width:260){
                        ReaderMenuButton(title:"阅读时间",symbol:"clock",selected:sort=="time"){sort="time"}
                        ReaderMenuButton(title:"阅读时长",symbol:"timer",selected:sort=="duration"){sort="duration"}
                        ReaderMenuButton(title:"书籍名称",symbol:"textformat.abc",selected:sort=="name"){sort="name"}
                        Divider()
                        ReaderMenuButton(title:"倒序排列",symbol:"arrow.down",selected:reverse){reverse.toggle()}
                    }
                }
                ToolbarItem(placement:.topBarTrailing){
                    Button{recording.toggle()}label:{
                        Label(recording ? "记录中":"已暂停",systemImage:recording ? "clock.badge.checkmark":"pause.circle")
                            .font(.subheadline).labelStyle(.titleAndIcon)
                    }.accessibilityLabel(recording ? "暂停阅读记录":"开启阅读记录")
                }
            }
        }
        .task{await reload()}
        .refreshable{await reload()}
        .fileExporter(isPresented:$exporting,document:file,contentType:.json,defaultFilename:"阅读-书签"){result in if case .failure=result{failed=true}}
    }
    private func historyRow(_ entry:ReaderHistoryEntry)->some View{
                    VStack(alignment:.leading,spacing:5){
                        Text(entry.title.isEmpty ? "未命名":entry.title).font(.headline)
                        if !entry.author.isEmpty{Text(entry.author).font(.subheadline).foregroundStyle(.secondary)}
                        if !entry.chapter.isEmpty{Text(entry.chapter).font(.subheadline)}
                        HStack{Label(entry.seconds>=60 ? "\(entry.seconds/60)分\(entry.seconds%60)秒":"\(entry.seconds)秒",systemImage:"timer");Spacer();Text(entry.lastRead.formatted(date:.abbreviated,time:.shortened))}.font(.caption).foregroundStyle(.secondary)
                    }
    }
    private struct BookmarkExport:Codable{let bookURL:String;let bookName:String;let author:String;let bookmarks:[ReadingBookmark]}
    private func exportBookmarks(){
        do{file=SourceJSONFile(data:try JSONEncoder().encode(books.filter{!$0.readingBookmarks.isEmpty}.map{BookmarkExport(bookURL:$0.id,bookName:$0.title,author:$0.author,bookmarks:$0.readingBookmarks)}));exporting=true}catch{failed=true}
    }
    private func reload()async{
        do{books=try await repository.libraryBooks();if !bookmarks{records=try await repository.readingHistory()};failed=false}catch{failed=true}
    }
    private func remove(_ mark:ReadingBookmark,from book:LibraryRecord){
        Task{@MainActor in
            do{_=try await repository.updateReading(expected:book,position:nil,bookmark:.remove(mark.id));await reload()}catch{failed=true}
        }
    }
}

private struct ReaderRecordSearch:ViewModifier{
    let enabled:Bool
    @Binding var keyword:String
    @Binding var presented:Bool
    @ViewBuilder func body(content:Content)->some View{
        if enabled{content.searchable(text:$keyword,isPresented:$presented,prompt:"搜索阅读记录")}
        else{content}
    }
}
