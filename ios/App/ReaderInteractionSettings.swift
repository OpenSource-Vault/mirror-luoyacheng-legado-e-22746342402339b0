// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import TypographyCore

struct ReaderInteractionSettings:View{
    @Binding var value:ReaderInteraction
    private let names=["左上","上方","右上","左侧","中央","右侧","左下","下方","右下"]
    var body:some View{
        ReaderNumberRow(title:"自动翻页间隔",value:$value.interval,range:5...120,unit:" 秒")
        Toggle("启用点击翻页",isOn:$value.allowTap)
        Toggle("启用滑动翻页",isOn:$value.allowSwipe)
        Toggle("从右往左阅读",isOn:$value.rightToLeft)
        ReaderNumberRow(title:"动画时长",value:$value.animationSeconds,range:0.1...0.65,step:0.05,unit:" 秒")
        Toggle("自动进入下一已保存章节",isOn:$value.crossChapter)
        Toggle("预加载下一章（匿名静态规则）",isOn:$value.shouldPreload)
        NavigationLink("自定义阅读菜单"){
            ReaderMenuSettings(value:$value)
        }
        NavigationLink("九宫格点击区域"){
            List{
                Section("点击区域"){
                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:6),count:3),spacing:6){
                    ForEach(0..<9,id:\.self){index in
                        Menu{
                            ForEach(ReaderTapAction.allCases,id:\.self){action in Button(action.title){var next=value.validated;next.zones[index]=action;value=next}}
                        }label:{
                            VStack(spacing:5){Text(names[index]).font(.caption);Text(value.validated.zones[index].title).font(.caption2)}
                                .frame(maxWidth:.infinity,minHeight:56)
                        }.buttonStyle(.bordered).buttonBorderShape(.roundedRectangle(radius:12))
                        .accessibilityLabel(names[index]+"，"+value.validated.zones[index].title)
                    }
                }.padding(.vertical,8)
                }
                Section{Button("恢复默认手势"){value.zones=ReaderInteraction().zones}}
            }.listStyle(.insetGrouped).navigationTitle("点击区域").readerThemedNavigation()
        }
        DisclosureGroup("逐项设置点击动作"){
            ForEach(0..<9,id:\.self){index in
                Picker(names[index],selection:Binding(get:{value.validated.zones[index]},set:{action in
                    var next=value.validated;next.zones[index]=action;value=next
                })){
                    ForEach(ReaderTapAction.allCases,id:\.self){Text($0.title).tag($0)}
                }
            }
            Button("恢复默认手势"){value.zones=ReaderInteraction().zones}
        }
    }
}
