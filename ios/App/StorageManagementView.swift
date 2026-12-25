import SwiftUI
import StorageCore
import ContentCore
import ComicCore
import DiagnosticsCore
import SigmaCore
import UniformTypeIdentifiers

@MainActor struct StorageManagementView:View{
    let repository:SourceRepository
    let chapterCache:ChapterCache
    var openBook:((LibraryRecord)->Void)?=nil
    @State private var usage:StorageUsage?
    @State private var books:[LibraryRecord]=[]
    @State private var offline:[String:Int]=[:]
    @State private var textBytes:Int64=0
    @State private var imageBytes:Int64=0
    @State private var coverBytes:Int64=0
    @State private var temporary:[ReaderTemporaryItem]=[]
    @State private var message=""
    @State private var busy=false
    private var imported:[LibraryRecord]{books.filter(\.isLocalBook)}
    private var downloaded:[LibraryRecord]{books.filter{!$0.isLocalBook && (offline[$0.id] ?? 0)>0}}
    var body:some View{
        List{
            Section("文件分类"){
                NavigationLink{bookFiles(local:true)}label:{category("导入文件",symbol:"tray.and.arrow.down",detail:"\(imported.count) 本")}
                NavigationLink{bookFiles(local:false)}label:{category("离线下载",symbol:"arrow.down.circle",detail:"\(downloaded.count) 本")}
                NavigationLink{cacheFiles}label:{category("缓存文件",symbol:"folder",detail:format(textBytes+imageBytes+coverBytes))}
                NavigationLink{temporaryFiles}label:{category("临时文件",symbol:"clock",detail:format(temporary.reduce(0){$0+$1.bytes}))}
            }
            if let usage{
                Section("资料库"){
                    LabeledContent("书籍",value:"\(usage.books) 本")
                    LabeledContent("订阅内容",value:format(usage.feedBytes))
                    LabeledContent("离线任务",value:"\(usage.jobs) 本")
                    NavigationLink{
                        List{
                            LabeledContent("数据库占用",value:format(usage.databaseBytes))
                            LabeledContent("导入正文",value:format(usage.localBytes))
                            LabeledContent("书籍图片",value:format(usage.imageBytes))
                            LabeledContent("导入原文件",value:format(usage.originalBytes))
                            LabeledContent("离线正文",value:format(usage.offlineBytes))
                            Section("统计说明"){
                                Text("资料库存放书籍、书签、进度和订阅。各项内容已包含在数据库中，不应与数据库占用再次相加。")
                                Text("这里按用途展示现有资料，不会移动或重复保存书籍文件。")
                            }
                        }.navigationTitle("存储详情").readerThemedNavigation()
                    }label:{ReaderActionRow(title:"存储详情",symbol:"internaldrive")}
                }
            }
            if !message.isEmpty{Section{Text(message).font(.subheadline).foregroundStyle(.secondary)}}
        }.listStyle(.insetGrouped).navigationTitle("文件管理").readerThemedNavigation()
        .toolbar{ToolbarItem(placement:.topBarTrailing){Button{Task{await refresh()}}label:{Image(systemName:"arrow.clockwise")}.disabled(busy).accessibilityLabel("重新统计")}}
        .overlay{if busy && usage==nil{ProgressView("正在读取文件")}}
        .task{await refresh()}
        .refreshable{await refresh()}
    }
    private func category(_ title:String,symbol:String,detail:String)->some View{
        HStack(spacing:12){
            ReaderActionRow(title:title,symbol:symbol)
            Text(detail).font(.subheadline).foregroundStyle(.secondary).fixedSize()
        }
    }
    private func bookFiles(local:Bool)->some View{
        List{
            let values=local ? imported:downloaded
            if values.isEmpty{ContentUnavailableView(local ? "暂无导入文件":"暂无离线下载",systemImage:local ? "tray":"arrow.down.circle")}
            ForEach(values){book in
                NavigationLink{
                    ReaderStoredBookView(book:book,repository:repository,offlineChapters:offline[book.id] ?? 0,openBook:openBook)
                }label:{
                    ReaderActionRow(title:book.title,symbol:local ? "doc.text":"book.closed",subtitle:local ? (book.isLocalEPUB ? "EPUB":"TXT"):"已保存 \(offline[book.id] ?? 0) 章")
                }
            }
        }.navigationTitle(local ? "导入文件":"离线下载").readerThemedNavigation()
    }
    private var cacheFiles:some View{
        List{
            Section{
                cacheRow("正文缓存",symbol:"doc.text",bytes:textBytes,kind:.text)
                cacheRow("漫画缓存",symbol:"photo.on.rectangle",bytes:imageBytes,kind:.images)
                cacheRow("封面缓存",symbol:"book.closed",bytes:coverBytes,kind:.covers)
            }
            Section{
                ReaderDeleteButton(title:"清除全部缓存",message:"清除可重新生成的正文、漫画与封面缓存？本地导入和离线下载会保留。",showTitle:true,fillsRow:true){Task{await clear(.all)}}
                    .disabled(busy || textBytes+imageBytes+coverBytes==0)
            }footer:{Text("这里只清理缓存，不删除导入原文件、离线章节、书签或阅读进度。")}
            if !message.isEmpty{Text(message).font(.subheadline).foregroundStyle(.secondary)}
        }.navigationTitle("缓存文件").readerThemedNavigation()
    }
    private func cacheRow(_ title:String,symbol:String,bytes:Int64,kind:CacheKind)->some View{
        HStack(spacing:12){
            ReaderActionRow(title:title,symbol:symbol,subtitle:format(bytes))
            ReaderDeleteButton(message:"清除\(title)？"){Task{await clear(kind)}}.disabled(busy || bytes==0)
        }
    }
    private var temporaryFiles:some View{
        List{
            if temporary.isEmpty{ContentUnavailableView("没有临时文件",systemImage:"clock")}
            ForEach(temporary){item in
                ReaderActionRow(title:item.name,symbol:item.symbol,subtitle:format(item.bytes))
            }
            Section("自动清理"){
                Text("分享文件与播放中间文件会在任务结束时清理；使用中的临时文件不会在这里删除。")
            }
        }.navigationTitle("临时文件").readerThemedNavigation()
    }
    private func format(_ bytes:Int64)->String{ByteCountFormatter.string(fromByteCount:bytes,countStyle:.file)}
    private func refresh()async{
        guard !busy else{return};busy=true;defer{busy=false}
        do{
            usage=try await repository.storageUsage()
            books=try await repository.libraryBooks()
            offline=try await repository.offlineCounts().saved
            let sizes=try await Task.detached{
                let base=URL.cachesDirectory.appendingPathComponent("Reader")
                return (try CacheInspection.usage(folder:base.appendingPathComponent("ChapterCache-v1"),suffix:"json"),try CacheInspection.usage(folder:base.appendingPathComponent("ComicCache-v1"),suffix:"jpg"),try CacheInspection.usage(folder:base.appendingPathComponent("CoverCache-v2"),suffix:"jpg"),ReaderTemporaryItem.scan())
            }.value
            textBytes=sizes.0;imageBytes=sizes.1;coverBytes=sizes.2;temporary=sizes.3
            await DiagnosticsJournal.shared.record(.storageScanOK)
        }catch{message="文件统计失败，请重试";await DiagnosticsJournal.shared.record(.storageScanFailed)}
    }
    private enum CacheKind{case text,images,covers,all}
    private func clear(_ kind:CacheKind)async{
        guard !busy else{return};busy=true
        do{
            switch kind{
            case .text:try await chapterCache.clear()
            case .images:try await ComicCache.shared.clear()
            case .covers:try ReaderSourceImage.clear()
            case .all:try await chapterCache.clear();try await ComicCache.shared.clear();try ReaderSourceImage.clear()
            }
            message="缓存已清除";await DiagnosticsJournal.shared.record(.cacheClearOK)
        }catch{message="清理未全部完成，请重试";await DiagnosticsJournal.shared.record(.cacheClearFailed)}
        busy=false;await refresh()
    }
}

