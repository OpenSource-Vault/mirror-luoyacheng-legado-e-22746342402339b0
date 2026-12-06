// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import PhotosUI
import CoreImage
import SourceCore
import StorageCore
import NetworkCore

@MainActor struct SourceQRImportView:View{
    let repository:SourceRepository
    var originalKind:SourceKind?=nil
    let onSave:(ManagedImportResult)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var photo:PhotosPickerItem?
    @State private var camera=false
    @State private var codes:[String]=[]
    @State private var preview:[SourceDocument]=[]
    @State private var originalPreview:ImportPreviewTarget?
    @State private var completedPreview:ManagedImportResult?
    @State private var pendingCameraCode:String?
    @State private var manifest:[String]=[]
    @State private var address:String?
    @State private var passphrase:SourceSharePassphrase.Value?
    @State private var replace=false
    @State private var saving=false
    @State private var error:String?
    var body:some View{
        NavigationStack{
            Form{
                PhotosPicker(selection:$photo,matching:.images){Label("从相册选择二维码",systemImage:"qrcode.viewfinder")}.disabled(saving)
                Button("实时扫描二维码",systemImage:"camera"){camera=true}.disabled(saving)
                Text("支持相册与实时扫描普通 JSON、HTTPS 地址或阅读分享口令；不自动联网或执行脚本。").font(.caption)
                ForEach(Array(codes.enumerated()),id:\.offset){item in
                    Button{select(item.element)}label:{Text(String(item.element.prefix(100))).lineLimit(2)}
                }
                if let address{
                    NavigationLink("预览网络书源"){
                        NetworkSourceImportView(repository:repository,initialAddress:address,passphrase:passphrase,originalKind:originalKind){result in onSave(result);dismiss()}
                    }
                }
                if !manifest.isEmpty{NavigationLink("导入书源集合"){NetworkSourceImportView(repository:repository,originalKind:originalKind,initialManifest:manifest){result in onSave(result);dismiss()}}}
                if originalKind == nil,!preview.isEmpty{
                    Section("JSON 预览 · \(preview.count) 条"){
                        ForEach(Array(preview.prefix(20).enumerated()),id:\.offset){item in Text(item.element.name)}
                        Toggle("覆盖同地址来源",isOn:$replace)
                        Button("确认导入"){save()}.disabled(saving)
                    }
                }
            }.navigationTitle("二维码导入").readerThemedNavigation()
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("关闭"){dismiss()}.disabled(saving)}}
                .sheet(item:$originalPreview,onDismiss:{
                    if let result=completedPreview{completedPreview=nil;onSave(result);dismiss()}
                }){target in OriginalSourceImportView(preview:target.preview,repository:repository){completedPreview=$0}}
                .sheet(isPresented:$camera,onDismiss:{if let value=pendingCameraCode{pendingCameraCode=nil;codes=[value];select(value)}}){LiveSourceScanner{value in pendingCameraCode=value;camera=false}}
                .task(id:photo){await scan()}
                .alert("二维码导入",isPresented:Binding(get:{error != nil},set:{if !$0{error=nil}})){Button("确定"){error=nil}}message:{Text(error ?? "")}
        }.interactiveDismissDisabled(saving)
    }
    private func scan()async{
        codes=[];preview=[];address=nil;passphrase=nil;manifest=[];originalPreview=nil
        guard let photo else{return}
        do{
            guard let data=try await photo.loadTransferable(type:Data.self),data.count<=16*1024*1024,
                  let image=CIImage(data:data),image.extent.width.isFinite,image.extent.height.isFinite,
                  image.extent.width>0,image.extent.height>0,image.extent.width*image.extent.height<=40_000_000,
                  let detector=CIDetector(ofType:CIDetectorTypeQRCode,context:nil,options:[CIDetectorAccuracy:CIDetectorAccuracyHigh])
            else{throw SourceEditError.invalid}
            let values=detector.features(in:image).compactMap{($0 as? CIQRCodeFeature)?.messageString}.filter{!$0.isEmpty && $0.utf8.count<=1024*1024}
            try Task.checkCancellation()
            var seen=Set<String>()
            codes=Array(values.filter{seen.insert($0).inserted}.prefix(32))
            if codes.count==1,let code=codes.first{select(code)}
            if codes.isEmpty{error="未找到可识别的二维码"}
        }catch is CancellationError{}catch{self.error="无法读取二维码图片或图片超过限制"}
    }
    private func select(_ text:String){
        preview=[];address=nil;passphrase=nil;manifest=[];originalPreview=nil
        let value=text.trimmingCharacters(in:.whitespacesAndNewlines)
        if value.contains(SourceSharePassphrase.prefix){
            do{
                let decoded=try SourceSharePassphrase.decode(value)
                guard decoded.kind.sourceKind != nil,let url=URL(string:decoded.url),HTTPSOrigin(url) != nil else{self.error="此口令类型或地址暂不支持";return}
                passphrase=decoded;address=decoded.url
            }catch SourceSharePassphrase.Failure.expired{self.error="分享口令已过期"}
            catch{self.error="分享口令格式无效"}
            return
        }
        if let url=URL(string:value),HTTPSOrigin(url) != nil{address=value;return}
        do{
            let data=Data(value.utf8)
            let documents:[SourceDocument]
            switch try SourceImportPayload.decode(data){
            case .manifest(let urls):manifest=urls;return
            case .documents(let rows):documents=rows
            }
            if let kind=originalKind{
                Task{@MainActor in
                    do{originalPreview=ImportPreviewTarget(preview:try OriginalSourceImport(incoming:documents,current:try await repository.load(),kind:kind))}
                    catch{self.error=error.localizedDescription}
                }
            }else{preview=documents}
        }catch{self.error="二维码不是普通书源 JSON 或 HTTPS 地址"}
    }
    private func save(){
        let documents=preview,mode:SourceImportMode=replace ? .replaceExisting:.keepExisting
        guard !documents.isEmpty,!saving else{return}
        saving=true
        Task{@MainActor in
            defer{saving=false}
            do{onSave(try await repository.importPreview(documents,mode:mode));dismiss()}
            catch{self.error="导入失败"}
        }
    }
}
