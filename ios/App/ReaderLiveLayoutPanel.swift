// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import TypographyCore
import ContentCore

struct ReaderNumberRow:View{
    let title:String
    @Binding var value:Double
    let range:ClosedRange<Double>
    var step:Double=1
    var body:some View{
        HStack(spacing:8){
            Text(title).font(.subheadline).accessibilityHidden(true)
            Spacer(minLength:4)
            button("minus",delta:-step)
            Text(value.formatted(.number.precision(.fractionLength(0...2))))
                .font(.system(size:14,weight:.medium,design:.monospaced)).frame(minWidth:40)
                .accessibilityLabel(title)
                .accessibilityValue(value.formatted(.number.precision(.fractionLength(0...2))))
                .accessibilityAdjustableAction{direction in
                    switch direction{case .increment:adjust(step);case .decrement:adjust(-step);@unknown default:break}
                }
            button("plus",delta:step)
        }.padding(.vertical,3)
        .accessibilityElement(children:.contain)
    }
    private func adjust(_ delta:Double){value=(min(range.upperBound,max(range.lowerBound,value+delta))*100).rounded()/100}
    private func button(_ symbol:String,delta:Double)->some View{
        Button{adjust(delta)}label:{
            Image(systemName:symbol).font(.subheadline.weight(.semibold)).frame(minWidth:24,minHeight:24)
                .contentShape(Rectangle())
        }.buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.regular).disabled(delta<0 ? value<=range.lowerBound:value>=range.upperBound).accessibilityLabel((delta<0 ? "减少":"增加")+title)
    }
}

