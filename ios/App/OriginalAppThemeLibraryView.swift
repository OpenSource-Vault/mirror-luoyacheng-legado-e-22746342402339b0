// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import TypographyCore
import UniformTypeIdentifiers

struct OriginalAppThemeLibraryView:View{
    let currentDay:OriginalAppTheme
    let currentNight:OriginalAppTheme
    let apply:(OriginalAppTheme)->Void
    var embedded=false
    @Environment(\.dismiss) private var dismiss
    @AppStorage("reader.ccssne.customAppThemes") private var saved=Data()
    @State private var themes:[OriginalAppTheme]=[]
    @State private var name=""
    @State private var night=false
    @State private var naming=false
    @State private var importing=false
    @State private var exporting=false
    @State private var document=SourceJSONFile()
    @State private var message=""
    var body:some View{
        if embedded{themeList}else{NavigationStack{themeList}}
    }
    private var themeList:some View{
            List{
                Section("默认主题"){ForEach(OriginalAppTheme.defaults){theme in row(theme)}}
                Section("自定义主题"){
                    ForEach(themes){theme in row(theme).swipeActions{Button("删除",role:.destructive){persist(themes.filter{$0.id != theme.id})}}}
                    Button("保存日间主题"){night=false;name="";naming=true}
                    Button("保存夜间主题"){night=true;name="";naming=true}
                }
                if !message.isEmpty{Text(message).font(.caption)}
            }.listStyle(.insetGrouped).navigationTitle("主题列表").readerThemedNavigation()
            .toolbar{
                if !embedded{ToolbarItem(placement:.cancellationAction){Button("关闭"){dismiss()}}}
                ToolbarItem(placement:.topBarTrailing){Menu{
                    Button("导入主题"){importing=true}
                    Button("导出主题"){do{document=SourceJSONFile(data:try OriginalAppThemeExchange.encode(themes));exporting=true}catch{message=error.localizedDescription}}.disabled(themes.isEmpty)
                }label:{Image(systemName:"ellipsis")}}
            }
            .alert("保存主题",isPresented:$naming){TextField("主题名称",text:$name);Button("保存"){saveCurrent()};Button("取消",role:.cancel){}}
            .fileImporter(isPresented:$importing,allowedContentTypes:[.json,.plainText,.data]){result in
                do{let url=try result.get(),access=url.startAccessingSecurityScopedResource();defer{if access{url.stopAccessingSecurityScopedResource()}}
                    guard (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max)<=OriginalAppThemeExchange.maxBytes else{throw OriginalAppThemeExchange.Failure.limit}
                    let incoming=try OriginalAppThemeExchange.decode(Data(contentsOf:url)),ids=Set(incoming.map(\.id))
                    persist(themes.filter{!ids.contains($0.id)}+incoming)
                }catch{message=error.localizedDescription}
            }
            .fileExporter(isPresented:$exporting,document:document,contentType:.json,defaultFilename:"themeConfig"){result in if case .failure(let error)=result{message=error.localizedDescription}}
            .task{if !saved.isEmpty{do{themes=try OriginalAppThemeExchange.decode(saved)}catch{message=error.localizedDescription}}}
    }
    private func row(_ theme:OriginalAppTheme)->some View{
        Button{apply(theme);dismiss()}label:{
            HStack{VStack(alignment:.leading){Text(theme.name);Text(theme.night ? "夜间":"日间").font(.caption).foregroundStyle(.secondary)};Spacer()
                let colors=[theme.primary,theme.accent,theme.background,theme.bottom]
                ForEach(colors.indices,id:\.self){index in Circle().fill(Color(cgColor:ReadingPreferences.rgb(colors[index])!)).frame(width:22,height:22)}
            }
        }.buttonStyle(.plain)
    }
    private func saveCurrent(){
        let source=night ? currentNight:currentDay
        do{let theme=try OriginalAppThemeExchange.validate(source.renamed(name))
            persist(themes.filter{$0.id != theme.id}+[theme])
        }catch{message=error.localizedDescription}
    }
    private func persist(_ values:[OriginalAppTheme]){
        do{saved=try OriginalAppThemeExchange.encode(values);themes=values}catch{message=error.localizedDescription}
    }
}
