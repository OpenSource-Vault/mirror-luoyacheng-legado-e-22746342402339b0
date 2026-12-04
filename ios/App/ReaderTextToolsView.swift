// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers
import CryptoKit
import SigmaCore
import StorageCore
import LocalBookCore

private struct ReaderTXTDocument:FileDocument{
    static var readableContentTypes:[UTType]{[.plainText,UTType(filenameExtension:"epub") ?? .data]}
    var data:Data
    init(data:Data){self.data=data}
    init(configuration:ReadConfiguration)throws{data=configuration.file.regularFileContents ?? Data()}
    func fileWrapper(configuration:WriteConfiguration)throws->FileWrapper{FileWrapper(regularFileWithContents:data)}
}
private struct LocatedMatch:Identifiable{
    let position:ReadingPosition
    let snippet:String
    var id:String{"\(position.chapterIndex):\(position.offset)"}
}
@MainActor struct ReaderTextToolsView:View{
    let book:LibraryRecord
    let chapters:[ChapterRecord]
    let repository:SourceRepository
    let onSelect:(ReadingPosition)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var query=""
    @State private var results:[LocatedMatch]=[]
    @State private var status=""
    @State private var work:Task<Void,Never>?
    @State private var exporting=false
    @State private var exportEPUB=false
    @State private var document:ReaderTXTDocument?
    var body:some View{
        NavigationStack{
            List{
                Section("已保存正文搜索"){
                    TextField("搜索关键词",text:$query).submitLabel(.search).onSubmit{startSearch()}
                    Button("搜索本地及离线章节"){startSearch()}.disabled(work != nil || query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    Text("只搜索已导入或已下载的原始正文，不联网；若净化改变正文，定位将安全回到章首。").font(.caption).foregroundStyle(.secondary)
                }
                Section("导出"){
                    Button("导出完整书籍 TXT"){startExport()}.disabled(work != nil || chapters.isEmpty)
                    Button("导出完整书籍 EPUB"){startEPUB()}.disabled(work != nil || chapters.isEmpty)
                    Text("按当前目录导出原始文字；任何章节缺失则停止。EPUB 重建流式排版与本地插图，不保留原 CSS 或原插图位置。TXT 不含图片。").font(.caption).foregroundStyle(.secondary)
                }
                if work != nil{Button("取消",role:.cancel){work?.cancel()}}
                if !status.isEmpty{Text(status).font(.caption)}
                ForEach(results){item in
                    Button{onSelect(item.position);dismiss()}label:{
                        VStack(alignment:.leading){Text(item.position.chapterTitle).font(.headline);Text(item.snippet).font(.subheadline).foregroundStyle(.secondary)}
                    }.disabled(work != nil)
                }
            }.navigationTitle("正文搜索与导出")
                .toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}}}
                .fileExporter(isPresented:$exporting,document:document,contentType:exportEPUB ? (UTType(filenameExtension:"epub") ?? .data):.plainText,defaultFilename:exportEPUB ? "阅读-正文.epub":"阅读-正文.txt"){result in
                    switch result{case .success:status="文件已导出";case .failure:status="导出未完成"}
                    document=nil
                }
        }.onDisappear{work?.cancel()}
    }
    private func body(for chapter:ChapterRecord)async throws->String?{
        if book.isLocalBook{return try await repository.localChapterText(bookID:book.id,url:chapter.url)}
        return try await repository.offlineChapter(bookID:book.id,url:chapter.url)?.text
    }
    private func startSearch(){
        guard work==nil else{return}
        let term=query
        results=[];status="搜索中"
        work=Task{@MainActor in
            defer{work=nil}
            var scanned=0,missing=0,bytes=0
            do{
                for chapter in chapters{
                    try Task.checkCancellation()
                    guard let text=try await body(for:chapter) else{missing+=1;continue}
                    guard text.utf8.count<=ReaderTextTools.maxBookBytes-bytes else{status="达到扫描容量上限，已搜索 \(scanned) 章";return}
                    bytes+=text.utf8.count;scanned+=1
                    let hits=try ReaderTextTools.matches(text,query:term,limit:ReaderTextTools.maxMatches-results.count)
                    if !hits.isEmpty{
                        let digest=SHA256.hash(data:Data(text.utf8)).map{String(format:"%02x",$0)}.joined()
                        results.append(contentsOf:hits.map{hit in
                            LocatedMatch(position:ReadingPosition(chapterURL:chapter.url,chapterIndex:chapter.index,chapterTitle:chapter.title,offset:hit.offset,contentDigest:digest),snippet:hit.snippet)
                        })
                    }
                    if results.count>=ReaderTextTools.maxMatches{status="达到 500 条结果上限，已搜索 \(scanned) 章";return}
                }
                status="已搜索 \(scanned) 章 · 未保存 \(missing) 章 · \(results.count) 条结果"
            }catch is CancellationError{status="已取消，保留已找到的结果"}catch{status="搜索中止：正文或关键词超限，或本地读取失败"}
        }
    }
    private func startEPUB(){
        guard work==nil else{return}
        status="准备 EPUB";document=nil;exportEPUB=true
        work=Task{@MainActor in
            defer{work=nil}
            do{
                var bodies:[String:String]=[:],assets:[String:Data]=[:],bytes=0
                guard chapters.count<=4096 else{throw EPUBExportError.limit}
                for chapter in chapters{
                    try Task.checkCancellation()
                    guard let text=try await body(for:chapter) else{status="未保存章节：\(chapter.title)";return}
                    guard text.utf8.count<=ReaderTextTools.maxBookBytes-bytes else{throw EPUBExportError.limit}
                    bodies[chapter.url]=text;bytes+=text.utf8.count
                }
                let refs=Set(chapters.flatMap(\.localImageAssets)+(book.localCoverAsset.map{[$0]} ?? []))
                guard refs.count<=128 else{throw EPUBExportError.limit}
                for key in refs{
                    guard let data=try await repository.localAsset(bookID:book.id,id:key) else{throw EPUBExportError.missing}
                    assets[key]=data
                }
                let book=book,chapters=chapters
                let data=try EPUBExporter.build(book:book,chapters:chapters,bodies:bodies,assets:assets)
                try Task.checkCancellation()
                document=ReaderTXTDocument(data:data);exporting=true;status="请选择保存位置"
            }catch is CancellationError{status="已取消导出"}catch{status="EPUB 导出失败：正文/插图缺失或超出限制"}
        }
    }
    private func startExport(){
        guard work==nil else{return}
        status="准备导出";document=nil;exportEPUB=false
        work=Task{@MainActor in
            defer{work=nil}
            do{
                var data=Data((book.title+"\n"+book.author).utf8)
                for chapter in chapters{
                    try Task.checkCancellation()
                    guard let text=try await body(for:chapter) else{status="未保存章节：\(chapter.title)，请完整下载后再导出";return}
                    try ReaderTextTools.appendChapter(title:chapter.title,text:text,to:&data)
                }
                try Task.checkCancellation()
                document=ReaderTXTDocument(data:data);exporting=true;status="请选择保存位置"
            }catch is CancellationError{status="已取消导出"}catch{status="导出失败：正文读取失败或超过 32 MiB 上限"}
        }
    }
}
