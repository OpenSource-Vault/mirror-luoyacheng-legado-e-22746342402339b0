// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import TypographyCore

struct OriginalReaderBehaviorView:View{
    @Binding var preferences:ReadingPreferences
    @Environment(\.dismiss) private var dismiss
    private func binding<T>(_ key:WritableKeyPath<OriginalReaderLayout,T>)->Binding<T>{Binding(get:{preferences.layout[keyPath:key]},set:{var value=preferences.layout;value[keyPath:key]=$0;preferences.layout=value})}
    var body:some View{
        NavigationStack{Form{
            Toggle("隐藏状态栏",isOn:binding(\.hideStatusBar))
            Picker("进度条行为",selection:binding(\.pageSlider)){Text("页内进度").tag(true);Text("章节进度").tag(false)}
            Toggle("正文两端对齐",isOn:binding(\.justify))
            Toggle("选择文字",isOn:binding(\.selectText))
            Toggle("显示亮度调节",isOn:binding(\.showBrightness))
            VStack(alignment:.leading){Text("翻页触摸阈值 · \(Int(preferences.layout.touchSlop))");Slider(value:binding(\.touchSlop),in:15...100,step:1)}
            ReaderInteractionSettings(value:Binding(get:{preferences.controls},set:{preferences.controls=$0}))
        }.navigationTitle("阅读设置").toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}}}}
    }
}
struct OriginalReaderPaddingView:View{
    @Binding var preferences:ReadingPreferences
    private func binding<T>(_ key:WritableKeyPath<OriginalReaderLayout,T>)->Binding<T>{Binding(get:{preferences.layout[keyPath:key]},set:{var value=preferences.layout;value[keyPath:key]=$0;preferences.layout=value})}
    private func row(_ name:String,_ key:WritableKeyPath<OriginalReaderLayout,Double>,max:Double)->some View{VStack(alignment:.leading){Text(name+" · "+String(Int(preferences.layout[keyPath:key])));Slider(value:binding(key),in:0...max,step:1)}}
    var body:some View{
        Form{
            Section("页眉"){Toggle("显示分隔线",isOn:binding(\.headerLine));row("上",\.headerTop,max:30);row("下",\.headerBottom,max:30);row("左",\.headerLeft,max:30);row("右",\.headerRight,max:30)}
            Section("正文"){row("上",\.top,max:60);row("下",\.bottom,max:60);row("左",\.left,max:60);row("右",\.right,max:60)}
            Section("页脚"){Toggle("显示分隔线",isOn:binding(\.footerLine));row("上",\.footerTop,max:30);row("下",\.footerBottom,max:30);row("左",\.footerLeft,max:30);row("右",\.footerRight,max:30)}
        }.navigationTitle("边距")
    }
}
struct OriginalReaderTipsView:View{
    @Binding var preferences:ReadingPreferences
    private func binding<T>(_ key:WritableKeyPath<OriginalReaderLayout,T>)->Binding<T>{Binding(get:{preferences.layout[keyPath:key]},set:{var value=preferences.layout;value[keyPath:key]=$0;preferences.layout=value})}
    private func field(_ header:Bool,_ index:Int)->Binding<OriginalTipContent>{Binding(get:{(header ? preferences.layout.header:preferences.layout.footer)[index]},set:{var value=preferences.layout;if header{value.header[index]=$0}else{value.footer[index]=$0};preferences.layout=value})}
    private func positions(_ header:Bool)->some View{
        ForEach(0..<3,id:\.self){i in Picker(["左","中","右"][i],selection:field(header,i)){ForEach(OriginalTipContent.allCases,id:\.self){Text($0.title).tag($0)}}}
    }
    var body:some View{
        Form{
            Section("页眉"){Toggle("显示",isOn:binding(\.headerVisible));positions(true)}
            Section("页脚"){Toggle("显示",isOn:binding(\.footerVisible));positions(false)}
            Section("页眉页脚"){VStack(alignment:.leading){Text("字号 · \(Int(preferences.layout.tipSize))");Slider(value:binding(\.tipSize),in:8...20,step:1)}
                TextField("文字颜色 HEX（留空默认）",text:Binding(get:{preferences.layout.tipColor ?? ""},set:{var v=preferences.layout;v.tipColor=$0.isEmpty ? nil:$0;if $0.isEmpty || ReadingPreferences.rgb($0) != nil{preferences.layout=v}}))
                TextField("分隔线颜色 HEX（留空默认）",text:Binding(get:{preferences.layout.dividerColor ?? ""},set:{var v=preferences.layout;v.dividerColor=$0.isEmpty ? nil:$0;if $0.isEmpty || ReadingPreferences.rgb($0) != nil{preferences.layout=v}}))
            }
        }.navigationTitle("信息")
    }
}
