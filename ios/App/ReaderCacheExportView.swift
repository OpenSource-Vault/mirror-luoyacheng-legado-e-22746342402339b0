// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers
import SigmaCore
import StorageCore
import SourceCore
import BookSearchCore
import ContentCore
import LocalBookCore
import OfflineCore
import NetworkCore
import BackupCore

/// Original cache-management workflow, using native controls. Export is offline-only.
@MainActor struct ReaderCacheExportView:View{
    let repository:SourceRepository
    let records:[SourceDocument]
    let transport:AnonymousSearchTransport
    let cache:ChapterCache
    var initialGroup:String?=nil
    @State private var books:[LibraryRecord]=[]
    @State private var jobs:[OfflineJob]=[]
    @State private var counts:[String:Int]=[:]
    @State private var totals:[String:Int]=[:]
    @State private var group:String?
    @State private var initialized=false
    @State private var nameEditor=false
    @AppStorage("reader.cache.export.filename") private var filenameTemplate="{name} - {author}"
    @State private var nameDraft=""
    @State private var selection=Set<String>()
    @State private var keyword=""
    @State private var work:Task<Void,Never>?
    @State private var status=""
    @State private var reports:[String]=[]
    @State private var targets:[LibraryRecord]=[]
    @State private var chooseFolder=false
    @State private var davSheet=false
    @State private var davConfirm=false
    @State private var optionsSheet=false
    @State private var downloadConfirm=false
    @State private var downloadEntire=false
    @State private var davAddress=""
    @State private var davUser=""
    @State private var davPassword=""
    @AppStorage("reader.cache.export.epub") private var epub=false
    @AppStorage("reader.cache.export.cleanup") private var cleanupEnabled=false
    @AppStorage("reader.cache.export.customRange") private var customRange=false
    @AppStorage("reader.cache.export.dav") private var useDAV=false
    @AppStorage("reader.cache.export.noHeading") private var noHeading=false
    @AppStorage("reader.cache.export.pictures") private var pictureFiles=false
    @AppStorage("reader.cache.export.author") private var includeAuthor=true
    @AppStorage("reader.cache.export.charset") private var charset="utf8"
    @AppStorage("reader.cleanup.v1") private var cleanupData=Data()
    @State private var firstChapter=1
    @State private var lastChapter=1
    private var groups:[String]{Array(Set(books.flatMap(\.shelfGroups))).sorted()}
    private var visible:[LibraryRecord]{ShelfQuery.filter(books,keyword:keyword,group:group,sort:.title)}
    private var chosen:[LibraryRecord]{visible.filter{selection.contains($0.id)}}
    var body:some View{lifecycleContent}
    private var listContent:some View{
        List{
            if visible.isEmpty{ContentUnavailableView("暂无可缓存或导出的书籍",systemImage:"books.vertical")}
            if !status.isEmpty{Section{Text(status).font(.footnote).foregroundStyle(.secondary)}}
            Section{
                ForEach(visible){book in bookRow(book)}
            }
            if !reports.isEmpty{Section("本次结果"){ForEach(Array(reports.enumerated()),id:\.offset){_,line in Text(line).font(.footnote)}}}
        }.listStyle(.insetGrouped).navigationTitle("缓存导出").readerThemedNavigation()
        .searchable(text:$keyword,prompt:"筛选书籍")
        .toolbar{
            ToolbarItem(placement:.topBarTrailing){Menu{
                Button{group=nil;selection=[]}label:{Label("全部",systemImage:group==nil ? "checkmark":"square.stack")}
                Button{group="";selection=[]}label:{Label("未分组",systemImage:group=="" ? "checkmark":"folder")}
                ForEach(groups,id:\.self){name in Button{group=name;selection=[]}label:{Label(name,systemImage:group==name ? "checkmark":"folder")}}
            }label:{Image(systemName:"rectangle.3.group")}.accessibilityLabel("切换分组").disabled(work != nil)}
            ToolbarItem(placement:.topBarTrailing){Menu{menuItems}label:{Image(systemName:"ellipsis")}.accessibilityLabel("更多")}
        }
        .safeAreaInset(edge:.bottom){batchBar}
    }
    private var lifecycleContent:some View{
        listContent
        .task{if !initialized{initialized=true;group=initialGroup};await reload()}
        .refreshable{await reload()}
        .fileImporter(isPresented:$chooseFolder,allowedContentTypes:[.folder]){result in
            do{let url=try result.get();runExport(folder:url,dav:nil)}catch{status="未选择导出目录"}
        }
        .sheet(isPresented:$optionsSheet){exportOptions}
        .sheet(isPresented:$davSheet){davSettings}
        .alert("导出文件名",isPresented:$nameEditor){TextField("{name} - {author}",text:$nameDraft);Button("保存"){filenameTemplate=String(nameDraft.prefix(120))};Button("取消",role:.cancel){}}message:{Text("使用 {name} 和 {author} 变量，不执行任意脚本。")}
        .confirmationDialog("批量下载已选范围？",isPresented:$downloadConfirm,titleVisibility:.visible){
            Button("开始下载"){runDownload()}
        }message:{Text("批量下载仅支持无需登录的普通书源，跳过付费章节和已有任务。离开本页会暂停，可在单本下载页继续。")}
        .onDisappear{work?.cancel();davPassword="";davUser=""}
    }
    @ViewBuilder private func bookRow(_ book:LibraryRecord)->some View{
        VStack(alignment:.leading,spacing:8){
            HStack{
                Button{if selection.contains(book.id){selection.remove(book.id)}else{selection.insert(book.id)}}label:{Image(systemName:selection.contains(book.id) ? "checkmark.circle.fill":"circle")}.buttonStyle(.borderless).disabled(work != nil)
                VStack(alignment:.leading,spacing:3){
                    Text(book.title).font(.headline)
                    if !book.author.isEmpty{Text(book.author).font(.caption).foregroundStyle(.secondary)}
                    Text("已保存 \(counts[book.id] ?? 0) / \(totals[book.id] ?? 0) 章").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("导出",systemImage:"square.and.arrow.up"){beginExport([book])}.labelStyle(.iconOnly).buttonStyle(.borderless).disabled(work != nil)
            }
            ProgressView(value:Double(min(counts[book.id] ?? 0,totals[book.id] ?? 0)),total:Double(max(1,totals[book.id] ?? 0)))
            if !book.isLocalBook{
                if let job = jobs.first(where: { $0.bookID == book.id }), let reason = OfflineIssueHistory().issue(for:job.id) {
                    Text("最近一次下载问题 · " + reason).font(.caption).foregroundStyle(.secondary)
                }
                NavigationLink{
                    ReaderCacheBookDownload(book:book,source:records.first{$0.kind == .book && $0.enabled && $0.url==book.origin},repository:repository,transport:transport,cache:cache,resume:jobs.contains{$0.bookID==book.id})
                }label:{Label(jobs.contains{$0.bookID==book.id} ? "继续下载":"下载",systemImage:"arrow.down.circle")}
                .disabled(work != nil)
            }
        }.padding(.vertical,4)
    }
    @ViewBuilder private var menuItems:some View{
        Button("导出所有",systemImage:"square.and.arrow.up.on.square"){beginExport(visible)}.disabled(work != nil || visible.isEmpty)
        Toggle(isOn:$cleanupEnabled){Label("替换净化",systemImage:"text.badge.checkmark")}.disabled(work != nil)
        Toggle(isOn:$customRange){Label("自定义 EPUB 导出章节",systemImage:"list.number")}.disabled(work != nil)
        Toggle(isOn:$useDAV){Label("导出 WebDAV",systemImage:"icloud.and.arrow.up")}.disabled(work != nil)
        Toggle(isOn:$noHeading){Label("不导出章名",systemImage:"text.line.first.and.arrowtriangle.forward")}.disabled(work != nil)
        Toggle(isOn:$pictureFiles){Label("单独导出图片",systemImage:"photo.on.rectangle")}.disabled(work != nil)
        Menu("导出格式",systemImage:"doc"){Picker("格式",selection:$epub){Text("TXT").tag(false);Text("EPUB").tag(true)}}.disabled(work != nil)
        Menu("TXT 编码",systemImage:"character"){Picker("编码",selection:$charset){Text("UTF-8").tag("utf8");Text("UTF-16").tag("utf16")}}.disabled(work != nil || epub)
        Button("导出文件名",systemImage:"textformat"){nameDraft=filenameTemplate;nameEditor=true}.disabled(work != nil)
        Toggle(isOn:$includeAuthor){Label("文件名包含作者",systemImage:"person.text.rectangle")}.disabled(work != nil)
        NavigationLink{DiagnosticsView()}label:{Label("日志",systemImage:"list.bullet.rectangle")}
    }
    private var batchBar:some View{
        HStack(spacing:14){
            if work != nil{ProgressView();Spacer();Button("暂停",systemImage:"pause.circle",role:.cancel){work?.cancel()}}
            else{
                Button{let ids=Set(visible.map(\.id));if ids.isSubset(of:selection){selection=[]}else{selection=ids}}label:{Label(!visible.isEmpty && Set(visible.map(\.id)).isSubset(of:selection) ? "取消全选":"全选",systemImage:"checklist")}
                Spacer()
                Button("导出",systemImage:"square.and.arrow.up"){beginExport(chosen)}.disabled(chosen.isEmpty)
                Menu{
                    Button("从当前章节下载",systemImage:"arrow.down.circle"){beginDownload(entire:false)}
                    Button("下载整本",systemImage:"arrow.down.to.line"){beginDownload(entire:true)}
                }label:{Label("下载",systemImage:"arrow.down.circle")}.disabled(chosen.isEmpty)
            }
        }.readerBatchBar()
    }
    private var exportOptions:some View{
        NavigationStack{Form{
            Section("导出范围"){
                Text("对本次选择的每本书使用相同章节序号范围。")
                Stepper("起始章 \(firstChapter)",value:$firstChapter,in:1...4096)
                Stepper("结束章 \(lastChapter)",value:$lastChapter,in:1...4096)
            }
        }.navigationTitle("自定义 EPUB 导出章节").readerThemedNavigation().toolbar{
            ToolbarItem(placement:.cancellationAction){Button("取消"){optionsSheet=false}}
            ToolbarItem(placement:.confirmationAction){Button("继续"){optionsSheet=false;openTarget()}.disabled(firstChapter>lastChapter)}
        }}.presentationDetents([.medium,.large])
    }
    private var davSettings:some View{
        NavigationStack{Form{
            TextField("HTTPS 导出目录（以 / 结尾）",text:$davAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
            TextField("用户名",text:$davUser).textInputAutocapitalization(.never)
            SecureField("密码",text:$davPassword)
            Button("确认上传",systemImage:"icloud.and.arrow.up"){davConfirm=true}.disabled(davAddress.isEmpty)
        }.navigationTitle("WebDAV 导出").readerThemedNavigation().toolbar{ToolbarItem(placement:.cancellationAction){Button("取消"){davSheet=false;davPassword=""}}}
        .confirmationDialog("将选中书籍上传到此 WebDAV 目录？",isPresented:$davConfirm,titleVisibility:.visible){Button("上传"){
            do{
                let directory=try WebDAVDirectory(address:davAddress,username:davUser,password:davPassword)
                let credentials=DAVTarget(directory:directory.url,user:davUser,password:davPassword)
                davSheet=false;davPassword="";runExport(folder:nil,dav:credentials)
            }catch{status="WebDAV 地址或凭据格式无效"}
        }}message:{Text("仅发送本次导出的文件，不发送书源凭据，不覆盖已有文件。")}
        }
    }
    private struct DAVTarget:Sendable{let directory:URL;let user:String;let password:String}
    private func beginExport(_ values:[LibraryRecord]){
        guard work==nil,!values.isEmpty else{return}
        targets=values
        if epub && customRange{firstChapter=1;lastChapter=max(1,min(4096,values.compactMap{totals[$0.id]}.min() ?? 1));optionsSheet=true}
        else{openTarget()}
    }
    private func openTarget(){if useDAV{davSheet=true}else{chooseFolder=true}}
    private func beginDownload(entire:Bool){targets=chosen.filter{!$0.isLocalBook};guard !targets.isEmpty else{return};downloadEntire=entire;downloadConfirm=true}
    private func reload()async{
        do{
            books=try await repository.libraryBooks().filter{$0.isTextBook}
            jobs=try await repository.offlineJobs()
            var cached:[String:Int]=[:],all:[String:Int]=[:]
            for book in books{
                let chapters=try await repository.libraryChapters(bookID:book.id)
                all[book.id]=chapters.count
                if book.isLocalBook{cached[book.id]=chapters.count}else{cached[book.id]=try await repository.offlineURLs(bookID:book.id).count}
            }
            counts=cached;totals=all;selection.formIntersection(Set(books.map(\.id)))
        }catch{status="读取缓存记录失败"}
    }
    private func runDownload(){
        guard work==nil else{return}
        let books=targets,entire=downloadEntire
        reports=[];status="正在下载"
        work=Task{@MainActor in
            defer{work=nil}
            do{
                for book in books{
                    try Task.checkCancellation()
                    do{
                        guard let source=records.first(where:{$0.kind == .book && $0.enabled && $0.url==book.origin}),let url=URL(string:source.url),let origin=HTTPSOrigin(url),try await repository.load().contains(source) else{throw SearchFailure.permission}
                        let chapters=try await repository.libraryChapters(bookID:book.id)
                        let start=entire ? 0:max(0,book.chapterIndex)
                        let urls=chapters.dropFirst(start).filter{$0.fields["isVip"] != .bool(true) && $0.fields["isPay"] != .bool(true) && $0.fields["isVolume"] != .bool(true)}.map(\.url)
                        guard !urls.isEmpty else{continue}
                        let job=OfflineJob(bookID:book.id,origin:source.url,urls:urls)
                        guard try await repository.offlineJob(bookID: book.id) == nil else {
                            reports.append("\(book.title)：已有下载任务，请在单本下载页继续")
                            continue
                        }
                        try await repository.replaceOfflineJob(job, expected: nil)
                        let lease=try transport.authorize(sourceID:source.id,origin:origin,purpose:.detail)
                        try await OfflineDownloader(repository:repository,transport:transport,cache:cache).run(job:job,book:book,chapters:chapters,source:source,allowBatchScript:false,allowScript:false,allowPOST:false,authorization:lease){progress in
                            await MainActor.run {
                                status = book.title + " · " + progress.summary
                                if progress.issue != nil || progress.completed == progress.total {
                                    OfflineIssueHistory().update(progress,for:job.id)
                                }
                            }
                        }
                        let saved=try await repository.offlineURLs(bookID:book.id)
                        if saved.isSuperset(of: urls) { try await repository.cancelOfflineJob(job) }
                        reports.append("\(book.title)：已保存 \(urls.filter{saved.contains($0)}.count)/\(urls.count) 章")
                    }catch is CancellationError{throw CancellationError()}catch{reports.append("\(book.title)：下载失败，请在单本下载页面检查书源")}
                }
                status="批量下载结束"
            }catch{status="已暂停，保留已下载章节"}
            await reload()
        }
    }
    private func safeName(_ book:LibraryRecord)->String{
        let raw=(filenameTemplate.isEmpty ? "{name}":filenameTemplate).replacingOccurrences(of:"{name}",with:book.title).replacingOccurrences(of:"{author}",with:includeAuthor ? book.author:"")
        let safe=raw.components(separatedBy:CharacterSet(charactersIn:"/\\:\u{0}").union(.controlCharacters)).joined(separator:"_").trimmingCharacters(in:.whitespacesAndNewlines)
        return safe.isEmpty ? "未命名":String(safe.prefix(45))
    }
    private func runExport(folder:URL?,dav:DAVTarget?){
        guard work==nil else{return}
        let items=targets,formatEPUB=epub
        let range:ClosedRange<Int>?=epub && customRange && firstChapter<=lastChapter ? firstChapter...lastChapter:nil
        let cleanup=cleanupEnabled ? CleanupPreferences.decode(cleanupData):nil
        let omit=noHeading,images=pictureFiles,utf16=charset=="utf16",client=WebDAVClient()
        reports=[];status="准备导出"
        work=Task{@MainActor in
            defer{work=nil}
            let scoped=folder?.startAccessingSecurityScopedResource() ?? false
            defer{if scoped{folder?.stopAccessingSecurityScopedResource()}}
            do{
                for book in items{
                    try Task.checkCancellation()
                    do{
                        status="正在导出 \(book.title)"
                        let all=try await repository.libraryChapters(bookID:book.id).sorted{$0.index<$1.index}
                        let chapters:[ChapterRecord]
                        if let range{
                            guard range.lowerBound>=1,range.upperBound<=all.count else{throw EPUBExportError.invalid}
                            chapters=Array(all[(range.lowerBound-1)..<range.upperBound])
                        }else{chapters=all}
                        guard !chapters.isEmpty,chapters.count<=4096 else{throw EPUBExportError.missing}
                        var text=Data((book.title+"\n"+book.author).utf8),bodies:[String:String]=[:],assets:[String:Data]=[:],bytes=0
                        for chapter in chapters{
                            try Task.checkCancellation()
                            let raw:String?
                            if book.isLocalBook{raw=try await repository.localChapterText(bookID:book.id,url:chapter.url)}
                            else{raw=try await repository.offlineChapter(bookID:book.id,url:chapter.url)?.text}
                            guard let raw else{throw EPUBExportError.missing}
                            let value:ChapterContent
                            if let cleanup{value=try TextCleanup.apply(ChapterContent(title:chapter.title,text:raw),preferences:cleanup,bookTitle:book.title,sourceName:records.first{$0.url==book.origin}?.name ?? "本地",sourceURL:book.origin ?? "")}
                            else{value=ChapterContent(title:chapter.title,text:raw)}
                            guard value.text.utf8.count<=ReaderTextTools.maxBookBytes-bytes else{throw EPUBExportError.limit}
                            bytes+=value.text.utf8.count
                            if formatEPUB{bodies[chapter.url]=value.text}
                            else{try ReaderTextTools.appendChapter(title:omit ? "":value.title,text:value.text,to:&text)}
                        }
                        if formatEPUB || images{
                            let refs=Set(chapters.flatMap(\.localImageAssets)+(book.localCoverAsset.map{[$0]} ?? []))
                            guard refs.count<=128 else{throw EPUBExportError.limit}
                            for key in refs{guard let data=try await repository.localAsset(bookID:book.id,id:key) else{throw EPUBExportError.missing};assets[key]=data}
                        }
                        let data:Data
                        if formatEPUB{data=try EPUBExporter.build(book:book,chapters:chapters,bodies:bodies,assets:assets,includeChapterHeading:!omit)}
                        else if utf16{guard let converted=String(data:text,encoding:.utf8)?.data(using:.utf16) else{throw EPUBExportError.invalid};data=converted}
                        else{data=text}
                        let name=safeName(book)+"-"+String(UUID().uuidString.prefix(8))
                        try await write(data,name:name+(formatEPUB ? ".epub":".txt"),folder:folder,dav:dav,client:client)
                        if images{for (i,key) in assets.keys.sorted().enumerated(){if let image=assets[key]{try await write(image,name:name+"-image-\(i+1).jpg",folder:folder,dav:dav,client:client)}}}
                        reports.append("\(book.title)：已导出")
                    }catch is CancellationError{throw CancellationError()}catch{reports.append("\(book.title)：导出未完整完成（章节缺失、范围、文件或服务器错误）")}
                }
                status="导出结束 · \(reports.count) 本"
            }catch{status="导出已取消，已保存文件保留"}
        }
    }
    private func write(_ data:Data,name:String,folder:URL?,dav:DAVTarget?,client:WebDAVClient)async throws{
        try Task.checkCancellation()
        if let folder{
            let url=folder.appendingPathComponent(name)
            try data.write(to:url,options:.withoutOverwriting)
        }else if let dav{
            let url=dav.directory.appendingPathComponent(name)
            let endpoint=try WebDAVEndpoint(address:url.absoluteString,username:dav.user,password:dav.password,allowBookExport:true)
            try await client.uploadBookExport(data,to:endpoint)
        }else{throw EPUBExportError.invalid}
    }
}
@MainActor private struct ReaderCacheBookDownload:View{
    let book:LibraryRecord
    let source:SourceDocument?
    let repository:SourceRepository
    let transport:AnonymousSearchTransport
    let cache:ChapterCache
    let resume:Bool
    @State private var chapters:[ChapterRecord]?
    @State private var failed=false
    var body:some View{
        Group{
            if let chapters{OfflineDownloadView(book:book,chapters:chapters,source:source,repository:repository,transport:transport,cache:cache,resumeOnAppear:resume)}
            else if failed{ContentUnavailableView("无法读取目录",systemImage:"exclamationmark.triangle")}
            else{ProgressView("读取目录")}
        }.readerThemedNavigation().task{do{chapters=try await repository.libraryChapters(bookID:book.id)}catch{failed=true}}
    }
}
