import SwiftUI
import TypographyCore
import UIKit

struct ReadingSettingsView:View{
    @Binding var preferences:ReadingPreferences
    @Environment(\.dismiss) private var dismiss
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
                    slider("行距",value:$preferences.lineSpacing,range:0...24)
                    slider("段距",value:$preferences.paragraphSpacing,range:0...24)
                    slider("边距",value:$preferences.margin,range:8...40)
                }
                Section("阅读操作"){
                    ReaderInteractionSettings(value:Binding(get:{preferences.controls},set:{preferences.controls=$0}))
                }
                Section("主题"){
                    Picker("阅读背景",selection:$preferences.theme){ForEach(ReaderTheme.allCases,id:\.self){Text(themes[$0] ?? $0.rawValue).tag($0)}}
                    if preferences.theme == .custom{
                        TextField("背景色 HEX",text:$preferences.customBackground).autocorrectionDisabled().textInputAutocapitalization(.characters)
                        TextField("文字色 HEX",text:$preferences.customForeground).autocorrectionDisabled().textInputAutocapitalization(.characters)
                        if ReadingPreferences.rgb(preferences.customBackground)==nil || ReadingPreferences.rgb(preferences.customForeground)==nil{Text("请输入六位十六进制颜色；无效值使用默认颜色。").font(.caption)}
                    }
                    let palette=preferences.palette(dark:false)
                    Text("阅读是一场与文字的相遇。\n\n这是一段排版预览。")
                        .font(.custom(preferences.resolvedFontName,size:CGFloat(preferences.validated.fontSize)))
                        .lineSpacing(CGFloat(preferences.validated.lineSpacing))
                        .foregroundStyle(Color(cgColor:palette.foreground))
                        .padding(CGFloat(preferences.validated.margin)).frame(maxWidth:.infinity,alignment:.leading)
                        .background(Color(cgColor:palette.background))
                }
                Button("恢复默认设置"){preferences=ReadingPreferences()}
            }.navigationTitle("阅读设置").toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){preferences=preferences.validated;dismiss()}}}
        }
    }
    private func slider(_ title:String,value:Binding<Double>,range:ClosedRange<Double>)->some View{
        VStack(alignment:.leading){
            Text("\(title) · \(Int(value.wrappedValue))")
            Slider(value:value,in:range,step:1)
        }
    }
}
