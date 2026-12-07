import SwiftUI
import UniformTypeIdentifiers
import UIKit
import LocalBookCore
import SigmaCore
import StorageCore

@MainActor struct EPUBImportView:View{
    let repository:SourceRepository
    var localOnly=false
    var networkOnly=false
    @Environment(\.dismiss) private var dismiss
    @State private var picking=false
    @State private var busy=false
    @State private var preview:EPUBImport?
    @State private var message=""
    var body:some View{
        NavigationStack{
            Form{
                if !networkOnly{Button("选择 EPUB 文件"){picking=true}.disabled(busy)
                Text("最大 32 MiB。支持无加密 EPUB 2/3 的流式文本子集。书内图片保存为缩略图，可在章节中查看；原 EPUB 文件也完整保留，可原样导出。不执行脚本，不读取网络资源。").font(.caption)
                }
                if !localOnly{RemoteBookFileSection(extensionName:"epub",maxBytes:32*1024*1024){data,name in
                    busy=true;preview=nil;defer{busy=false}
                    do{preview=try await Task.detached{try EPUBImporter.prepare(data:data,fallbackTitle:name)}.value;message=""}catch{message=error.localizedDescription}
                }.disabled(busy)}
                if let preview{
                    Section("导入预览"){
                        if let cover=preview.book.localCoverAsset,let data=preview.assets[cover],let image=UIImage(data:data){Image(uiImage:image).resizable().scaledToFit().frame(maxHeight:160)}
                        Text(preview.book.title).font(.headline);Text(preview.book.author)
                        Text("\(preview.chapters.count) 章 · \(preview.assets.count) 张本地图片")
                        if preview.skippedImages>0{Text("有图片引用未能导入（\(preview.skippedImages) 次），请检查预览。").font(.caption)}
                        ForEach(Array(preview.chapters.prefix(10)),id:\.url){Text($0.title)}
                        if let first=preview.chapters.first,let text=preview.bodies[first.url]{Text(String(text.prefix(500))).font(.caption)}
                        Button("确认导入书架"){save(preview)}.disabled(busy)
                    }
                }
                if busy{ProgressView()}
                if !message.isEmpty{Text(message).font(.caption)}
            }.navigationTitle("导入 EPUB").readerThemedNavigation()
            .toolbar{ToolbarItem(placement:.cancellationAction){Button("关闭"){dismiss()}.disabled(busy)}}
            .fileImporter(isPresented:$picking,allowedContentTypes:[UTType(filenameExtension:"epub") ?? .data]){result in
                busy=true;preview=nil;message=""
                Task{@MainActor in
                    defer{busy=false}
                    do{
                        let url=try result.get()
                        preview=try await Task.detached{try EPUBImporter.prepare(data:EPUBImporter.read(url),fallbackTitle:url.deletingPathExtension().lastPathComponent)}.value
                    }catch{message=error.localizedDescription}
                }
            }
        }.interactiveDismissDisabled(busy)
    }
    private func save(_ value:EPUBImport){
        busy=true
        Task{@MainActor in
            defer{busy=false}
            do{try await EPUBImporter.save(value,repository:repository);dismiss()}
            catch{message="保存失败：可能已导入相同文件或数据库写入失败。原记录不受影响。"}
        }
    }
}
@MainActor struct LocalAssetImage:View{
    let bookID:String
    let asset:String
    let repository:SourceRepository
    @State private var image:UIImage?
    var body:some View{
        Group{
            if let image{Image(uiImage:image).resizable().scaledToFit()}
            else{Text("图片暂不可用").font(.caption)}
        }.task(id:asset){
            image=nil
            if let data=try? await repository.localAsset(bookID:bookID,id:asset){image=UIImage(data:data)}
        }
    }
}
@MainActor struct LocalImagesView:View{
    let bookID:String
    let assets:[String]
    let repository:SourceRepository
    @Environment(\.dismiss) private var dismiss
    var body:some View{
        NavigationStack{ScrollView{LazyVStack(spacing:16){
            ForEach(assets,id:\.self){LocalAssetImage(bookID:bookID,asset:$0,repository:repository)}
        }.padding()}.navigationTitle("章节插图").readerThemedNavigation().toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}}}}
    }
}
