// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers
import SourceCore
import StorageCore
import BookSearchCore
import SigmaCore

@MainActor struct LocalBookImportHub:View{
    let repository:SourceRepository
    @Environment(\.dismiss) private var dismiss
    @State private var route:Route?
    private enum Route:String,Identifiable{case localTXT,localEPUB,remoteTXT,remoteEPUB;var id:String{rawValue}}
    var body:some View{
        NavigationStack{
            List{
                Section("本地导入"){
                    Button("导入 TXT",systemImage:"doc.text"){route = .localTXT}
                    Button("导入 EPUB",systemImage:"book"){route = .localEPUB}
                }
                Section("网络导入"){
                    Button("网络 TXT",systemImage:"globe"){route = .remoteTXT}
                    Button("网络 EPUB",systemImage:"globe"){route = .remoteEPUB}
                }
            }.navigationTitle("导入").readerThemedNavigation()
                .toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}}}
                .sheet(item:$route){item in
                    switch item{
                    case .localTXT:TXTImportView(repository:repository,localOnly:true)
                    case .localEPUB:EPUBImportView(repository:repository,localOnly:true)
                    case .remoteTXT:TXTImportView(repository:repository,networkOnly:true)
                    case .remoteEPUB:EPUBImportView(repository:repository,networkOnly:true)
                    }
                }
        }
    }
}
@MainActor struct ShelfExchangeHub:View{
    let records:[SourceDocument]
    let repository:SourceRepository
    let transport:AnonymousSearchTransport
    let group:String?
    let books:[LibraryRecord]
    @Environment(\.dismiss) private var dismiss
    @State private var importing=false
    @State private var exporting=false
    @State private var file=SourceJSONFile()
    @State private var error:String?
    var body:some View{
        NavigationStack{
            List{
                Button("导入书架 / 书单",systemImage:"square.and.arrow.down"){importing=true}
                Button("导出当前书架 / 书单",systemImage:"square.and.arrow.up"){
                    do{file=SourceJSONFile(data:try OriginalShelfEntry.encode(books));exporting=true}
                    catch{self.error=error.localizedDescription}
                }.disabled(books.isEmpty)
                Text("原版书单 JSON 只包含书名、作者、简介。导入会重新查找书源，不包含正文、书签、进度或完整备份。").font(.caption).foregroundStyle(.secondary)
            }.navigationTitle("书架 / 书单").readerThemedNavigation()
                .toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}}}
                .sheet(isPresented:$importing){OriginalShelfImportView(records:records,repository:repository,transport:transport,group:group)}
                .fileExporter(isPresented:$exporting,document:file,contentType:.json,defaultFilename:"books.json"){result in
                    if case .failure(let failure)=result{error=failure.localizedDescription}
                }
                .alert("导出失败",isPresented:Binding(get:{error != nil},set:{if !$0{error=nil}})){Button("确定"){error=nil}}message:{Text(error ?? "")}
        }
    }
}
