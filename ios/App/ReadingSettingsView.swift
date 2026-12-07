import SwiftUI
import TypographyCore
import UIKit
import ContentCore

struct ReadingSettingsView:View{
    @Binding var preferences:ReadingPreferences
    @Binding var conversion:ChineseConversion
    init(preferences:Binding<ReadingPreferences>,conversion:Binding<ChineseConversion> = .constant(.original)){_preferences=preferences;_conversion=conversion}
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @AppStorage("reader.ccssne.shareLayout") private var shareLayout=true
    @State private var styleLibrary=false
    @State private var backgroundLibrary=false
    private let fonts:[ReaderFont:String]=[.sans:"黑体",.serif:"宋体",.bold:"加粗黑体"]
    private let themes:[ReaderTheme:String]=[.system:"跟随系统",.paper:"白纸",.sepia:"米黄",.green:"护眼绿",.dark:"夜间",.custom:"自定义"]
    var body:some View{
        NavigationStack{
            Form{
                Section("字体"){
                    Picker("字体",selection:$preferences.font){ForEach(ReaderFont.allCases,id:\.self){Text(fonts[$0] ?? $0.rawValue).tag($0)}}
                    NavigationLink("系统字体映射"){
                        SystemFontPicker(selected:$preferences.systemFontName)
                    }
                    if let name=preferences.systemFontName{Text(name).font(.caption);Button("使用内置字体"){preferences.systemFontName=nil}}
                    slider("字号",value:$preferences.fontSize,range:12...40)
                    NavigationLink("正文排版"){
                        Form{
                            ReaderNumberRow(title:"行距",value:$preferences.lineSpacing,range:0...40)
                            ReaderNumberRow(title:"段距",value:$preferences.paragraphSpacing,range:0...40)
                            ReaderNumberRow(title:"字间距",value:layout(\.letterSpacing),range:0...12,step:0.1)
                            ReaderNumberRow(title:"段首缩进（字）",value:layout(\.indent),range:0...4)
                            Toggle("两端对齐",isOn:layout(\.justify));Toggle("下划线",isOn:layout(\.underline))
                        }.navigationTitle("正文排版").readerThemedNavigation()
                    }
                    Picker("简繁转换",selection:$conversion){Text("原文").tag(ChineseConversion.original);Text("简体").tag(ChineseConversion.simplified);Text("繁体").tag(ChineseConversion.traditional)}
                    NavigationLink("边距"){OriginalReaderPaddingView(preferences:$preferences)}
                    NavigationLink("信息"){OriginalReaderTipsView(preferences:$preferences)}
                }
                Section("翻页动画"){Picker("翻页动画",selection:layout(\.animation)){ForEach(OriginalPageAnimation.allCases,id:\.self){Text($0.title).tag($0)}}}
                Section("文字背景样式"){
                    Toggle("共用排版",isOn:$shareLayout)
                    Button("样式库"){styleLibrary=true}
                    Button("背景图片"){backgroundLibrary=true}
                    if preferences.backgroundAsset != nil{ReaderNumberRow(title:"背景不透明度",value:Binding(get:{preferences.backgroundOpacity},set:{preferences.backgroundAlpha=$0}),range:0...1,step:0.05);Button("移除背景图片"){preferences.backgroundAsset=nil}}
                }
                Section("主题"){
                    Picker("阅读背景",selection:Binding(get:{preferences.theme},set:{preferences.theme=$0;preferences.originalStyleName=nil})){ForEach(ReaderTheme.allCases,id:\.self){Text(themes[$0] ?? $0.rawValue).tag($0)}}
                    if preferences.theme == .custom{
                        TextField("背景色 HEX",text:$preferences.customBackground).autocorrectionDisabled().textInputAutocapitalization(.characters)
                        TextField("文字色 HEX",text:$preferences.customForeground).autocorrectionDisabled().textInputAutocapitalization(.characters)
                        if ReadingPreferences.rgb(preferences.customBackground)==nil || ReadingPreferences.rgb(preferences.customForeground)==nil{Text("请输入六位十六进制颜色；无效值使用默认颜色。").font(.caption)}
                    }
                    let palette=preferences.palette(dark:scheme == .dark)
                    Text("阅读是一场与文字的相遇。\n\n这是一段排版预览。")
                        .font(.custom(preferences.resolvedFontName,size:CGFloat(preferences.validated.fontSize)))
                        .lineSpacing(CGFloat(preferences.validated.lineSpacing))
                        .foregroundStyle(Color(cgColor:palette.foreground))
                        .padding(CGFloat(preferences.validated.margin)).frame(maxWidth:.infinity,alignment:.leading)
                        .background{ZStack{Color(cgColor:palette.background);if let asset=preferences.backgroundAsset{Image(asset).resizable().scaledToFill().opacity(preferences.backgroundOpacity).clipped()}}.clipped()}
                }
                Button("应用纯白缩进模板"){preferences = .whiteIndented}
            }.sheet(isPresented:$styleLibrary){OriginalStyleLibraryView(preferences:$preferences,shareLayout:shareLayout)}
            .sheet(isPresented:$backgroundLibrary){NavigationStack{ScrollView{LazyVGrid(columns:[GridItem(.adaptive(minimum:100))]){ForEach(OriginalReaderStyle.backgrounds){item in Button{preferences.backgroundAsset=item.asset;backgroundLibrary=false}label:{VStack{Image(item.asset).resizable().scaledToFill().frame(height:120).clipped();Text(item.name).font(.caption)}}.buttonStyle(.plain)}}.padding()}.navigationTitle("背景图片").readerThemedNavigation().toolbar{ToolbarItem(placement:.cancellationAction){Button("关闭"){backgroundLibrary=false}}}}}
            .navigationTitle("界面").readerThemedNavigation().toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){preferences=preferences.validated;dismiss()}}}
        }
    }
    private func layout<T>(_ key:WritableKeyPath<OriginalReaderLayout,T>)->Binding<T>{Binding(get:{preferences.layout[keyPath:key]},set:{var next=preferences.layout;next[keyPath:key]=$0;preferences.layout=next})}
    private func slider(_ title:String,value:Binding<Double>,range:ClosedRange<Double>)->some View{
        ReaderNumberRow(title:title,value:value,range:range,step:0.5)
    }
}
