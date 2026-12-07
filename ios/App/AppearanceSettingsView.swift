import SwiftUI
import TypographyCore
import DiagnosticsCore
import ContentCore
import UIKit
import PhotosUI
import ImageIO

struct AppearanceSettingsView:View{
    @AppStorage("reader.appliedAlternateIcon") private var appliedIcon=""
    @Binding var appearance:AppAppearance
    @Binding var accent:AppAccent
    @Environment(\.readerChrome) private var chrome
    @AppStorage("reader.preferences.v1") private var data=Data()
    @State private var preferences=ReadingPreferences()
    @State private var reading=false
    @State private var themeList=false
    @State private var dayExpanded=false
    @State private var nightExpanded=false
    @AppStorage("reader.cleanup.v1") private var cleanupData=Data()
    @State private var cleanup=CleanupPreferences()
    @AppStorage("reader.ccssne.day.primary") private var dayPrimary="795548"
    @AppStorage("reader.ccssne.day.accent") private var dayAccent="E53935"
    @AppStorage("reader.ccssne.day.background") private var dayBackground="F5F5F5"
    @AppStorage("reader.ccssne.day.bottom") private var dayBottom="EEEEEE"
    @AppStorage("reader.ccssne.night.primary") private var nightPrimary="546E7A"
    @AppStorage("reader.ccssne.night.accent") private var nightAccent="D84315"
    @AppStorage("reader.ccssne.night.background") private var nightBackground="212121"
    @AppStorage("reader.ccssne.night.bottom") private var nightBottom="303030"
    @AppStorage("reader.ccssne.theme.enabled") private var originalColors=true
    @AppStorage("reader.ccssne.ui.fontScale") private var fontScale=1.0
    @AppStorage("reader.ccssne.ui.navShadow") private var navShadow=12.0
    @AppStorage("reader.ui.liquidGlass") private var liquidGlass=true
    @AppStorage("reader.ui.floatingTabBar") private var floatingTabBar=true
    @AppStorage("reader.ccssne.ui.immersiveNavigation") private var themedBottom=true
    @AppStorage("reader.ccssne.day.image") private var dayImage=Data()
    @AppStorage("reader.ccssne.night.image") private var nightImage=Data()
    @AppStorage("reader.ccssne.day.imagePath") private var dayPath=""
    @AppStorage("reader.ccssne.night.imagePath") private var nightPath=""
    @AppStorage("reader.ccssne.day.imageBlur") private var dayBlur=0
    @AppStorage("reader.ccssne.night.imageBlur") private var nightBlur=0
    @AppStorage("reader.ccssne.day.transparentNavBar") private var dayTransparent=false
    @AppStorage("reader.ccssne.night.transparentNavBar") private var nightTransparent=false
    @AppStorage("reader.ccssne.ui.defaultCover") private var defaultCover=Data()
    @AppStorage("reader.ccssne.customAppThemes") private var savedThemes=Data()
    @State private var naming=false
    @State private var saveNight=false
    @State private var themeName=""
    @State private var shadowEditor=false
    @State private var fontEditor=false
    @State private var startupInfo=false
    @State private var statusInfo=false
    @State private var coverEditor=false
    @State private var message:String?
    private var currentDay:OriginalAppTheme{.init(name:"白天",night:false,primary:dayPrimary,accent:dayAccent,background:dayBackground,bottom:dayBottom,transparentNavBar:dayTransparent,backgroundImgPath:dayPath.isEmpty ? nil:dayPath,backgroundImgBlur:dayBlur,backgroundJPEG:dayImage.isEmpty ? nil:dayImage)}
    private var currentNight:OriginalAppTheme{.init(name:"夜间",night:true,primary:nightPrimary,accent:nightAccent,background:nightBackground,bottom:nightBottom,transparentNavBar:nightTransparent,backgroundImgPath:nightPath.isEmpty ? nil:nightPath,backgroundImgBlur:nightBlur,backgroundJPEG:nightImage.isEmpty ? nil:nightImage)}
    var body:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:0){
                settingsBlock{
                    NavigationLink{
                        ReaderAlternateIconSettingsView()
                    }label:{
                        HStack{ReaderSettingsLabel(title:"切换图标",subtitle:"切换软件显示在桌面的图标");Image(appliedIcon.isEmpty ? "ReaderDefaultIconPreview":appliedIcon+"Preview").resizable().scaledToFit().frame(width:50,height:50).clipShape(RoundedRectangle(cornerRadius:6))}
                    }.buttonStyle(.plain)
                    Button{startupInfo=true}label:{ReaderSettingsLabel(title:"启动界面样式",subtitle:"iOS 启动屏图片及显示方式")}.buttonStyle(.plain)
                    Button{statusInfo=true}label:{ReaderSettingsLabel(title:"沉浸式状态栏",subtitle:"状态栏随当前主题显示")}.buttonStyle(.plain)
                    HStack{ReaderSettingsLabel(title:"沉浸式导航栏",subtitle:"导航栏使用主题色");ReaderOriginalSwitch(label:"沉浸式导航栏",isOn:$themedBottom)}
                    HStack{ReaderSettingsLabel(title:"液态玻璃",subtitle:"统一菜单、导航栏与阅读工具；旧系统使用磨砂");ReaderOriginalSwitch(label:"液态玻璃",isOn:$liquidGlass)}
                    HStack{ReaderSettingsLabel(title:"悬浮底部导航栏",subtitle:"关闭后恢复原版固定导航栏");ReaderOriginalSwitch(label:"悬浮底部导航栏",isOn:$floatingTabBar)}
                    Button{shadowEditor=true}label:{ReaderSettingsLabel(title:"导航栏阴影",subtitle:"当前阴影大小（elevation）：\(Int(navShadow))")}.buttonStyle(.plain)
                    Button{fontEditor=true}label:{ReaderSettingsLabel(title:"字体大小",subtitle:"当前字体大小：\(fontScale.formatted(.number.precision(.fractionLength(1...2))))")}.buttonStyle(.plain)
                    Button{coverEditor=true}label:{ReaderSettingsLabel(title:"封面设置",subtitle:"通用封面规则及默认封面样式")}.buttonStyle(.plain)
                    Button{themeList=true}label:{ReaderSettingsLabel(title:"主题列表",subtitle:"使用、保存、导入或分享主题")}.buttonStyle(.plain)
                }
                settingsBlock{
                    DisclosureGroup("白天主题",isExpanded:$dayExpanded){
                    color("主色调","白天，主色调",$dayPrimary)
                    color("强调色","白天，强调色",$dayAccent)
                    color("背景色","白天，背景色",$dayBackground)
                    color("底部操作栏颜色","白天，底栏色",$dayBottom)
                    ReaderThemeImageRow(title:"背景图片",subtitle:"选择白天背景图片",bytes:Binding(get:{dayImage},set:{dayImage=$0;dayPath=""}))
                    if !dayPath.isEmpty && dayImage.isEmpty{Text("原版背景路径已保留，请选择本地图片；不自动访问外部地址。").font(.footnote).foregroundStyle(.secondary)}
                    Button{beginSave(night:false)}label:{ReaderSettingsLabel(title:"保存主题配置",subtitle:"保存白天配色及本地背景以供调用和分享")}.buttonStyle(.plain)
                    }
                }
                settingsBlock{
                    DisclosureGroup("夜间主题",isExpanded:$nightExpanded){
                    color("主色调","夜间，主色调",$nightPrimary)
                    color("强调色","夜间，强调色",$nightAccent)
                    color("背景色","夜间，背景色",$nightBackground)
                    color("底部操作栏颜色","夜间，底栏色",$nightBottom)
                    ReaderThemeImageRow(title:"背景图片",subtitle:"选择夜间背景图片",bytes:Binding(get:{nightImage},set:{nightImage=$0;nightPath=""}))
                    if !nightPath.isEmpty && nightImage.isEmpty{Text("原版背景路径已保留，请选择本地图片；不自动访问外部地址。").font(.footnote).foregroundStyle(.secondary)}
                    Button{beginSave(night:true)}label:{ReaderSettingsLabel(title:"保存主题配置",subtitle:"保存夜间配色及本地背景以供调用和分享")}.buttonStyle(.plain)
                    }
                }
                sectionTitle("更多主题选项")
                settingsBlock{
                    Toggle("使用原版日夜配色",isOn:$originalColors)
                    blurRow($dayBlur)
                    Toggle("白天透明底部导航栏",isOn:$dayTransparent)
                    blurRow($nightBlur)
                    Toggle("夜间透明底部导航栏",isOn:$nightTransparent)
                    Button("恢复白天默认"){dayPrimary="795548";dayAccent="E53935";dayBackground="F5F5F5";dayBottom="EEEEEE";dayImage=Data();dayPath="";dayBlur=0;dayTransparent=false}
                    Button("恢复夜间默认"){nightPrimary="546E7A";nightAccent="D84315";nightBackground="212121";nightBottom="303030";nightImage=Data();nightPath="";nightBlur=0;nightTransparent=false}
                    Button{preferences=ReadingPreferences.decode(data);cleanup=CleanupPreferences.decode(cleanupData);reading=true}label:{ReaderSettingsLabel(title:"阅读界面",subtitle:"正文排版、字体和阅读背景")}.buttonStyle(.plain)
                }
                sectionTitle("iOS 平台")
                settingsBlock{
                    ReaderSettingsLabel(title:"启动界面",subtitle:"系统启动屏使用内置阅读图标及系统日夜背景；应用内主题在启动后恢复。")
                    ReaderSettingsLabel(title:"状态栏",subtitle:"随主题自动选择深浅文字；不提供 Android 式独立透明状态栏。")
                    Text("背景图片可随 iOS 主题 JSON 导入导出；Android 路径原样保留但不会自动访问。默认封面仅保存在本机。").font(.footnote).foregroundStyle(.secondary)
                }
            }.padding(.bottom,20)
        }.background{ReaderPageBackground()}.navigationTitle("主题设置").readerThemedNavigation()
        .toolbar{ToolbarItem(placement:.topBarTrailing){Menu{
            Button("跟随系统"){appearance = .system}
            Button("白天"){appearance = .light}
            Button("夜间"){appearance = .dark}
        }label:{Text("主题模式").font(.system(size:16,weight:.medium)).foregroundStyle(chrome.headerInk)}.tint(chrome.headerInk)}}
        .sheet(isPresented:$shadowEditor){VStack(spacing:16){Text("导航栏阴影").font(.headline);ReaderNumberRow(title:"阴影大小",value:$navShadow,range:0...24);Button("确认"){shadowEditor=false}}.padding(24).readerSheetChrome().presentationDetents([.height(190)])}
        .sheet(isPresented:$fontEditor){VStack(spacing:16){Text("字体大小").font(.headline);ReaderNumberRow(title:"字体缩放",value:$fontScale,range:0.85...1.30,step:0.05);Button("确认"){fontEditor=false}}.padding(24).readerSheetChrome().presentationDetents([.height(190)])}
        .sheet(isPresented:$coverEditor){VStack(spacing:16){ReaderThemeImageRow(title:"默认封面",subtitle:"选择本地图片",bytes:$defaultCover);Button("确认"){coverEditor=false}}.padding(24).readerSheetChrome().presentationDetents([.medium])}
        .alert("启动界面样式",isPresented:$startupInfo){Button("确定"){}}message:{Text("iOS 系统启动屏由应用构建时配置，无法像 Android 一样在运行时更换。")}
        .alert("沉浸式状态栏",isPresented:$statusInfo){Button("确定"){}}message:{Text("iOS 状态栏由系统管理，文字与背景随主题适配，不提供独立透明开关。")}
        .sheet(isPresented:$themeList){OriginalAppThemeLibraryView(currentDay:currentDay,currentNight:currentNight,apply:applyTheme)}
        .sheet(isPresented:$reading){ReadingSettingsView(preferences:$preferences,conversion:$cleanup.conversion)}
        .alert("保存主题",isPresented:$naming){TextField("主题名称",text:$themeName);Button("保存"){saveTheme()};Button("取消",role:.cancel){}}
        .alert("主题设置",isPresented:Binding(get:{message != nil},set:{if !$0{message=nil}})){Button("确定"){message=nil}}message:{Text(message ?? "")}
        .onChange(of:cleanup){_,value in if let bytes=try? JSONEncoder().encode(value){cleanupData=bytes}}
        .onChange(of:preferences){_,value in if let bytes=try? JSONEncoder().encode(value.validated){data=bytes}}
    }
    private func settingsBlock<Content:View>(@ViewBuilder content:()->Content)->some View{
        VStack(alignment:.leading,spacing:5,content:content).padding(.horizontal,16).padding(.vertical,8)
            .frame(maxWidth:.infinity,alignment:.leading)
    }
    private func sectionTitle(_ title:String)->some View{
        Text(title).font(.system(size:15*chrome.fontScale,weight:.medium)).foregroundStyle(chrome.accent)
            .frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,16).padding(.vertical,12)
            .background(Color.primary.opacity(0.035))
    }
    private func beginSave(night:Bool){saveNight=night;themeName="";naming=true}
    private func saveTheme(){
        do{
            let value=saveNight ? currentNight:currentDay
            let theme=try OriginalAppThemeExchange.validate(value.renamed(themeName))
            let old=savedThemes.isEmpty ? []:try OriginalAppThemeExchange.decode(savedThemes)
            savedThemes=try OriginalAppThemeExchange.encode(old.filter{$0.id != theme.id}+[theme])
            message="主题配置已保存"
        }catch{message=error.localizedDescription}
    }
    private func applyTheme(_ theme:OriginalAppTheme){
        originalColors=true
        if theme.night{nightPrimary=theme.primary;nightAccent=theme.accent;nightBackground=theme.background;nightBottom=theme.bottom;nightImage=theme.backgroundJPEG ?? Data();nightPath=theme.backgroundImgPath ?? "";nightBlur=theme.backgroundImgBlur ?? 0;nightTransparent=theme.transparentNavBar ?? false;appearance = .dark}
        else{dayPrimary=theme.primary;dayAccent=theme.accent;dayBackground=theme.background;dayBottom=theme.bottom;dayImage=theme.backgroundJPEG ?? Data();dayPath=theme.backgroundImgPath ?? "";dayBlur=theme.backgroundImgBlur ?? 0;dayTransparent=theme.transparentNavBar ?? false;appearance = .light}
    }
    private func blurRow(_ value:Binding<Int>)->some View{VStack(alignment:.leading,spacing:4){ReaderSettingsLabel(title:"背景图片模糊度",subtitle:"当前：\(value.wrappedValue)");Slider(value:Binding(get:{Double(value.wrappedValue)},set:{value.wrappedValue=Int($0)}),in:0...100,step:1).accessibilityLabel("背景图片模糊度")}}
    private func color(_ title:String,_ subtitle:String,_ hex:Binding<String>)->some View{
        ColorPicker(selection:Binding(get:{Color(cgColor:ReadingPreferences.rgb(hex.wrappedValue) ?? CGColor(gray:0,alpha:1))},set:{value in
            let c=UIColor(value);var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=0
            if c.getRed(&r,green:&g,blue:&b,alpha:&a){hex.wrappedValue=String(format:"%02X%02X%02X",Int(r*255),Int(g*255),Int(b*255))}
        }),supportsOpacity:false){ReaderSettingsLabel(title:title,subtitle:subtitle)}
    }
}

