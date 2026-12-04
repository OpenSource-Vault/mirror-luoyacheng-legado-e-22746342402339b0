import SwiftUI
import UIKit
import ImageIO
import SourceCore
import SigmaCore
import NetworkCore
import StorageCore
import BookSearchCore

@MainActor struct BookDetailView:View {
    let hit:SearchHit
    let source:SourceDocument
    let transport:AnonymousSearchTransport
    let repository:SourceRepository
    @State private var detail:BookDetail?
    @State private var work:Task<Void,Never>?
    @State private var cover:UIImage?
    @State private var status=""
    @State private var confirming=false
    @State private var coverConfirm=false
    @State private var saved=false
    var body:some View {
        List {
            Section("书籍信息") {
                if let cover {Image(uiImage:cover).resizable().scaledToFit().frame(maxHeight:180)}
                Text(detail?.book.title ?? hit.name).font(.headline)
                Text(detail?.book.author ?? hit.author)
                Text(hit.sourceName).font(.caption)
                Text(detail?.book.fields["intro"]?.string ?? hit.intro)
                if detail != nil,detail?.book.fields["coverUrl"]?.string != nil,cover==nil {Button("加载同源封面"){coverConfirm=true}.disabled(work != nil)}
            }
            Section {
                if work != nil {Button("取消",role:.cancel){work?.cancel()}}
                else {Button(detail == nil ? "加载详情与目录":"重新加载详情与目录"){confirming=true}}
                if let detail {Button(saved ? "已加入书架":"加入书架"){save(detail)}.disabled(saved || work != nil)}
                if !status.isEmpty {Text(status).font(.caption).foregroundStyle(.secondary)}
            }
            if let detail {
                Section("目录（\(detail.chapters.count)）"){
                    ForEach(detail.chapters,id:\.url){chapter in
                        Text(chapter.title)
                    }
                    Text("正文阅读将在 0.6 接入。").font(.caption)
                }
            }
        }.navigationTitle("书籍详情").navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("访问可信书源详情与目录？",isPresented:$confirming,titleVisibility:.visible){Button("加载"){load()}}
        .confirmationDialog("加载该书源的封面？",isPresented:$coverConfirm,titleVisibility:.visible){Button("加载"){loadCover()}}
        .onDisappear{work?.cancel()}
    }
    private func permission()throws->SearchPermission {
        guard let base=URL(string:source.url),let origin=HTTPSOrigin(base) else{throw SearchFailure.permission}
        return SearchPermission(sourceID:source.id,origin:origin)
    }
    private func load(){
        work=Task { @MainActor in
            defer{work=nil}
            do {
                let plan=try BookDetailPlan(source:source,hit:hit,permission:permission())
                detail=try await plan.load(using:transport);cover=nil;status="详情及目录已加载"
            }catch is CancellationError{status="已取消"}catch{status="加载失败：当前书源可能使用不支持的规则"}
        }
    }
    private func loadCover(){
        work=Task { @MainActor in
            defer{work=nil}
            do{
                guard let raw=detail?.book.fields["coverUrl"]?.string,let url=URL(string:raw) else{throw SearchFailure.invalidResponse}
                let response=try await transport.fetchPage(SourceRequest(url:url),source:source,permission:permission())
                let data=response.data
                guard response.contentType?.lowercased().hasPrefix("image/")==true,
                      let image=CGImageSourceCreateWithData(data as CFData,nil),
                      let props=CGImageSourceCopyPropertiesAtIndex(image,0,nil) as? [CFString:Any],
                      let w=props[kCGImagePropertyPixelWidth] as? Int,let h=props[kCGImagePropertyPixelHeight] as? Int,
                      w>0,h>0,w<=4096,h<=4096,
                      let thumb=CGImageSourceCreateThumbnailAtIndex(image,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceThumbnailMaxPixelSize:512] as CFDictionary)
                else{throw SearchFailure.invalidResponse}
                cover=UIImage(cgImage:thumb)
            }catch{status="封面加载失败或超出限制"}
        }
    }
    private func save(_ detail:BookDetail){
        work=Task { @MainActor in
            defer{work=nil}
            do{try await repository.addBook(detail.book,chapters:detail.chapters);saved=true;status="已保存书籍和目录"}
            catch{status="保存失败，可能已存在同地址书籍；未覆盖已有阅读进度"}
        }
    }
}

@MainActor struct LocalShelfView:View {
    let repository:SourceRepository
    @State private var books:[LibraryRecord]=[]
    @State private var error=""
    var body:some View {
        List {
            if books.isEmpty{Text(error.isEmpty ? "书架为空":error).foregroundStyle(.secondary)}
            ForEach(books){book in
                NavigationLink{
                    SavedTOCView(book:book,repository:repository)
                }label:{VStack(alignment:.leading){Text(book.title);Text(book.author).font(.caption)}}
            }
        }.navigationTitle("书架").task{await reload()}.refreshable{await reload()}
    }
    private func reload()async {
        do{books=try await repository.libraryBooks();error=""}catch{self.error="读取书架失败"}
    }
}
@MainActor private struct SavedTOCView:View {
    let book:LibraryRecord
    let repository:SourceRepository
    @State private var chapters:[ChapterRecord]=[]
    @State private var error=""
    var body:some View {
        List {
            if !error.isEmpty{Text(error)}
            ForEach(chapters,id:\.url){Text($0.title)}
        }.navigationTitle(book.title).task{
            do{chapters=try await repository.libraryChapters(bookID:book.id)}catch{self.error="目录读取失败"}
        }
    }
}
