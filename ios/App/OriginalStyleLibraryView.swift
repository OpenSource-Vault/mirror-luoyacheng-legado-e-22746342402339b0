// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers
import TypographyCore

struct OriginalStyleLibraryView:View{
    @Binding var preferences:ReadingPreferences
    let shareLayout:Bool
    var presentedAsSheet=true
    @Environment(\.dismiss) private var dismiss
    @AppStorage("reader.ccssne.customReadStyles") private var stored=Data()
    @State private var styles:[OriginalStyleExchange.Style]=[]
    @State private var name=""
    @State private var saving=false
    @State private var importing=false
    @State private var exporting=false
    @State private var exportFile=SourceJSONFile()
    @State private var message=""
    var body:some View{
        if presentedAsSheet{NavigationStack{content}}else{content}
    }
    private var content:some View{
            List{
                Section("默认样式"){
                    ForEach(OriginalReaderStyle.defaults){style in
                        Button{preferences=style.applying(to:preferences,shareLayout:shareLayout);dismiss()}label:{HStack{Text(style.name);Spacer();RoundedRectangle(cornerRadius:10).fill(Color(cgColor:ReadingPreferences.rgb(style.background)!)).frame(width:68,height:40).overlay{Text("阅读").foregroundStyle(Color(cgColor:ReadingPreferences.rgb(style.foreground)!))};if preferences.originalStyleName==style.name{Image(systemName:"checkmark")}}}.buttonStyle(.plain)
                    }
                }
                Section("自定义样式"){
                    ForEach(styles){style in
                        Button{do{preferences=try style.applying(to:preferences,shareLayout:shareLayout);dismiss()}catch{message=error.localizedDescription}}label:{HStack{Text(style.name);Spacer();if preferences.originalStyleName==style.name{Image(systemName:"checkmark")}}}
                        .swipeActions{Button("删除",role:.destructive){save(styles.filter{$0.id != style.id})}}
                    }
                    Button("保存当前样式"){name=preferences.originalStyleName ?? "";saving=true}
                }
                if !message.isEmpty{Text(message).font(.caption)}
            }.listStyle(.insetGrouped).navigationTitle("文字背景样式").readerThemedNavigation()
            .toolbar{if presentedAsSheet{ToolbarItem(placement:.cancellationAction){Button("关闭"){dismiss()}}};ToolbarItem(placement:.topBarTrailing){Menu{
                Button("导入"){importing=true}
                Button("导出"){do{exportFile=SourceJSONFile(data:try OriginalStyleExchange.encode(styles));exporting=true}catch{message=error.localizedDescription}}.disabled(styles.isEmpty)
                Button("保存"){name=preferences.originalStyleName ?? "";saving=true}
            }label:{Image(systemName:"ellipsis")}}}
            .alert("保存样式",isPresented:$saving){TextField("样式名称",text:$name);Button("保存"){do{let style=try OriginalStyleExchange.Style.capture(preferences,name:name);save(styles.filter{$0.name != style.name}+[style])}catch{message=error.localizedDescription}};Button("取消",role:.cancel){}}
            .fileImporter(isPresented:$importing,allowedContentTypes:[.json,.plainText,.data]){result in
                do{let url=try result.get(),access=url.startAccessingSecurityScopedResource();defer{if access{url.stopAccessingSecurityScopedResource()}}
                    guard (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max)<=256*1024 else{throw OriginalStyleExchange.Failure.limit}
                    let values=try OriginalStyleExchange.decode(Data(contentsOf:url)),names=Set(values.map(\.name));save(styles.filter{!names.contains($0.name)}+values)
                }catch{message=error.localizedDescription}
            }
            .fileExporter(isPresented:$exporting,document:exportFile,contentType:.json,defaultFilename:"readConfig"){result in if case .failure(let error)=result{message=error.localizedDescription}}
            .task{if !stored.isEmpty{do{styles=try OriginalStyleExchange.decode(stored)}catch{message=error.localizedDescription}}}
    }
    private func save(_ values:[OriginalStyleExchange.Style]){
        do{stored=values.isEmpty ? Data():try OriginalStyleExchange.encode(values);styles=values}catch{message=error.localizedDescription}
    }
}
