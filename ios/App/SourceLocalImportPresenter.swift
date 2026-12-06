// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import SourceCore
import StorageCore

/// Retain access from the actual delegate callback until the read/preview
/// session ends. asCopy also allows providers to deliver a sandbox copy.
final class SourceImportFile:Identifiable{
    let id=UUID()
    let url:URL
    private let scoped:Bool
    init(url:URL){
        self.url=url
        scoped=url.startAccessingSecurityScopedResource()
    }
    deinit{if scoped{url.stopAccessingSecurityScopedResource()}}
}

/// A real UIKit Files picker, not another nested SwiftUI fileImporter.
/// Only the delegate can hand a file to the import coordinator.
@MainActor private struct SourceFilePicker:UIViewControllerRepresentable{
    let onPick:(SourceImportFile)->Void
    let onCancel:()->Void
    func makeCoordinator()->Coordinator{Coordinator(onPick:onPick,onCancel:onCancel)}
    func makeUIViewController(context:Context)->UIDocumentPickerViewController{
        // Some file providers identify .json as generic text/data; allow those
        // to be selected, then validate the content using the actual codec.
        let picker=UIDocumentPickerViewController(forOpeningContentTypes:[.json,.plainText,.text,.data],asCopy:true)
        picker.allowsMultipleSelection=false
        picker.delegate=context.coordinator
        picker.shouldShowFileExtensions=true
        return picker
    }
    func updateUIViewController(_ controller:UIDocumentPickerViewController,context:Context){}
    @MainActor final class Coordinator:NSObject,UIDocumentPickerDelegate{
        let onPick:(SourceImportFile)->Void
        let onCancel:()->Void
        private var finished=false
        init(onPick:@escaping(SourceImportFile)->Void,onCancel:@escaping()->Void){
            self.onPick=onPick;self.onCancel=onCancel
        }
        func documentPicker(_ controller:UIDocumentPickerViewController,didPickDocumentsAt urls:[URL]){
            guard !finished else{return};finished=true
            guard let url=urls.first else{onCancel();return}
            onPick(SourceImportFile(url:url))
        }
        func documentPickerWasCancelled(_ controller:UIDocumentPickerViewController){
            guard !finished else{return};finished=true;onCancel()
        }
    }
}

/// Keep the picker and preview separate, only transitioning on actual sheet
/// dismissal. Cancellation is silent, and results are delivered only after
/// preview dismissal. Manager and root use exactly the same component.
@MainActor private struct SourceLocalImportPresenter:ViewModifier{
    @Binding var isPresented:Bool
    @Binding var externalFile:SourceImportFile?
    let repository:SourceRepository
    let preferredKind:SourceKind?
    let onSave:(ManagedImportResult)->Void
    @State private var selectedFile:SourceImportFile?
    @State private var activeFile:SourceImportFile?
    @State private var pendingResult:ManagedImportResult?
    @State private var retry=false

    func body(content:Content)->some View{
        content
            .sheet(isPresented:$isPresented,onDismiss:pickerDismissed){
                SourceFilePicker(onPick:{file in selectedFile=file;isPresented=false},
                                 onCancel:{isPresented=false})
                    .presentationDetents([.large])
            }
            .sheet(item:$activeFile,onDismiss:sessionDismissed){file in
                SourceLocalImportSession(file:file,repository:repository,preferredKind:preferredKind,
                    onSave:{pendingResult=$0},onRetry:{retry=true;activeFile=nil})
            }
            .onChange(of:externalFile?.id,initial:true){_,_ in acceptExternal()}
    }
    private func pickerDismissed(){
        if let file=selectedFile{selectedFile=nil;activeFile=file}
        else{acceptExternal()}
    }
    private func acceptExternal(){
        guard !isPresented,activeFile==nil,let file=externalFile else{return}
        externalFile=nil;activeFile=file
    }
    private func sessionDismissed(){
        if let result=pendingResult{pendingResult=nil;onSave(result)}
        if retry{retry=false;isPresented=true}
        else{acceptExternal()}
    }
}

