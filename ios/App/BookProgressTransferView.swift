// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers
import SigmaCore
import StorageCore
import BackupCore

private struct ProgressDocument:FileDocument{
    static var readableContentTypes:[UTType]{[.data]}
    let data:Data
    init(_ data:Data){self.data=data}
    init(configuration:ReadConfiguration)throws{
        guard let bytes=configuration.file.regularFileContents,bytes.count<=BookProgressTransfer.maxBytes else{throw ReadingStateError.limit}
        data=bytes
    }
    func fileWrapper(configuration:WriteConfiguration)throws->FileWrapper{FileWrapper(regularFileWithContents:data)}
}
@MainActor struct BookProgressTransferView:View{
    let bookID:String
    let repository:SourceRepository
    let onRestored:() async->Void
    @State private var document:ProgressDocument?
    @State private var exporting=false
    @State private var importing=false
    @State private var confirm=false
    @State private var uploadConfirm=false
    @State private var downloadConfirm=false
    @State private var busy=false
    @State private var incoming:BookProgressTransfer?
    @State private var expected:LibraryRecord?
    @State private var address=""
    @State private var username=""
    @State private var password=""
    @State private var message=""
    @State private var task:Task<Void,Never>?
    @State private var client=WebDAVClient()
    var body:some View{
        Form{
            Section("本地迁移"){
                Button("导出当前阅读进度"){run{
                    let value=try await snapshot();document=ProgressDocument(try value.data());exporting=true
                }}
                Button("导入阅读进度文件"){importing=true}
                Text("仅同一本书、同一目录条目可恢复。不修改书源、正文、书签或笔记；内容变化时按原阅读器校验处理。").font(.caption)
            }.disabled(busy)
            Section("WebDAV 进度文件"){
                TextField("https://.../book.readerprogress",text:$address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("用户名",text:$username).textInputAutocapitalization(.never)
                SecureField("密码",text:$password)
                Button("上传新进度文件"){uploadConfirm=true}
                Button("下载进度并预览"){downloadConfirm=true}
                Text("手动传输，文件未加密，含书籍与章节标识；不覆盖服务器上的旧文件，请使用新文件名。").font(.caption)
            }.disabled(busy)
            if let incoming{
                Section("恢复预览"){
                    LabeledContent("当前章节",value:expected?.readingPosition?.chapterTitle ?? "未阅读")
                    LabeledContent("目标章节",value:incoming.position.chapterTitle)
                    LabeledContent("目标位置",value:String(incoming.position.offset))
                    Text(incoming.exported.formatted()).font(.caption)
                    Button("确认恢复",role:.destructive){confirm=true}.disabled(busy)
                }
            }
            if busy{Button("取消",role:.cancel){task?.cancel()}}
            if !message.isEmpty{Text(message).font(.caption)}
        }.navigationTitle("阅读进度迁移").readerThemedNavigation()
        .fileExporter(isPresented:$exporting,document:document,contentType:.data,defaultFilename:"阅读进度.readerprogress"){_ in document=nil}
        .fileImporter(isPresented:$importing,allowedContentTypes:[.data]){result in
            run{
                let url=try result.get(),scoped=url.startAccessingSecurityScopedResource()
                defer{if scoped{url.stopAccessingSecurityScopedResource()}}
                let handle=try FileHandle(forReadingFrom:url);defer{try? handle.close()}
                let bytes=try handle.read(upToCount:BookProgressTransfer.maxBytes+1) ?? Data()
                try await preview(BookProgressTransfer.decode(bytes))
            }
        }
        .confirmationDialog("上传阅读进度到指定服务器？",isPresented:$uploadConfirm){Button("上传"){run{let value=try await snapshot();try await client.uploadProgress(value,to:endpoint());message="上传并回读校验成功"}}}
        .confirmationDialog("访问指定服务器下载进度？",isPresented:$downloadConfirm){Button("下载"){run{let value=try await client.downloadProgress(endpoint());try await preview(value)}}}
        .confirmationDialog("用选中的进度替换当前进度？",isPresented:$confirm){Button("恢复",role:.destructive){run{
            guard let incoming,let expected else{throw ReadingStateError.invalid}
            let chapters=try await repository.libraryChapters(bookID:bookID)
            let target=try incoming.target(book:expected,chapters:chapters)
            try Task.checkCancellation()
            _=try await repository.updateReading(expected:expected,position:target,bookmark:nil)
            self.incoming=nil;self.expected=nil;message="已恢复";await onRestored()
        }}}
        .onDisappear{task?.cancel();password=""}
    }
    private func endpoint()throws->WebDAVEndpoint{try WebDAVEndpoint(address:address.trimmingCharacters(in:.whitespacesAndNewlines),username:username,password:password)}
    private func snapshot()async throws->BookProgressTransfer{
        guard let book=try await repository.libraryBook(id:bookID) else{throw ReadingStateError.invalid}
        return try BookProgressTransfer(book:book)
    }
    private func preview(_ value:BookProgressTransfer)async throws{
        guard let book=try await repository.libraryBook(id:bookID) else{throw ReadingStateError.invalid}
        let chapters=try await repository.libraryChapters(bookID:bookID)
        _=try value.target(book:book,chapters:chapters)
        try Task.checkCancellation();incoming=value;expected=book;message="已校验同一书籍与目录，请确认恢复"
    }
    private func run(_ action:@escaping @MainActor ()async throws->Void){
        guard !busy else{return};busy=true
        task=Task{@MainActor in
            defer{busy=false;task=nil}
            do{try await action()}catch is CancellationError{message="已取消"}catch{message="操作失败：书籍、目录、文件、网络不匹配或本地已修改"}
        }
    }
}
