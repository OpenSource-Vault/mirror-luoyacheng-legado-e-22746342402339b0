import SwiftUI
import TypographyCore
import DiagnosticsCore

struct AppearanceSettingsView:View{
    @Binding var appearance:AppAppearance
    @Binding var accent:AppAccent
    @AppStorage("reader.preferences.v1") private var data=Data()
    @State private var preferences=ReadingPreferences()
    @State private var reading=false
    var body:some View{
        Form{
            Section("应用主题"){
                Picker("显示模式",selection:$appearance){
                    Text("跟随系统").tag(AppAppearance.system);Text("浅色").tag(AppAppearance.light);Text("深色").tag(AppAppearance.dark)
                }
                Picker("强调色",selection:$accent){
                    Text("蓝色").tag(AppAccent.blue);Text("青色").tag(AppAccent.teal);Text("紫色").tag(AppAccent.purple);Text("粉色").tag(AppAccent.rose);Text("黑白").tag(AppAccent.neutral)
                }
            }
            Section("小说阅读"){
                Button("字体、排版与阅读背景"){preferences=ReadingPreferences.decode(data);reading=true}
                Text("阅读背景可以独立于应用深浅色设置。").font(.caption)
            }
            Button("恢复应用默认外观"){appearance = .system;accent = .blue}
        }.navigationTitle("外观与阅读")
        .sheet(isPresented:$reading){ReadingSettingsView(preferences:$preferences)}
        .onChange(of:preferences){_,value in if let bytes=try? JSONEncoder().encode(value.validated){data=bytes}}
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