@MainActor private struct ReaderStoredBookView:View{
    let book:LibraryRecord
    let repository:SourceRepository
    let offlineChapters:Int
    var openBook:((LibraryRecord)->Void)?=nil
    @State private var document=ReaderStoredOriginalFile()
    @State private var exporting=false
    @State private var loading=false
    @State private var error:String?
    private var type:UTType{book.isLocalEPUB ? (UTType(filenameExtension:"epub") ?? .data):.plainText}
    private var exportName:String{
        let name=book.title.replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:":",with:"_").trimmingCharacters(in:.whitespacesAndNewlines)
        return name.isEmpty ? "书籍":String(name.prefix(120))
    }
    var body:some View{
        List{
            Section{
                LabeledContent("书名",value:book.title)
                if !book.author.isEmpty{LabeledContent("作者",value:book.author)}
                LabeledContent("类型",value:book.isLocalEPUB ? "EPUB":book.isLocalText ? "TXT":"离线正文")
                if !book.isLocalBook{LabeledContent("已保存",value:"\(offlineChapters) 章")}
            }
            Section{
                if let openBook{Button{openBook(book)}label:{ReaderActionRow(title:"打开书籍",symbol:"book")}}
                if book.isLocalBook{
                    Button{Task{await exportOriginal()}}label:{ReaderActionRow(title:"导出原文件",symbol:"square.and.arrow.up")}.disabled(loading)
                }
            }
            if loading{ProgressView("正在准备文件")}
        }.navigationTitle(book.title).readerThemedNavigation()
        .fileExporter(isPresented:$exporting,document:document,contentType:type,defaultFilename:exportName){result in if case .failure=result{error="导出失败，请重试"}}
        .alert("文件管理",isPresented:Binding(get:{error != nil},set:{if !$0{error=nil}})){Button("确定"){error=nil}}message:{Text(error ?? "")}
    }
    private func exportOriginal()async{
        guard !loading else{return};loading=true;defer{loading=false}
        do{
            let bytes:Data?
            if book.isLocalEPUB{bytes=try await repository.originalEPUB(bookID:book.id)}
            else{bytes=try await repository.originalTXT(bookID:book.id)}
            guard let bytes else{error="此书未保留导入原文件";return}
            document=ReaderStoredOriginalFile(data:bytes);exporting=true
        }catch{self.error="无法读取导入原文件"}
    }
}
private struct ReaderStoredOriginalFile:FileDocument{
    static var readableContentTypes:[UTType]{[.data]}
    var data=Data()
    init(data:Data=Data()){self.data=data}
    init(configuration:ReadConfiguration)throws{data=configuration.file.regularFileContents ?? Data()}
    func fileWrapper(configuration:WriteConfiguration)throws->FileWrapper{FileWrapper(regularFileWithContents:data)}
}
private struct ReaderTemporaryItem:Identifiable,Sendable{
    let id:String
    let name:String
    let symbol:String
    let bytes:Int64
    static func scan()->[ReaderTemporaryItem]{
        let manager=FileManager.default,folder=manager.temporaryDirectory
        guard let files=try? manager.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey],options:.skipsHiddenFiles) else{return []}
        return files.compactMap{url in
            if url.lastPathComponent.hasPrefix("reader-video-"),url.pathExtension=="mp4",
               let value=try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),value.isRegularFile==true,value.isSymbolicLink != true{
                return ReaderTemporaryItem(id:url.lastPathComponent,name:"播放临时文件",symbol:"play.rectangle",bytes:Int64(value.fileSize ?? 0))
            }
            let share=url.appendingPathComponent("shareBookSource.json")
            if UUID(uuidString:url.lastPathComponent) != nil,
               let value=try? share.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),value.isRegularFile==true,value.isSymbolicLink != true{
                return ReaderTemporaryItem(id:url.lastPathComponent,name:"书源分享文件",symbol:"square.and.arrow.up",bytes:Int64(value.fileSize ?? 0))
            }
            return nil
        }.sorted{$0.id<$1.id}
    }
}
