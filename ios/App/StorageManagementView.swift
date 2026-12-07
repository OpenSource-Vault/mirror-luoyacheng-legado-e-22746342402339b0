import SwiftUI
import StorageCore
import ContentCore
import ComicCore
import DiagnosticsCore

@MainActor struct StorageManagementView:View{
    let repository:SourceRepository
    let chapterCache:ChapterCache
    @State private var usage:StorageUsage?
    @State private var textBytes:Int64=0
    @State private var imageBytes:Int64=0
    @State private var coverBytes:Int64=0
    @State private var message=""
    @State private var busy=false
    @State private var confirm=false
    var body:some View{
        Form{
            Section("临时缓存"){
                LabeledContent("正文缓存",value:format(textBytes))
                LabeledContent("漫画缓存",value:format(imageBytes))
                LabeledContent("封面缓存",value:format(coverBytes))
                Button("清除临时缓存",role:.destructive){confirm=true}.disabled(busy)
            }
            if let usage{
                Section("永久数据"){
                    LabeledContent("书籍",value:"\(usage.books) 本")
                    LabeledContent("本地正文",value:"\(usage.localBodies) 章 · \(format(usage.localBytes))")
                    LabeledContent("本地图片",value:format(usage.imageBytes))
                    LabeledContent("本地原文件",value:format(usage.originalBytes))
                    LabeledContent("离线正文",value:"\(usage.offlineBodies) 章 · \(format(usage.offlineBytes))")
                    LabeledContent("订阅数据",value:format(usage.feedBytes))
                    LabeledContent("离线任务",value:"\(usage.jobs) 本")
                    LabeledContent("数据库文件及 WAL/SHM",value:format(usage.databaseBytes))
                    Text("数据项为编码记录大小，不等于磁盘实际占用；不要重复相加。永久数据请在书架或订阅中管理。").font(.caption)
                }
            }
            Button("重新统计"){Task{await refresh()}}.disabled(busy)
            if busy{ProgressView()}
            Text(message).font(.caption)
        }.navigationTitle("存储空间").readerThemedNavigation()
        .task{await refresh()}
        .confirmationDialog("清除正文、漫画与封面临时缓存？",isPresented:$confirm,titleVisibility:.visible){
            Button("清除",role:.destructive){Task{await clear()}}
        }message:{Text("保留本地书籍、离线下载、订阅、书签及阅读进度。正在进行的读取可能重新生成缓存。")}
    }
    private func format(_ bytes:Int64)->String{ByteCountFormatter.string(fromByteCount:bytes,countStyle:.file)}
    private func refresh()async{
        guard !busy else{return};busy=true;defer{busy=false}
        do{
            usage=try await repository.storageUsage()
            let sizes=try await Task.detached{
                let base=URL.cachesDirectory.appendingPathComponent("Reader")
                return (try CacheInspection.usage(folder:base.appendingPathComponent("ChapterCache-v1"),suffix:"json"),try CacheInspection.usage(folder:base.appendingPathComponent("ComicCache-v1"),suffix:"jpg"),try CacheInspection.usage(folder:base.appendingPathComponent("CoverCache-v2"),suffix:"jpg"))
            }.value
            textBytes=sizes.0;imageBytes=sizes.1;coverBytes=sizes.2
            await DiagnosticsJournal.shared.record(.storageScanOK)
        }catch{message="统计失败";await DiagnosticsJournal.shared.record(.storageScanFailed)}
    }
    private func clear()async{
        guard !busy else{return};busy=true
        do{try await chapterCache.clear();try await ComicCache.shared.clear();try ReaderSourceImage.clear();message="缓存已清除";await DiagnosticsJournal.shared.record(.cacheClearOK)}
        catch{message="清理未全部完成，请重试";await DiagnosticsJournal.shared.record(.cacheClearFailed)}
        busy=false;await refresh()
    }
}