struct ReaderLiveLayoutPanel:View{
    @Binding var preferences:ReadingPreferences
    @Binding var conversion:ChineseConversion
    let onClose:()->Void
    let canSetBookAnimation:Bool
    let bookAnimation:OriginalPageAnimation?
    let changeBookAnimation:(OriginalPageAnimation?) -> Void
    private var activeAnimation:OriginalPageAnimation { bookAnimation ?? preferences.layout.animation }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var section=0
    @State private var translucent=false
    @State private var adjusting=false
    @State private var fadeTask:Task<Void,Never>?
    @State private var library=false
    @State private var images=false
    @AppStorage("reader.ccssne.shareLayout") private var shareLayout=true
    private let names=["阅读排版","字体与排版","页面边距","页眉页脚","阅读背景","阅读与翻页","段评与气泡"]
    private func bind<T>(_ key:WritableKeyPath<OriginalReaderLayout,T>)->Binding<T>{
        Binding(get:{preferences.layout[keyPath:key]},set:{var v=preferences.layout;v[keyPath:key]=$0;preferences.layout=v})
    }
    var body:some View{
        GeometryReader{geo in
            ZStack(alignment:.bottom){
                Color.clear.contentShape(Rectangle()).onTapGesture(perform:onClose)
                VStack(spacing:0){
                    HStack{
                        if section != 0{Button{navigate(0)}label:{Image(systemName:"chevron.left")}}
                        Text(names[section]).font(.headline)
                        Spacer()
                        Button(action:onClose){Image(systemName:"xmark")}.accessibilityLabel("关闭").accessibilityIdentifier("reader.layout.close")
                    }.font(.subheadline).buttonStyle(.borderless).padding(12)
                    Divider()
                    ScrollView{VStack(alignment:.leading,spacing:10){panelContent}.padding(14)}
                        .frame(maxHeight:min(geo.size.height*0.70,620))
                }
                .readerGlass(radius:28,preview:!reduceTransparency && (translucent || adjusting))
                .animation(reduceMotion ? nil:.smooth(duration:0.28),value:translucent || adjusting)
                .padding(8)
                .accessibilityAction(.escape){onClose()}
            }
        }
        .onChange(of:preferences){_,_ in
            fadeTask?.cancel();adjusting=true
            fadeTask=Task{@MainActor in
                do{try await Task.sleep(for:.milliseconds(650));try Task.checkCancellation()}catch{return}
                adjusting=false
            }
        }
        .onDisappear{fadeTask?.cancel()}
        .onChange(of:reduceTransparency){_,enabled in if enabled{translucent=false;adjusting=false;fadeTask?.cancel()}}
        .sheet(isPresented:$library){OriginalStyleLibraryView(preferences:$preferences,shareLayout:shareLayout)}
        .sheet(isPresented:$images){
            NavigationStack{ScrollView{LazyVGrid(columns:Array(repeating:GridItem(.flexible()),count:4)){
                ForEach(OriginalReaderStyle.backgrounds){item in
                    Button{preferences.backgroundAsset=item.asset;images=false}label:{
                        VStack{Image(item.asset).resizable().scaledToFill().frame(height:78).clipped();Text(item.name).font(.caption2)}
                    }.buttonStyle(.plain)
                }
            }.padding()}.navigationTitle("背景图片").readerThemedNavigation().toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){images=false}}}}
        }
    }
    @ViewBuilder private var panelContent:some View{
        switch section{
        case 0:
            LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:12){
                link(1,"textformat.size");link(5,"book.pages");link(2,"rectangle.inset.filled");link(4,"paintpalette");link(3,"text.alignleft");link(6,"bubble.left.and.bubble.right")
            }
        case 1:
            Picker("字体",selection:$preferences.font){Text("常规黑体").tag(ReaderFont.sans);Text("宋体").tag(ReaderFont.serif);Text("粗体").tag(ReaderFont.bold)}.pickerStyle(.segmented)
            ReaderNumberRow(title:"字号",value:$preferences.fontSize,range:12...40,step:0.5)
            Picker("简繁转换",selection:$conversion){Text("原文").tag(ChineseConversion.original);Text("简体").tag(ChineseConversion.simplified);Text("繁体").tag(ChineseConversion.traditional)}
            ReaderNumberRow(title:"行距",value:$preferences.lineSpacing,range:0...40)
            ReaderNumberRow(title:"段距",value:$preferences.paragraphSpacing,range:0...40)
            ReaderNumberRow(title:"字间距",value:bind(\.letterSpacing),range:0...12,step:0.1)
            ReaderNumberRow(title:"段首缩进（字）",value:bind(\.indent),range:0...4)
            Toggle("两端对齐",isOn:bind(\.justify));Toggle("下划线",isOn:bind(\.underline))
        case 2:
            ReaderNumberRow(title:"正文左边距",value:bind(\.left),range:0...60)
            ReaderNumberRow(title:"正文右边距",value:bind(\.right),range:0...60)
            ReaderNumberRow(title:"正文上边距",value:bind(\.top),range:0...60)
            ReaderNumberRow(title:"正文下边距",value:bind(\.bottom),range:0...60)
        case 3:
            Toggle("页眉",isOn:bind(\.headerVisible));Toggle("页脚",isOn:bind(\.footerVisible))
            ForEach(0..<6,id:\.self){index in
                Picker((index<3 ? "页眉":"页脚")+["左","中","右"][index%3],selection:Binding(get:{index<3 ? preferences.layout.header[index]:preferences.layout.footer[index-3]},set:{var v=preferences.layout;if index<3{v.header[index]=$0}else{v.footer[index-3]=$0};preferences.layout=v})){
                    ForEach(OriginalTipContent.allCases,id:\.self){Text($0.title).tag($0)}
                }
            }
            ReaderNumberRow(title:"信息字号",value:bind(\.tipSize),range:8...20)
        case 4:
            HStack{Button("主题样式库"){library=true};Spacer();Button("背景图片"){images=true}}
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:8),count:3),spacing:8){
                ForEach(Array(ReaderTheme.allCases.enumerated()),id:\.offset){index,theme in
                    Button{preferences.theme=theme;preferences.originalStyleName=nil}label:{
                        VStack(spacing:4){Text(String(index+1)).font(.caption.weight(.medium));Text(themeName(theme)).font(.caption2)}
                            .frame(maxWidth:.infinity,minHeight:44)
                    }.buttonStyle(.bordered).buttonBorderShape(.roundedRectangle(radius:12))
                        .tint(preferences.theme==theme ? Color.accentColor:Color.secondary)
                        .accessibilityAddTraits(preferences.theme==theme ? .isSelected:[])
                }
            }
            if preferences.backgroundAsset != nil{ReaderNumberRow(title:"背景透明度",value:Binding(get:{preferences.backgroundOpacity},set:{preferences.backgroundAlpha=$0}),range:0...1,step:0.05);Button("移除背景图片"){preferences.backgroundAsset=nil}}
            Button("应用纯白缩进模板"){preferences = .whiteIndented}
        case 6:
            ReaderCommentStyleControls()
        default:
            if canSetBookAnimation {
                Toggle("仅为本书设置翻页方式",isOn:Binding(get:{bookAnimation != nil},set:{enabled in
                    changeBookAnimation(enabled ? preferences.layout.animation : nil)
                }))
            }
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:8),count:3),spacing:10){
                ForEach(OriginalPageAnimation.allCases,id:\.self){mode in
                    Button{
                        if bookAnimation != nil { changeBookAnimation(mode) }
                        else { preferences.layout.animation=mode }
                    }label:{
                        VStack(spacing:5){Image(systemName:mode == .scroll ? "arrow.up.arrow.down":mode == .none ? "doc.text":"book.pages").font(.title2);Text(mode.title).font(.caption)}
                            .frame(maxWidth:.infinity,minHeight:48)
                    }.buttonStyle(.bordered).buttonBorderShape(.roundedRectangle(radius:12))
                        .tint(activeAnimation==mode ? Color.accentColor:Color.secondary)
                        .accessibilityAddTraits(activeAnimation==mode ? .isSelected:[])
                }
            }
            Toggle("启用点击翻页",isOn:Binding(get:{preferences.controls.allowTap},set:{preferences.controls.allowTap=$0}))
            Toggle("启用滑动翻页",isOn:Binding(get:{preferences.controls.allowSwipe},set:{preferences.controls.allowSwipe=$0}))
        }
    }
    private func themeName(_ theme:ReaderTheme)->String{
        switch theme{case .system:return "系统";case .paper:return "纯白";case .sepia:return "米黄";case .green:return "护眼";case .dark:return "夜间";case .custom:return "自定义"}
    }
    private func navigate(_ index:Int){
        withAnimation(reduceMotion ? nil:.smooth(duration:0.28)){section=index}
    }
    private func link(_ index:Int,_ symbol:String)->some View{
        Button{navigate(index)}label:{VStack(alignment:.leading,spacing:12){Image(systemName:symbol).font(.title);Text(names[index]).font(.headline);Text("进入细调").font(.caption).foregroundStyle(.secondary)}.frame(maxWidth:.infinity,minHeight:100,alignment:.leading).padding(12).background(Color.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:18))}.buttonStyle(.plain)
    }
}
