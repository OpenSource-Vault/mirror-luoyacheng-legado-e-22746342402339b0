// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UIKit
import TypographyCore
import ContentCore

enum ReaderLayoutRoute:Hashable{
    case root,font,margins,headers,background,turns,other,comments,cleanup,fonts,styles,images,interaction,preview,tip(Int)
    var title:String{
        switch self{
        case .root:return "阅读设置"
        case .preview:return "整页预览"
        case .font:return "字体与排版"
        case .margins:return "页面边距"
        case .headers:return "页眉页脚"
        case .background:return "阅读背景"
        case .turns:return "阅读与翻页"
        case .other:return "其他设置"
        case .comments:return "段评与气泡"
        case .cleanup:return "正文净化"
        case .fonts:return "选择字体"
        case .styles:return "主题样式库"
        case .images:return "背景图片"
        case .interaction:return "手势与菜单"
        case .tip(let index):return (index<3 ? "页眉":"页脚")+["左侧","中间","右侧"][index%3]
        }
    }
    var symbol:String{
        switch self{
        case .root,.other:return "gearshape"
        case .preview:return "rectangle.expand.vertical"
        case .font,.fonts:return "textformat"
        case .margins:return "rectangle.inset.filled"
        case .headers,.tip:return "text.alignleft"
        case .background,.styles:return "paintpalette"
        case .turns:return "book.pages"
        case .comments:return "bubble.left.and.bubble.right"
        case .cleanup:return "text.badge.checkmark"
        case .images:return "photo"
        case .interaction:return "hand.point.up.left"
        }
    }
}

