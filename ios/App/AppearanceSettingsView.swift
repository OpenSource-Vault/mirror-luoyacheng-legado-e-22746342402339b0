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
    @State private var confirmingReset=false
    @State private var themeName=""
    @State private var message:String?
    private var currentDay:OriginalAppTheme{.init(name:"白天",night:false,primary:dayPrimary,accent:dayAccent,background:dayBackground,bottom:dayBottom,transparentNavBar:dayTransparent,backgroundImgPath:dayPath.isEmpty ? nil:dayPath,backgroundImgBlur:dayBlur,backgroundJPEG:dayImage.isEmpty ? nil:dayImage)}
    private var currentNight:OriginalAppTheme{.init(name:"夜间",night:true,primary:nightPrimary,accent:nightAccent,background:nightBackground,bottom:nightBottom,transparentNavBar:nightTransparent,backgroundImgPath:nightPath.isEmpty ? nil:nightPath,backgroundImgBlur:nightBlur,backgroundJPEG:nightImage.isEmpty ? nil:nightImage)}
    var body:some View{
        List{
            Section("主题模式"){
                HStack(spacing:8){
                    appearanceButton("跟随系统",symbol:"circle.lefthalf.filled",value:.system)
                    appearanceButton("白天",symbol:"sun.max",value:.light)
                    appearanceButton("夜间",symbol:"moon",value:.dark)
                }.listRowBackground(Color.clear).listRowInsets(EdgeInsets(top:4,leading:0,bottom:4,trailing:0))
            }
            Section("外观"){
                NavigationLink{
                    ReaderAlternateIconSettingsView()
                }label:{
                    HStack(spacing:12){
                        Image(appliedIcon.isEmpty ? "ReaderDefaultIconPreview":appliedIcon+"Preview")
                            .resizable().scaledToFit().frame(width:30,height:30)
                            .clipShape(RoundedRectangle(cornerRadius:7))
                        Text("应用图标").foregroundStyle(.primary)
                    }.frame(minHeight:44)
                }
                NavigationLink{
                    fontSettings
                }label:{ReaderActionRow(title:"界面字号",symbol:"textformat.size",value:"\(Int((fontScale*100).rounded()))%")}
                NavigationLink{
                    coverSettings
                }label:{ReaderActionRow(title:"默认封面",symbol:"photo",value:defaultCover.isEmpty ? "系统默认":"自定义")}
                NavigationLink{
                    OriginalAppThemeLibraryView(currentDay:currentDay,currentNight:currentNight,apply:applyTheme,embedded:true)
                }label:{ReaderActionRow(title:"主题列表",symbol:"paintpalette")}
                NavigationLink{
                    themeSettings(night:false)
                }label:{ReaderActionRow(title:"白天主题",symbol:"sun.max")}
                NavigationLink{
                    themeSettings(night:true)
                }label:{ReaderActionRow(title:"夜间主题",symbol:"moon")}
            }
            Section{
                NavigationLink{
                    ReadingSettingsView(preferences:$preferences,conversion:$cleanup.conversion,embedded:true)
                }label:{ReaderActionRow(title:"阅读界面",symbol:"book.pages")}
                NavigationLink{
                    advancedSettings
                }label:{ReaderActionRow(title:"更多主题选项",symbol:"slider.horizontal.3")}
            }
        }.listStyle(.insetGrouped).navigationTitle("主题设置").readerThemedNavigation()
        .task{preferences=ReadingPreferences.decode(data);cleanup=CleanupPreferences.decode(cleanupData)}
        .onChange(of:cleanup){_,value in if let bytes=try? JSONEncoder().encode(value){cleanupData=bytes}}
        .onChange(of:preferences){_,value in if let bytes=try? JSONEncoder().encode(value.validated){data=bytes}}
    }
    private func appearanceButton(_ title:String,symbol:String,value:AppAppearance)->some View{
        Button{appearance=value}label:{
            VStack(spacing:8){
                Image(systemName:symbol).font(.title3)
                Text(LocalizedStringKey(title)).font(.subheadline)
            }.frame(maxWidth:.infinity,minHeight:84)
                .overlay(alignment:.topTrailing){Image(systemName:"checkmark").font(.caption.weight(.semibold)).opacity(appearance==value ? 1:0).padding(8)}
                .foregroundStyle(appearance==value ? chrome.accent:Color.primary)
                .background(appearance==value ? chrome.accent.opacity(0.12):Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:18))
                .contentShape(RoundedRectangle(cornerRadius:18))
        }.buttonStyle(.plain).accessibilityAddTraits(appearance==value ? .isSelected:[])
            .accessibilityIdentifier("theme.mode."+value.rawValue)
    }
    private var fontSettings:some View{
        Form{
            Section{
                Text("阅读，让文字更清晰").font(.system(size:20*fontScale,weight:.medium)).frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,16)
            }
            Section("界面字号"){
                ReaderNumberRow(title:"字体缩放",value:$fontScale,range:0.85...1.30,step:0.05,unit:"%")
                Button("恢复默认"){fontScale=1}
            }
        }.navigationTitle("界面字号").readerThemedNavigation()
    }
    private var coverSettings:some View{
        Form{Section{
            ReaderThemeImageRow(title:"默认封面",subtitle:"未提供封面时使用",bytes:$defaultCover)
        }}.navigationTitle("默认封面").readerThemedNavigation()
    }
    private func themeSettings(night:Bool)->some View{
        Form{
            Section("实时预览"){
                themePreview(night ? currentNight:currentDay)
                    .listRowInsets(EdgeInsets()).accessibilityIdentifier("theme.preview")
                if !originalColors {Toggle("使用自定义日夜配色",isOn:$originalColors)}
            }
            Section("配色"){
                color("主色调","",night ? $nightPrimary:$dayPrimary)
                color("强调色","",night ? $nightAccent:$dayAccent)
                color("背景色","",night ? $nightBackground:$dayBackground)
            }
            Section("背景"){
                ReaderThemeImageRow(title:"背景图片",subtitle:"",bytes:Binding(get:{night ? nightImage:dayImage},set:{if night{nightImage=$0;nightPath=""}else{dayImage=$0;dayPath=""}}))
                blurRow(night ? $nightBlur:$dayBlur)
            }
            Section{
                Button{beginSave(night:night)}label:{ReaderActionRow(title:"保存为新主题",symbol:"square.and.arrow.down")}
                Button{confirmingReset=true}label:{ReaderActionRow(title:"恢复默认配色",symbol:"arrow.counterclockwise")}
                    .confirmationDialog(night ? "恢复夜间配色并移除夜间背景图？":"恢复白天配色并移除白天背景图？",isPresented:$confirmingReset,titleVisibility:.visible){
                        Button("恢复默认",role:.destructive){resetTheme(night:night)}
                        Button("取消",role:.cancel){}
                    }
            }
        }.navigationTitle(night ? "夜间主题":"白天主题").readerThemedNavigation()
        .alert("保存主题",isPresented:$naming){TextField("主题名称",text:$themeName);Button("保存"){saveTheme()};Button("取消",role:.cancel){}}
        .alert("主题设置",isPresented:Binding(get:{message != nil},set:{if !$0{message=nil}})){Button("确定"){message=nil}}message:{Text(message ?? "")}
    }
    private func themePreview(_ theme:OriginalAppTheme)->some View{
        let background=Color(cgColor:ReadingPreferences.rgb(theme.background) ?? CGColor(gray:1,alpha:1))
        let tint=Color(cgColor:ReadingPreferences.rgb(theme.accent) ?? CGColor(gray:0,alpha:1))
        let sample=ReaderChrome(background:background,accent:tint,fontScale:fontScale,
                                image:theme.backgroundJPEG ?? Data(),imageBlur:Double(theme.backgroundImgBlur ?? 0),
                                symbolInk:ReaderChrome.symbolColor(theme.primary,over:theme.background))
        return VStack(alignment:.leading,spacing:12){
            HStack{
                Text("书架").font(.title2.bold())
                Spacer()
                Image(systemName:"plus.circle.fill").font(.title2).foregroundStyle(tint)
            }
            ReaderActionRow(title:"阅读历史",symbol:"clock",value:"今天")
                .padding(.horizontal,12).background(.regularMaterial,in:RoundedRectangle(cornerRadius:14))
        }.padding(16).background{ReaderPageBackground()}.clipped()
            .environment(\.readerChrome,sample).environment(\.colorScheme,theme.night ? .dark:.light)
            .accessibilityElement(children:.combine).accessibilityLabel(theme.night ? "夜间外观预览":"白天外观预览")
    }
    private var advancedSettings:some View{
        Form{
            Section{
                Toggle("使用自定义日夜配色",isOn:$originalColors)
            }
            Section("系统显示"){
                NavigationLink{
                    Form{
                        Section("启动界面"){Text("启动时显示内置阅读图标，打开应用后恢复所选主题。")}
                        Section("系统导航"){Text("导航栏与底栏使用系统材质；支持液态玻璃的系统采用原生玻璃效果。")}
                        Section("状态栏"){Text("状态栏文字随当前主题适配。")}
                    }.navigationTitle("系统显示").readerThemedNavigation()
                }label:{ReaderActionRow(title:"启动与系统导航",symbol:"iphone")}
            }
            Section{
                NavigationLink{
                    List{
                        Text("主题可保存配色和本地背景图片，也可通过主题列表导入或导出。")
                        Text("导入主题中的外部图片路径会保留；需要选择本地图片后才会显示。")
                        Text("界面字号影响应用菜单；正文的字体与排版在阅读界面中设置。")
                    }.navigationTitle("主题帮助").readerThemedNavigation()
                }label:{ReaderActionRow(title:"主题帮助",symbol:"questionmark.circle")}
            }
        }.navigationTitle("更多主题选项").readerThemedNavigation()
    }
    private func resetTheme(night:Bool){
        if night{nightPrimary="546E7A";nightAccent="D84315";nightBackground="212121";nightBottom="303030";nightImage=Data();nightPath="";nightBlur=0;nightTransparent=false}
        else{dayPrimary="795548";dayAccent="E53935";dayBackground="F5F5F5";dayBottom="EEEEEE";dayImage=Data();dayPath="";dayBlur=0;dayTransparent=false}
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
    private func blurRow(_ value:Binding<Int>)->some View{ReaderNumberRow(title:"背景图片模糊度",value:Binding(get:{Double(value.wrappedValue)},set:{value.wrappedValue=Int($0)}),range:0...100,unit:"")}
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
