import SwiftUI
import SigmaCore
import SourceCore
import StorageCore
import BookSearchCore
import NetworkCore
import ContentCore
import OfflineCore

@MainActor struct OfflineDownloadView:View{
    let book:LibraryRecord
    let chapters:[ChapterRecord]
    let source:SourceDocument?
    let repository:SourceRepository
    let transport:AnonymousSearchTransport
    let cache:ChapterCache
    var resumeOnAppear=false
    @State private var job:OfflineJob?
    @State private var stored=Set<String>()
    @State private var start=1
    @State private var end=1
    @State private var work:Task<Void,Never>?
    @State private var message=""
    @State private var newTask=false
    @State private var ready=false
    @State private var wholeBook=false
    var body:some View{
        Form{
            Section("下载范围"){
                Toggle("全本下载",isOn:$wholeBook)
                if !wholeBook{
                    TextField("起始章",value:$start,format:.number).keyboardType(.numberPad)
                    TextField("结束章",value:$end,format:.number).keyboardType(.numberPad)
                }
                Text("共 \(chapters.count) 章，已下载 \(stored.count) 章").font(.footnote).foregroundStyle(.secondary)
            }.disabled(work != nil)
            Section{
                if work != nil{Button("暂停下载"){work?.cancel()}}
                else{
                    Button("开始下载"){newTask=true;run()}.disabled(!ready || source==nil || chapters.isEmpty || (!wholeBook && (start<1 || end<start || end>chapters.count)))
                    if job != nil{Button("继续下载"){newTask=false;run()}.disabled(!ready || source==nil)}
                }
                if let job,!job.urls.isEmpty{
                    let done=job.urls.filter{stored.contains($0)}.count
                    ProgressView(value:Double(done),total:Double(job.urls.count))
                    Text("\(done) / \(job.urls.count) 章").font(.caption)
                }
                if !message.isEmpty{Text(message).font(.subheadline)}
                if source==nil{Text("当前书源不可用，请先换源。").foregroundStyle(.secondary)}
            }
        }.navigationTitle("离线下载").readerThemedNavigation()
        .task{end=max(1,chapters.count);await reload();ready=true;if resumeOnAppear,job != nil,source != nil{newTask=false;run()}}
        .onDisappear{work?.cancel()}
    }
    private func reload()async{
        do{job=try await repository.offlineJob(bookID:book.id);stored=try await repository.offlineURLs(bookID:book.id)}
        catch{message="读取下载记录失败"}
    }
    private func remove(_ content:Bool){
        work=Task{@MainActor in
            defer{work=nil}
            do{try await repository.clearOffline(bookID:book.id,removeContent:content);await reload();message="操作完成"}catch{message="操作失败"}
        }
    }
    private func run(){
        guard work==nil,let source else{return}
        let replace=newTask,first=wholeBook ? 1:start,last=wholeBook ? chapters.count:end
        let allowBatch=BatchChapterLoader.size(for:source) != nil
        let script=true,post = !allowBatch,network=allowBatch || MainSourceEngine.needsNetwork(source,contentOnly:true)
        if replace {guard first>=1,last>=first,last<=chapters.count else{message="章节范围无效";return}}
        work=Task{@MainActor in
            defer{work=nil}
            do{
                let current:OfflineJob
                if replace{
                    let urls=chapters[(first-1)..<last].filter{$0.fields["isVip"] != .bool(true) && $0.fields["isPay"] != .bool(true) && $0.fields["isVolume"] != .bool(true)}.map(\.url)
                    guard !urls.isEmpty else{message="没有可下载的章节";return}
                    current=OfflineJob(bookID:book.id,origin:source.url,urls:urls)
                    try await repository.setOfflineJob(current);job=current
                }else{
                    guard let job else{return}
                    // Renew the job token on explicit resume; an old view cannot
                    // commit results after a new run supersedes it.
                    current=OfflineJob(bookID:job.bookID,origin:job.origin,urls:job.urls)
                    try await repository.setOfflineJob(current)
                    self.job=current
                }
                guard let base=URL(string:source.url),let origin=HTTPSOrigin(base) else{throw SearchFailure.permission}
                let lease=try transport.authorize(sourceID:source.id,origin:origin,allowPOST:post,allowScriptNetwork:network,purpose:.detail)
                let runner=OfflineDownloader(repository:repository,transport:transport,cache:cache)
                try await runner.run(job:current,book:book,chapters:chapters,source:source,allowBatchScript:allowBatch,allowScript:script,allowPOST:post,allowScriptNetwork:network,authorization:lease){progress in
                    await MainActor.run{message=progress.failed>0 ? "下载中断，已下载章节保留，可继续下载":(progress.completed==progress.total ? "下载完成":"正在下载 \(progress.completed)/\(progress.total)")}
                    await reload()
                }
                await reload()
            }catch is CancellationError{message="已暂停";await reload()}
            catch{message="下载失败："+SearchDiagnostic.message(error);await reload()}
        }
    }
}
@MainActor struct ShelfEditView:View{
    let book:LibraryRecord
    let repository:SourceRepository
    @Environment(\.dismiss) private var dismiss
    @State private var title=""
    @State private var author=""
    @State private var group=""
    @State private var error=""
    @State private var busy=false
    var body:some View{
        NavigationStack{Form{
            TextField("书名",text:$title).disabled(!book.isLocalBook || busy)
            TextField("作者",text:$author).disabled(!book.isLocalBook || busy)
            TextField("书架分组（逗号分隔）",text:$group).disabled(busy)
            if !book.isLocalBook{Text("在线书名与作者保留来源数据，避免影响换源匹配。").font(.caption)}
            Text(error).font(.caption)
        }.navigationTitle("书籍信息").readerThemedNavigation().toolbar{
            ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}.disabled(busy)}
            ToolbarItem(placement:.confirmationAction){Button("保存"){
                busy=true
                Task{@MainActor in
                    defer{busy=false}
                    do{try await repository.editShelf(bookID:book.id,title:title,author:author,groups:group.replacingOccurrences(of:"，",with:",").components(separatedBy:","));dismiss()}catch{self.error="保存失败"}
                }
            }.disabled(busy || title.isEmpty)}
        }.task{title=book.title;author=book.author;group=book.shelfGroups.joined(separator:", ")}}.interactiveDismissDisabled(busy)
    }
}
