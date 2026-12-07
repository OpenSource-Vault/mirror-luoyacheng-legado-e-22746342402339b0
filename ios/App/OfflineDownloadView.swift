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
    @State private var confirm=false
    @State private var clear=false
    @State private var newTask=false
    @State private var ready=false
    @State private var allowBatchScript=false
    @State private var allowScript=false
    @State private var allowPOST=false
    var body:some View{
        Form{
            Section("永久离线正文"){
                Text("已保存 \(stored.count) / \(chapters.count) 章")
                if let job{
                    let done=job.urls.filter{stored.contains($0)}.count
                    ProgressView(value:Double(done),total:Double(job.urls.count))
                    Text("当前任务 \(done)/\(job.urls.count) 章")
                }
                Text("下载仅在此页面前台运行；暂停或退出后已完成章节保留。每次最多 1000 章，未标记付费的受支持正文。").font(.caption)
            }
            Section("正文规则授权"){
                Toggle("允许 JS 正文规则",isOn:$allowScript)
                Toggle("允许 POST 正文请求",isOn:$allowPOST)
                Text("POST 使用单章请求，不运行批量脚本。").font(.caption)
            }.disabled(work != nil)
            if let source,let size=BatchChapterLoader.size(for:source){
                Section("批量正文"){
                    Toggle("允许书源批量 JS（同源匿名 GET）",isOn:$allowBatchScript).disabled(work != nil || allowPOST)
                    Text("每批最多 \(size) 章，最多6次脚本请求。脚本失败即停止；未返回章节使用单章规则（独立 JS 源沿用已授权脚本）。").font(.caption)
                }
            }
            Section("新建任务"){
                Stepper("起始章 \(start)",value:$start,in:1...max(1,chapters.count))
                Stepper("结束章 \(end)",value:$end,in:1...max(1,chapters.count))
                Button("选择整本（最多前 1000 章）"){start=1;end=max(1,min(1000,chapters.count))}
                Button("建立任务并下载"){newTask=true;confirm=true}.disabled(!ready || work != nil || source==nil || chapters.isEmpty || start>end || end-start>=1000)
            }.disabled(work != nil)
            Section("任务管理"){
                if work != nil{Button("暂停",role:.cancel){work?.cancel()}}
                else{
                    Button("继续 / 重试未完成章节"){newTask=false;confirm=true}.disabled(!ready || job==nil || source==nil)
                    Button("取消任务（保留已下载正文）",role:.destructive){remove(false)}.disabled(!ready || job==nil)
                    Button("清除本书离线正文",role:.destructive){clear=true}.disabled(!ready || stored.isEmpty)
                }
                if !message.isEmpty{Text(message).font(.caption)}
            }
        }.navigationTitle("离线下载").readerThemedNavigation()
        .task{end=max(1,min(1000,chapters.count));await reload();ready=true;if resumeOnAppear,job != nil,source != nil{newTask=false;confirm=true}}
        .confirmationDialog("访问可信书源并下载正文？",isPresented:$confirm,titleVisibility:.visible){Button("开始"){run()}}message:{Text("仅下载你有权访问的正文；跳过标记付费章节，不绕过访问限制。新任务替换旧任务范围，已保存正文保留。")}
        .confirmationDialog("清除本书永久离线正文？",isPresented:$clear,titleVisibility:.visible){Button("清除",role:.destructive){remove(true)}}message:{Text("保留书架、目录、阅读进度和书签。")}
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
        let replace=newTask,first=start,last=end,allowBatch=allowBatchScript && !allowPOST,script=allowScript,post=allowPOST
        if replace {guard first>=1,last>=first,last<=chapters.count,last-first<1000 else{message="章节范围无效";return}}
        work=Task{@MainActor in
            defer{work=nil}
            do{
                let current:OfflineJob
                if replace{
                    let urls=chapters[(first-1)..<last].filter{$0.fields["isVip"] != .bool(true) && $0.fields["isPay"] != .bool(true) && $0.fields["isVolume"] != .bool(true)}.map(\.url)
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
                let lease=try transport.authorize(sourceID:source.id,origin:origin,allowPOST:post,allowScriptNetwork:allowBatch,purpose:.detail)
                let runner=OfflineDownloader(repository:repository,transport:transport,cache:cache)
                try await runner.run(job:current,book:book,chapters:chapters,source:source,allowBatchScript:allowBatch,allowScript:script,allowPOST:post,authorization:lease){progress in
                    await MainActor.run{message=progress.failed>0 ? "本次遇到失败，已停止；可重试":"已完成 \(progress.completed)/\(progress.total)"}
                    await reload()
                }
                await reload()
            }catch is CancellationError{message="已暂停";await reload()}
            catch{message="任务失败或已失效，请检查目录与书源";await reload()}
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
