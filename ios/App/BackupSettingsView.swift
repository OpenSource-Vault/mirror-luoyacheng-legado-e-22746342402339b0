import SwiftUI
import UniformTypeIdentifiers
import StorageCore
import SourceCore
import BackupCore
import DiagnosticsCore

private struct BackupFile:FileDocument{
    static var readableContentTypes:[UTType]{[.data]}
    var data:Data
    init(_ data:Data){self.data=data}
    init(configuration:ReadConfiguration)throws{
        guard let bytes=configuration.file.regularFileContents,bytes.count<=EncryptedBackup.maxBytes else{throw BackupError.limit}
        data=bytes
    }
    func fileWrapper(configuration:WriteConfiguration)throws->FileWrapper{FileWrapper(regularFileWithContents:data)}
}
@MainActor struct BackupSettingsView:View{
    enum Page{case home,local,dav,more}
    let repository:SourceRepository
    var page:Page = .home
    let onRestored:([SourceDocument])->Void
    @State private var file:BackupFile?
    @State private var exporting=false
    @State private var importing=false
    @State private var pending:Data?
    @State private var preview:BackupPreview?
    @State private var busy=false
    @State private var work:Task<Void,Never>?
    @State private var message=""
    @State private var address=""
    @State private var directoryAddress=""
    @State private var remoteBackups:[WebDAVBackupEntry]=[]
    @State private var username=""
    @State private var password=""
    @State private var encryptionPassword=""
    @State private var encryptExports=false
    @State private var encryptedPending:Data?
    @State private var confirmRestore=false
    @State private var confirmUpload=false
    @State private var client=WebDAVClient()
    var body:some View{
        if page == .home{
            List{
                Section{
                    NavigationLink{BackupSettingsView(repository:repository,page:.local,onRestored:onRestored)}label:{Label("本地备份",systemImage:"externaldrive")}
                    NavigationLink{BackupSettingsView(repository:repository,page:.dav,onRestored:onRestored)}label:{Label("WebDAV",systemImage:"icloud")}
                    NavigationLink{BackupSettingsView(repository:repository,page:.more,onRestored:onRestored)}label:{Label("更多",systemImage:"ellipsis.circle")}
                }
            }.listStyle(.insetGrouped).navigationTitle("备份与恢复").readerThemedNavigation()
        }else{detail}
    }
    private var detail:some View{
        Form{
            if page == .local{
                Section{
                    Button("导出备份",systemImage:"square.and.arrow.up"){run{try await export()}}.disabled(busy)
                    Button("恢复备份",systemImage:"tray.and.arrow.down"){importing=true}.disabled(busy)
                }
                encryptionSection
            }else if page == .dav{
                davSection
                encryptionSection
            }else{
                Section{
                    Button("导出恢复前安全副本",systemImage:"externaldrive.badge.checkmark"){run{let raw=try await repository.safetyBackup();file=BackupFile(try await protectedData(raw));exporting=true}}.disabled(busy)
                    NavigationLink("设置迁移"){ReaderSettingsTransferView()}
                }
                encryptionSection
            }
            if encryptedPending != nil{Section("加密备份"){Button("使用上方密码解密并预览"){run{guard let data=encryptedPending else{return};try await prepare(data,decrypt:true)}}.disabled(busy);Button("取消解密"){encryptedPending=nil}}}
            if let preview{previewSection(preview)}
            if busy{ProgressView();Button("取消操作",role:.cancel){work?.cancel()}}
            if !message.isEmpty{Text(message).font(.caption)}
        }.navigationTitle(LocalizedStringKey(page == .local ? "本地备份":page == .dav ? "WebDAV":"更多")).readerThemedNavigation()
        .fileExporter(isPresented:$exporting,document:file,contentType:.data,defaultFilename:"阅读-\(UUID().uuidString.prefix(8)).readerbackup"){result in
            file=nil
            if case .success=result{message="已导出备份"}else{message="导出取消或失败"}
        }
        .fileImporter(isPresented:$importing,allowedContentTypes:[.data]){result in
            run{
                let url=try result.get()
                let scoped=url.startAccessingSecurityScopedResource();defer{if scoped{url.stopAccessingSecurityScopedResource()}}
                let handle=try FileHandle(forReadingFrom:url);defer{try? handle.close()}
                let data=try handle.read(upToCount:EncryptedBackup.maxBytes+1) ?? Data()
                try await prepare(data)
            }
        }
        .confirmationDialog("替换当前数据库数据？",isPresented:$confirmRestore,titleVisibility:.visible){
            Button("确认恢复",role:.destructive){run{try await restore()}}
        }message:{Text("将替换书源、书架、订阅等数据库内容并清除脚本状态。恢复前自动写入本地安全副本。不合并，不修改 Keychain。")}
        .confirmationDialog(encryptExports ? "上传加密备份至该服务器？":"上传未加密备份至该服务器？",isPresented:$confirmUpload,titleVisibility:.visible){
            Button("上传新文件"){run{try await upload()}}
        }message:{Text("确认信任服务器。书源内可能含私密字段，不上传已有登录会话；不会主动覆盖已有文件。")}
        .onDisappear{work?.cancel();password="";username="";encryptionPassword="";encryptedPending=nil}
    }
    private var encryptionSection:some View{
        Section("备份密码"){
            Toggle("加密导出",isOn:$encryptExports).disabled(busy)
            if encryptExports || encryptedPending != nil{SecureField("密码（至少12 UTF-8 字节）",text:$encryptionPassword).textContentType(.password).disabled(busy)}
        }
    }
    private var davSection:some View{
        Section("WebDAV（手动）"){
            TextField("HTTPS 完整 .readerbackup 文件地址",text:$address).textInputAutocapitalization(.never).autocorrectionDisabled()
            TextField("用户名",text:$username).textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField("密码或应用专用密码",text:$password)
            TextField("HTTPS 备份目录（以 / 结尾）",text:$directoryAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("列出云端备份"){run{
                remoteBackups=[]
                let directory=try WebDAVDirectory(address:directoryAddress.trimmingCharacters(in:.whitespacesAndNewlines),username:username,password:password)
                remoteBackups=try await client.list(directory);message="找到 \(remoteBackups.count) 个备份"
            }}
            ForEach(remoteBackups){item in Button{address=item.url.absoluteString}label:{VStack(alignment:.leading){Text(item.name);Text(item.modified).font(.caption)}}}
            Button("检查文件地址"){run{
                let exists=try await client.probe(endpoint());message=exists ? "文件存在，可下载":"服务器返回 404；未验证写权限"
            }}
            Button("上传新备份并回读校验"){confirmUpload=true}
            Button("下载备份并预览"){run{let data=try await client.download(endpoint());try await prepare(data)}}
        }.disabled(busy)
    }
    private func previewSection(_ value:BackupPreview)->some View{
        Section("恢复预览"){
            LabeledContent("来源",value:"\(value.summary.sources)")
            LabeledContent("书籍 / 章节",value:"\(value.summary.books) / \(value.summary.chapters)")
            LabeledContent("已保存正文 / 图片",value:"\(value.summary.savedBodies) / \(value.summary.images)")
            LabeledContent("订阅文章",value:"\(value.summary.articles)")
            Text("SHA-256：\(value.incomingDigest)").font(.caption.monospaced()).textSelection(.enabled)
            Button("恢复此备份",role:.destructive){confirmRestore=true}.disabled(busy)
            Button("取消预览"){pending=nil;preview=nil}.disabled(busy)
        }
    }
    private func endpoint()throws->WebDAVEndpoint{try WebDAVEndpoint(address:address.trimmingCharacters(in:.whitespacesAndNewlines),username:username,password:password)}
    private func run(_ operation:@escaping @MainActor ()async throws->Void){
        guard !busy else{return};busy=true;message=""
        work=Task{@MainActor in
            defer{busy=false;work=nil}
            do{try await operation();await DiagnosticsJournal.shared.record(.backupOK)}catch is CancellationError{message="操作已取消";await DiagnosticsJournal.shared.record(.backupCancelled)}catch{message="备份操作失败，请检查文件、容量或服务器响应";await DiagnosticsJournal.shared.record(.backupFailed)}
        }
    }
    private func protectedData(_ raw:Data)async throws->Data{
        guard encryptExports else{return raw}
        let password=encryptionPassword
        return try await Task.detached(priority:.userInitiated){try EncryptedBackup.seal(raw,password:password)}.value
    }
    private func export()async throws{let raw=try await repository.exportBackup();file=BackupFile(try await protectedData(raw));exporting=true}
    private func prepare(_ input:Data,decrypt:Bool=false)async throws{
        pending=nil;preview=nil
        var data=input
        if EncryptedBackup.isEncrypted(input){
            try EncryptedBackup.validateTransport(input)
            encryptedPending=input
            guard decrypt else{message="请输入备份密码后解密";return}
            let password=encryptionPassword
            data=try await Task.detached(priority:.userInitiated){try EncryptedBackup.open(input,password:password)}.value
        }
        try Task.checkCancellation();encryptedPending=nil
        let value=try await repository.previewBackup(data)
        try Task.checkCancellation()
        pending=data;preview=value;message="完整性和数据关系校验通过"
    }
    private func restore()async throws{
        guard let data=pending,let preview else{throw BackupError.invalid}
        let updated=try await repository.restoreBackup(data,preview:preview)
        pending=nil;self.preview=nil;await DiagnosticsJournal.shared.record(.restoreOK);onRestored(updated)
    }
    private func upload()async throws{
        let target=try endpoint()
        let raw=try await repository.exportBackup()
        let data=try await protectedData(raw)
        try Task.checkCancellation()
        try await client.uploadNew(data,to:target)
        message="上传成功，回读 SHA-256 一致"
    }
}