extension View{
    @MainActor func sourceLocalImporter(isPresented:Binding<Bool>,
        externalFile:Binding<SourceImportFile?> = .constant(nil),repository:SourceRepository,
        preferredKind:SourceKind?,onSave:@escaping(ManagedImportResult)->Void)->some View{
        modifier(SourceLocalImportPresenter(isPresented:isPresented,externalFile:externalFile,
            repository:repository,preferredKind:preferredKind,onSave:onSave))
    }
}

@MainActor private struct SourceLocalImportSession:View{
    let file:SourceImportFile
    let repository:SourceRepository
    let preferredKind:SourceKind?
    let onSave:(ManagedImportResult)->Void
    let onRetry:()->Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.readerChrome) private var chrome
    @State private var documents:[SourceDocument]=[]
    @State private var preview:OriginalSourceImport?
    @State private var manifest:[String]?
    @State private var failure:String?
    @State private var loading=true
    @State private var started=false
    private var bookCount:Int{documents.filter{$0.kind == .book}.count}
    private var rssCount:Int{documents.count-bookCount}

    var body:some View{
        Group{
            if let preview{
                OriginalSourceImportView(preview:preview,repository:repository,onSave:onSave)
            }else if let manifest{
                NetworkSourceImportView(repository:repository,originalKind:preferredKind,
                    initialManifest:manifest,onSave:onSave)
            }else{
                preparation
            }
        }
        .task{if !started{started=true;await readFile()}}
    }

    private var preparation:some View{
        NavigationStack{
            VStack(spacing:18){
                Image(systemName:"doc.text").font(.system(size:36)).foregroundStyle(chrome.accent)
                Text(file.url.lastPathComponent).font(.headline).multilineTextAlignment(.center)
                if loading{
                    ProgressView("正在读取并验证文件…")
                    Text("仅解析文件，不运行规则，也不访问网络。").font(.caption).foregroundStyle(.secondary)
                }else if let failure{
                    Text(failure).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("重新选择文件",action:onRetry).buttonStyle(.borderedProminent)
                }else{
                    typeOptions
                }
                Spacer()
            }.padding(24).frame(maxWidth:.infinity).background{ReaderPageBackground()}
                .navigationTitle("本地导入").navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(chrome.header,for:.navigationBar).toolbarBackground(.visible,for:.navigationBar)
                .toolbarColorScheme(chrome.darkHeader ? .dark:.light,for:.navigationBar)
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}}}
        }
    }
    private var typeOptions:some View{
        VStack(spacing:12){
            Text("文件包含 \(bookCount) 条书源和 \(rssCount) 条订阅源。请选择要预览的类型。").font(.subheadline)
            if bookCount>0{Button("预览书源（\(bookCount)）"){choose(.book)}.buttonStyle(.bordered)}
            if rssCount>0{Button("预览订阅源（\(rssCount)）"){choose(.rss)}.buttonStyle(.bordered)}
            if bookCount>0 && rssCount>0{
                Button("预览全部来源"){choose(nil)}.buttonStyle(.borderedProminent)
            }
        }
    }
    private func readFile()async{
        do{
            let payload=try await repository.readSourcePayload(file.url)
            try Task.checkCancellation()
            switch payload{
            case .manifest(let urls):manifest=urls
            case .documents(let values):
                documents=values
                let kinds=Set(values.map(\.kind))
                if kinds.count==1,let only=kinds.first,preferredKind==nil || preferredKind==only{
                    preview=try await repository.previewSourceDocuments(values,kind:only)
                }
            }
            loading=false
        }catch is CancellationError{}catch{
            failure="读取或解析失败："+error.localizedDescription
            loading=false
        }
    }
    private func choose(_ kind:SourceKind?){
        guard !loading else{return};loading=true
        Task{@MainActor in
            defer{loading=false}
            do{preview=try await repository.previewSourceDocuments(documents,kind:kind)}
            catch{failure="生成导入预览失败："+error.localizedDescription}
        }
    }
}
