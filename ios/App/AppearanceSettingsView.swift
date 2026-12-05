import SwiftUI
import TypographyCore
import DiagnosticsCore
import ContentCore
import UIKit

struct AppearanceSettingsView:View{
    @Binding var appearance:AppAppearance
    @Binding var accent:AppAccent
    @AppStorage("reader.preferences.v1") private var data=Data()
    @State private var preferences=ReadingPreferences()
    @State private var reading=false
    @State private var themeList=false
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
    var body:some View{
        Form{
            Section{
                Picker("主题模式",selection:$appearance){Text("跟随系统").tag(AppAppearance.system);Text("日间").tag(AppAppearance.light);Text("夜间").tag(AppAppearance.dark)}
                Toggle("使用原版日夜配色",isOn:$originalColors)
                Button("主题列表"){themeList=true}
                Button("阅读界面"){preferences=ReadingPreferences.decode(data);cleanup=CleanupPreferences.decode(cleanupData);reading=true}
            }
            Section("日间"){
                color("主色",$dayPrimary);color("强调色",$dayAccent);color("背景色",$dayBackground);color("导航栏颜色",$dayBottom)
                Button("恢复默认"){dayPrimary="795548";dayAccent="E53935";dayBackground="F5F5F5";dayBottom="EEEEEE"}
            }
            Section("夜间"){
                color("主色",$nightPrimary);color("强调色",$nightAccent);color("背景色",$nightBackground);color("导航栏颜色",$nightBottom)
                Button("恢复默认"){nightPrimary="546E7A";nightAccent="D84315";nightBackground="212121";nightBottom="303030"}
            }
        }.navigationTitle("主题设置")
        .sheet(isPresented:$themeList){NavigationStack{List(OriginalAppTheme.defaults){theme in Button{applyTheme(theme);themeList=false}label:{HStack{Text(theme.name);Spacer();ForEach([theme.primary,theme.accent,theme.background,theme.bottom],id:\.self){hex in Circle().fill(Color(cgColor:ReadingPreferences.rgb(hex)!)).frame(width:24,height:24)}}}.buttonStyle(.plain)}.navigationTitle("主题列表").toolbar{ToolbarItem(placement:.cancellationAction){Button("关闭"){themeList=false}}}}}
        .sheet(isPresented:$reading){ReadingSettingsView(preferences:$preferences,conversion:$cleanup.conversion)}
        .onChange(of:cleanup){_,value in if let bytes=try? JSONEncoder().encode(value){cleanupData=bytes}}
        .onChange(of:preferences){_,value in if let bytes=try? JSONEncoder().encode(value.validated){data=bytes}}
    }
    private func applyTheme(_ theme:OriginalAppTheme){
        originalColors=true
        if theme.night{nightPrimary=theme.primary;nightAccent=theme.accent;nightBackground=theme.background;nightBottom=theme.bottom;appearance = .dark}
        else{dayPrimary=theme.primary;dayAccent=theme.accent;dayBackground=theme.background;dayBottom=theme.bottom;appearance = .light}
    }
    private func color(_ title:String,_ hex:Binding<String>)->some View{
        ColorPicker(title,selection:Binding(get:{Color(cgColor:ReadingPreferences.rgb(hex.wrappedValue) ?? CGColor(gray:0,alpha:1))},set:{value in
            let c=UIColor(value);var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=0
            if c.getRed(&r,green:&g,blue:&b,alpha:&a){hex.wrappedValue=String(format:"%02X%02X%02X",Int(r*255),Int(g*255),Int(b*255))}
        }),supportsOpacity:false)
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
        }.navigationTitle("兼容范围")
    }
}