/// Shared by the reader overlay and the app's theme settings. Every detail
/// pushes into the caller's navigation stack; no nested settings sheets.
@MainActor struct ReaderLayoutSettingsContent:View{
    let route:ReaderLayoutRoute
    @Binding var preferences:ReadingPreferences
    @Binding var conversion:ChineseConversion
    @Binding var cleanup:CleanupPreferences
    @Binding var replaceEnabled:Bool
    @Binding var removeDuplicateTitle:Bool
    @Binding var brightness:Double
    var onClose:(()->Void)?=nil
    var canSetBookAnimation=false
    var bookAnimation:OriginalPageAnimation?=nil
    var changeBookAnimation:(OriginalPageAnimation?)->Void={_ in}
    var onImages:(()->Void)?=nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("reader.ccssne.shareLayout") private var shareLayout=true
    private var activeAnimation:OriginalPageAnimation{bookAnimation ?? preferences.layout.animation}
    private func bind<T>(_ key:WritableKeyPath<OriginalReaderLayout,T>)->Binding<T>{
        Binding(get:{preferences.layout[keyPath:key]},set:{var value=preferences.layout;value[keyPath:key]=$0;preferences.layout=value})
    }
    var body:some View{
        if route == .root,let onClose{
            // Keep the control in the panel. The host reader hides its own
            // navigation bar and can replace a toolbar item when popping.
            home.readerCanvas().toolbar(.hidden,for:.navigationBar)
                .safeAreaInset(edge:.top,spacing:0){
                    HStack{
                        Text(route.title).font(.headline).accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button(action:onClose){
                            Image(systemName:"xmark").frame(width:44,height:44).contentShape(Circle())
                        }.buttonStyle(.plain).readerGlass(radius:22)
                            .accessibilityLabel("关闭阅读设置").accessibilityIdentifier("reader.layout.close")
                    }.padding(.horizontal,16).padding(.top,6)
                }
        }else{
            contents.navigationTitle(route.title).readerThemedNavigation()
        }
    }
    @ViewBuilder private var contents:some View{
        switch route{
        case .root:home
        case .preview:ReaderTypographyPreview(preferences:preferences,fullPage:true)
        case .fonts:SystemFontPicker(selected:$preferences.systemFontName)
        case .styles:OriginalStyleLibraryView(preferences:$preferences,shareLayout:shareLayout,presentedAsSheet:false)
        case .images:ReaderBackgroundLibrary(preferences:$preferences)
        case .tip(let index):tipChoices(index)
        default:Form{settingsSections}.scrollContentBackground(.hidden)
        }
    }
    private var home:some View{
        GeometryReader{geo in
            ScrollView{
                VStack(spacing:16){
                    let columns=typeSize.isAccessibilitySize || geo.size.width<320 ? 1:(geo.size.width>620 && geo.size.height<480 ? 3:2)
                    LazyVGrid(columns:Array(repeating:GridItem(.flexible()),count:columns),spacing:12){
                        ForEach([ReaderLayoutRoute.font,.turns,.margins,.background,.headers,.other],id:\.self){item in
                            NavigationLink(value:item){
                                VStack(alignment:.leading,spacing:12){
                                    Image(systemName:item.symbol).font(.title2)
                                    HStack{Text(item.title).font(.headline);Spacer(minLength:0);Image(systemName:"chevron.right").font(.caption)}
                                }.frame(maxWidth:.infinity,alignment:.leading)
                                    .frame(minHeight:max(64,min(154,(geo.size.height-220)/CGFloat(6/columns))))
                                    .padding(.horizontal,16).padding(.vertical,10)
                                    .background(Color.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:20))
                            }.buttonStyle(.plain)
                        }
                    }
                    VStack(spacing:8){
                        ReaderNumberRow(title:"亮度",value:$brightness,range:0.1...1,step:0.05,unit:"%")
                        Toggle(isOn:Binding(get:{preferences.theme == .dark},set:{preferences.setNightMode($0)})){
                            Label("夜间模式",systemImage:"moon")
                        }.accessibilityIdentifier("reader.layout.night")
                    }.padding(14).background(Color.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:20))
                }.padding(16)
            }
        }
    }
    @ViewBuilder private var settingsSections:some View{
        switch route{
        case .font:
            previewSection
            Section("字体"){
                NavigationLink(value:ReaderLayoutRoute.fonts){ReaderActionRow(title:"系统与自定义字体",symbol:"textformat",subtitle:preferences.systemFontName ?? "内置字体")}
                Picker("内置字体",selection:Binding(get:{preferences.font},set:{preferences.font=$0;preferences.systemFontName=nil})){
                    Text("黑体").tag(ReaderFont.sans);Text("宋体").tag(ReaderFont.serif);Text("粗体").tag(ReaderFont.bold)
                }.pickerStyle(.segmented)
                ReaderNumberRow(title:"字号",value:$preferences.fontSize,range:12...40,step:0.5)
            }
            Section("字距与段落"){
                ReaderNumberRow(title:"行距",value:$preferences.lineSpacing,range:0...40)
                ReaderNumberRow(title:"段距",value:$preferences.paragraphSpacing,range:0...40)
                ReaderNumberRow(title:"字间距",value:bind(\.letterSpacing),range:0...12,step:0.1)
                ReaderNumberRow(title:"段首缩进",value:bind(\.indent),range:0...4,unit:" 字")
                Toggle("两端对齐",isOn:bind(\.justify));Toggle("下划线",isOn:bind(\.underline))
            }
        case .margins:
            previewSection
            Section("正文边距"){
                ReaderNumberRow(title:"左边距",value:bind(\.left),range:0...60)
                ReaderNumberRow(title:"右边距",value:bind(\.right),range:0...60)
                ReaderNumberRow(title:"上边距",value:bind(\.top),range:0...60)
                ReaderNumberRow(title:"下边距",value:bind(\.bottom),range:0...60)
            }
        case .headers:
            previewSection
            Section("页眉"){
                Toggle("显示页眉",isOn:bind(\.headerVisible))
                ForEach(0..<3,id:\.self){index in tipLink(index)}
                Toggle("分隔线",isOn:bind(\.headerLine))
                ReaderNumberRow(title:"上边距",value:bind(\.headerTop),range:0...30)
                ReaderNumberRow(title:"下边距",value:bind(\.headerBottom),range:0...30)
                ReaderNumberRow(title:"左边距",value:bind(\.headerLeft),range:0...30)
                ReaderNumberRow(title:"右边距",value:bind(\.headerRight),range:0...30)
            }
            Section("页脚"){
                Toggle("显示页脚",isOn:bind(\.footerVisible))
                ForEach(3..<6,id:\.self){index in tipLink(index)}
                Toggle("分隔线",isOn:bind(\.footerLine))
                ReaderNumberRow(title:"上边距",value:bind(\.footerTop),range:0...30)
                ReaderNumberRow(title:"下边距",value:bind(\.footerBottom),range:0...30)
                ReaderNumberRow(title:"左边距",value:bind(\.footerLeft),range:0...30)
                ReaderNumberRow(title:"右边距",value:bind(\.footerRight),range:0...30)
            }
            Section("文字与状态栏"){
                ReaderNumberRow(title:"信息字号",value:bind(\.tipSize),range:8...20)
                Toggle("隐藏系统状态栏",isOn:bind(\.hideStatusBar))
            }
        case .background:
            previewSection
            Section("阅读主题"){
                LazyVGrid(columns:[GridItem(.adaptive(minimum:typeSize.isAccessibilitySize ? 152:92),spacing:10)],spacing:10){
                    ForEach(ReaderTheme.allCases,id:\.self){theme in paperButton(theme)}
                }
                .padding(.vertical,4)
            }
            Section("背景与样式"){
                NavigationLink(value:ReaderLayoutRoute.styles){ReaderActionRow(title:"主题样式库",symbol:"square.stack")}
                NavigationLink(value:ReaderLayoutRoute.images){ReaderActionRow(title:"背景图片",symbol:"photo")}
                Toggle(isOn:$shareLayout){
                    VStack(alignment:.leading,spacing:4){
                        Text("共用排版")
                        Text(shareLayout ? "切换样式时保留当前字体与排版":"切换样式时应用样式中保存的排版")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if preferences.backgroundAsset != nil{
                    ReaderNumberRow(title:"背景不透明度",value:Binding(get:{preferences.backgroundOpacity},set:{preferences.backgroundAlpha=$0}),range:0...1,step:0.05,unit:"%")
                    Button("移除背景图片",role:.destructive){preferences.backgroundAsset=nil}
                }
                if preferences.theme == .custom{
                    TextField("背景色 HEX",text:$preferences.customBackground).autocorrectionDisabled().textInputAutocapitalization(.characters)
                    TextField("文字色 HEX",text:$preferences.customForeground).autocorrectionDisabled().textInputAutocapitalization(.characters)
                }
            }
        case .turns:
            Section{
                ReaderTurnPreview(effect:activeAnimation,preferences:preferences)
                    .frame(height:174).listRowInsets(EdgeInsets(top:8,leading:8,bottom:8,trailing:8))
            }
            if canSetBookAnimation{
                Section{Toggle("仅为本书设置翻页方式",isOn:Binding(get:{bookAnimation != nil},set:{changeBookAnimation($0 ? preferences.layout.animation:nil)}))}
            }
            Section("翻页方式"){
                ForEach(OriginalPageAnimation.allCases,id:\.self){mode in
                    Button{
                        if bookAnimation != nil{changeBookAnimation(mode)}else{preferences.layout.animation=mode}
                    }label:{ReaderChoiceRow(title:mode.title,symbol:mode.symbol,selected:activeAnimation==mode)}.buttonStyle(.plain)
                }
            }
            Section("翻页设置"){
                Toggle("启用点击翻页",isOn:Binding(get:{preferences.controls.allowTap},set:{preferences.controls.allowTap=$0}))
                Toggle("启用滑动翻页",isOn:Binding(get:{preferences.controls.allowSwipe},set:{preferences.controls.allowSwipe=$0}))
                Toggle("从右往左阅读",isOn:Binding(get:{preferences.controls.rightToLeft},set:{preferences.controls.rightToLeft=$0}))
                ReaderNumberRow(title:"动画时长",value:Binding(get:{preferences.controls.animationSeconds},set:{preferences.controls.animationSeconds=$0}),range:0.1...0.65,step:0.05,unit:" 秒")
                ReaderNumberRow(title:"触摸阈值",value:bind(\.touchSlop),range:15...100,step:5)
            }
            Section("自动翻页"){
                ReaderNumberRow(title:"间隔",value:Binding(get:{preferences.controls.interval},set:{preferences.controls.interval=$0}),range:5...120,unit:" 秒")
                Toggle("自动进入下一章",isOn:Binding(get:{preferences.controls.crossChapter},set:{preferences.controls.crossChapter=$0}))
            }
        case .other:
            Section("正文"){
                NavigationLink(value:ReaderLayoutRoute.cleanup){ReaderActionRow(title:"正文净化",symbol:"text.badge.checkmark")}
                NavigationLink(value:ReaderLayoutRoute.comments){ReaderActionRow(title:"段评与气泡",symbol:"bubble.left.and.bubble.right")}
                if let onImages{Button(action:onImages){ReaderActionRow(title:"章节插图",symbol:"photo.on.rectangle")}.buttonStyle(.plain)}
                Toggle("允许选择文字",isOn:bind(\.selectText))
            }
            Section("阅读操作"){
                NavigationLink(value:ReaderLayoutRoute.interaction){ReaderActionRow(title:"手势与菜单",symbol:"hand.point.up.left")}
                Picker("进度条",selection:bind(\.pageSlider)){Text("本章页码").tag(true);Text("全书章节").tag(false)}
                Toggle("预加载下一章",isOn:Binding(get:{preferences.controls.shouldPreload},set:{preferences.controls.shouldPreload=$0}))
            }
        case .cleanup:
            Section("净化处理"){
                Toggle("替换净化",isOn:$replaceEnabled)
                Toggle("移除重复标题",isOn:$removeDuplicateTitle)
                NavigationLink{CleanupSettingsView(preferences:$cleanup,presentedAsSheet:false)}label:{ReaderActionRow(title:"替换规则",symbol:"text.badge.checkmark")}
            }
            Section("文字转换"){
                Picker("简繁转换",selection:$conversion){Text("原文").tag(ChineseConversion.original);Text("简体").tag(ChineseConversion.simplified);Text("繁体").tag(ChineseConversion.traditional)}
            }
        case .comments:ReaderCommentStyleControls()
        case .interaction:ReaderInteractionSettings(value:Binding(get:{preferences.controls},set:{preferences.controls=$0}))
        default:EmptyView()
        }
    }
    private var previewSection:some View{
        Section{
            ReaderTypographyPreview(preferences:preferences).listRowInsets(EdgeInsets(top:0,leading:0,bottom:0,trailing:0))
        }header:{
            HStack{
                Text("实时预览")
                Spacer()
                NavigationLink(value:ReaderLayoutRoute.preview){
                    Label("整页预览",systemImage:"arrow.up.left.and.arrow.down.right").frame(minHeight:44)
                }.buttonStyle(.plain).foregroundStyle(Color.accentColor).accessibilityIdentifier("reader.layout.preview")
            }
        }
    }
    private func paperButton(_ theme:ReaderTheme)->some View{
        var sample=preferences
        if sample.theme != theme {sample.selectPaper(theme)}
        let palette=sample.palette(dark:scheme == .dark)
        let selected=preferences.theme==theme
        let shape=RoundedRectangle(cornerRadius:14,style:.continuous)
        return Button{
            if !selected {preferences.selectPaper(theme)}
        }label:{
            VStack(alignment:.leading,spacing:8){
                HStack{
                    Text("Aa").font(.title3)
                    Spacer(minLength:0)
                    if selected {Image(systemName:"checkmark.circle.fill").font(.subheadline)}
                }
                Text(themeTitle(theme)).font(.subheadline).fixedSize(horizontal:false,vertical:true)
            }.padding(10).frame(maxWidth:.infinity,alignment:.leading)
                .foregroundStyle(Color(cgColor:palette.foreground))
                .background(Color(cgColor:palette.background),in:shape)
                .overlay(shape.strokeBorder(selected ? Color.accentColor:Color.secondary.opacity(0.22),lineWidth:selected ? 2:1))
        }.buttonStyle(.plain).accessibilityLabel(themeTitle(theme))
            .accessibilityAddTraits(selected ? .isSelected:[])
            .accessibilityIdentifier("reader.paper."+theme.rawValue)
    }
    private func tip(_ index:Int)->OriginalTipContent{index<3 ? preferences.layout.header[index]:preferences.layout.footer[index-3]}
    private func tipLink(_ index:Int)->some View{
        NavigationLink(value:ReaderLayoutRoute.tip(index)){
            HStack{Label(["左侧","中间","右侧"][index%3],systemImage:["text.alignleft","text.aligncenter","text.alignright"][index%3]);Spacer();Text(tip(index).title).foregroundStyle(.secondary)}
        }
    }
    private func tipChoices(_ index:Int)->some View{
        List(OriginalTipContent.allCases,id:\.self){value in
            Button{
                var next=preferences.layout
                if index<3{next.header[index]=value}else{next.footer[index-3]=value}
                preferences.layout=next;dismiss()
            }label:{ReaderChoiceRow(title:value.title,symbol:"text.alignleft",selected:tip(index)==value)}.buttonStyle(.plain)
        }
    }
    private func themeTitle(_ theme:ReaderTheme)->String{
        switch theme{case .system:return "跟随系统";case .paper:return "纯白";case .sepia:return "米黄";case .green:return "护眼绿";case .dark:return "夜间";case .custom:return "自定义"}
    }
}

@MainActor private struct ReaderTypographyPreview:View{
    let preferences:ReadingPreferences
    var fullPage=false
    @Environment(\.colorScheme) private var scheme
    private let sample="山间的风轻轻翻过书页，远处的灯火渐次亮起。\n文字的呼吸，藏在行距与留白之间。\n雨后的山谷一片清亮。"
    var body:some View{
        let value=preferences.validated,palette=value.palette(dark:scheme == .dark)
        let layout=value.layout
        let bodyText=fullPage ? Array(repeating:sample,count:24).joined(separator:"\n"):sample
        let text=ReaderTypography.attributed(bodyText,preferences:value,color:palette.foreground)
        VStack(spacing:12){
            if layout.headerVisible{bar(true,layout,palette.foreground)}
            GeometryReader{geo in
                if let first=(try? Paginator.pages(text,size:geo.size))?.first{
                    PageSurface(text:text,span:first)
                        .accessibilityIdentifier("reader.typography.preview")
                        .allowsHitTesting(false)
                }else{Text("请减小页边距或字号").font(.caption)}
            }.frame(height:fullPage ? nil:max(132,CGFloat(value.fontSize+value.lineSpacing)*4)).clipped()
            if layout.footerVisible{bar(false,layout,palette.foreground)}
        }.padding(EdgeInsets(top:layout.top,leading:layout.left,bottom:layout.bottom,trailing:layout.right))
            .background{
                ZStack{Color(cgColor:palette.background);if let asset=value.backgroundAsset{Image(asset).resizable().scaledToFill().opacity(value.backgroundOpacity)}}
            }.clipped()
    }
    private func bar(_ header:Bool,_ layout:OriginalReaderLayout,_ color:CGColor)->some View{
        ReaderTipBar(header:header,layout:layout,ink:color,bookTitle:"山间来信",chapterTitle:"第一章 风声",
                     page:0,pageCount:12,position:0,chapterCount:10)
    }
}

@MainActor struct ReaderBackgroundLibrary:View{
    @Binding var preferences:ReadingPreferences
    @Environment(\.dismiss) private var dismiss
    var body:some View{
        ScrollView{
            LazyVGrid(columns:[GridItem(.adaptive(minimum:105),spacing:12)],spacing:12){
                ForEach(OriginalReaderStyle.backgrounds){item in
                    Button{preferences.backgroundAsset=item.asset;dismiss()}label:{
                        VStack(alignment:.leading,spacing:6){
                            Image(item.asset).resizable().scaledToFill().frame(height:110).clipped().clipShape(RoundedRectangle(cornerRadius:12))
                            HStack{Text(item.name).font(.subheadline);Spacer();if preferences.backgroundAsset==item.asset{Image(systemName:"checkmark")}}
                        }
                    }.buttonStyle(.plain)
                }
            }.padding(16)
        }.navigationTitle("背景图片").readerThemedNavigation()
    }
}

@MainActor private struct ReaderTurnPreview:View{
    let effect:OriginalPageAnimation
    let preferences:ReadingPreferences
    @State private var page=0
    @State private var forward=true
    @State private var revision=UUID()
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let sample=String(repeating:"风过书页\n晚风掠过窗边，纸上的句子也跟着轻轻翻动。故事从这一页继续。\n\n",count:8)
    var body:some View{
        GeometryReader{geo in
            let palette=preferences.palette(dark:scheme == .dark)
            let text=Paginator.attributed(sample,fontSize:18,lineSpacing:8,color:palette.foreground)
            let spans=(try? Paginator.pages(text,size:CGSize(width:max(64,geo.size.width-24),height:130))) ?? []
            VStack(spacing:4){
                if !spans.isEmpty{
                    let current=min(page,spans.count-1)
                    ReaderPageTurnSurface(text:text,span:spans[current],page:current,revision:revision,effect:effect,
                                          forward:forward,duration:preferences.controls.animationSeconds,reduceMotion:reduceMotion,
                                          background:UIColor(cgColor:palette.background),asset:preferences.backgroundAsset,
                                          backgroundOpacity:preferences.backgroundOpacity,onSelect:{_ in})
                        .frame(height:130).contentShape(Rectangle())
                        .onTapGesture{point in turn(point.x>(geo.size.width-24)/2,current:current,count:spans.count)}
                        .simultaneousGesture(DragGesture(minimumDistance:18).onEnded{gesture in
                            guard abs(gesture.translation.width)>abs(gesture.translation.height) else{return}
                            turn(gesture.translation.width<0,current:current,count:spans.count)
                        })
                }
                Text("轻点两侧或左右滑动 · "+effect.title).font(.caption).foregroundStyle(.secondary)
            }.padding(12)
        }.accessibilityLabel("翻页预览").accessibilityHint("轻点两侧或左右滑动试翻")
    }
    private func turn(_ right:Bool,current:Int,count:Int){
        guard count>1 else{return}
        forward=right != preferences.controls.rightToLeft
        page=(current+(forward ? 1:count-1))%count
    }
}