// Local-only bounded photo selection. Store a downsampled JPEG, never original
// metadata or a network URL. Preview and removal work without a new build.
@MainActor struct ReaderThemeImageRow:View{
    let title:String
    let subtitle:String
    @Binding var bytes:Data
    @State private var item:PhotosPickerItem?
    @State private var message:String?

    var body:some View{
        HStack(spacing:12){
            PhotosPicker(selection:$item,matching:.images){
                ReaderSettingsLabel(title:title,subtitle:subtitle)
            }.buttonStyle(.plain)
            preview
        }
        .task(id:item){await loadImage()}
        .alert("选择图片",isPresented:Binding(get:{message != nil},set:{if !$0{message=nil}})){
            Button("确定"){message=nil}
        }message:{Text(message ?? "")}
    }
    @ViewBuilder private var preview:some View{
        if let image=UIImage(data:bytes),!bytes.isEmpty{
            Image(uiImage:image).resizable().scaledToFill().frame(width:44,height:54).clipped()
            Button("清除"){item=nil;bytes=Data()}.font(.subheadline)
        }else{
            Image(systemName:"photo").foregroundStyle(.secondary)
        }
    }
    private func loadImage()async{
        guard let selected=item else{return}
        do{
            let jpeg=try await ReaderLocalImageJPEG.load(selected,maxPixelSize:1000)
            try Task.checkCancellation()
            guard item==selected else{return}
            bytes=jpeg
        }catch is CancellationError{}catch{
            if !Task.isCancelled,item==selected{message="无法读取图片或图片超过大小限制"}
        }
    }
}
struct CompatibilityView:View{
    var body:some View{
        List{
            Section("已接入的基础功能"){
                Text("小说静态书源、TXT/EPUB 文本阅读、书签、离线下载")
                Text("漫画、听书、TTS、视频及本地时间轴文本")
                Text("RSS/Atom 订阅、本地备份与手动 WebDAV")
            }
            Section("当前限制"){
                Text("不等同于 Android 原版完整规则兼容；动态书源、登录后自动抓取、段评与弹幕协议仍有限制。")
                Text("离线任务只在下载页面运行；视频支持受限同源未加密 HLS 点播，不支持直播或 DRM。EPUB 可使用独立离线原版排版预览；文字阅读器不保留全部 CSS。")
                Text("备份支持可选密码加密；单书进度支持手动文件及 WebDAV 迁移，非自动实时同步。")
            }
            Section("平台入口"){
                Text("legado-reader://shelf、discover、feeds、profile 仅打开对应页面；快捷指令支持打开书架。")
                Text("本机 Web/MCP 默认仅提供统计；可按项授权书源、RSS、书籍与目录，需手动启动及临时令牌。")
            }
            Section("验收"){
                Text("自动化测试及模拟器编译不代表真机体验或实际来源可用性。")
                Text("许可证：GPL-3.0；保留上游名称及图标归属。")
            }
        }.navigationTitle("兼容范围").readerThemedNavigation()
    }
}
