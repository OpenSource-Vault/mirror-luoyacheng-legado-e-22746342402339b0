// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UIKit

@MainActor struct ReaderAlternateIconSettingsView:View{
    @Environment(\.readerChrome) private var chrome
    @AppStorage("reader.appliedAlternateIcon") private var appliedIcon=""
    @AppStorage("reader.hasAppliedAlternateIcon") private var hasAppliedIcon=false
    @Environment(\.scenePhase) private var scenePhase
    private var selected:String?{appliedIcon.isEmpty ? nil:appliedIcon}
    @State private var changing=false
    @State private var error:String?
    private var choices:[String?]{[nil]+(1...7).map{Optional("Launcher\($0)")}}
    var body:some View{
        ScrollView{
            LazyVGrid(columns:[GridItem(.adaptive(minimum:100),spacing:16)],spacing:22){
                ForEach(choices,id:\.self){name in
                    Button{change(name)}label:{
                        VStack(spacing:8){
                            Image(name.map{$0+"Preview"} ?? "ReaderDefaultIconPreview").resizable().scaledToFit().frame(width:64,height:64).clipShape(RoundedRectangle(cornerRadius:14))
                                .overlay(alignment:.topTrailing){
                                    if selected==name{Image(systemName:"checkmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.white,chrome.accent).offset(x:5,y:-5)}
                                }
                            Text(name.map{"原版图标 "+String($0.dropFirst("Launcher".count))} ?? "默认图标").font(.system(size:14*chrome.fontScale)).foregroundStyle(.primary)
                        }.frame(maxWidth:.infinity)
                    }.buttonStyle(.plain).disabled(changing || !UIApplication.shared.supportsAlternateIcons)
                    .accessibilityAddTraits(selected==name ? .isSelected:[])
                }
            }.padding(20)
            NavigationLink{
                List{
                    Section("自定义图标"){
                        Text("当前可以切换本安装包提供的图标。新的桌面图标需要随新版安装包加入，不能直接把相册图片设为应用图标。")
                    }
                    Section("准备图片"){
                        Text("准备正方形、没有透明背景的原始图片，交给应用维护者加入下一版图标列表。")
                    }
                }.navigationTitle("自定义图标").readerThemedNavigation()
            }label:{
                HStack{ReaderActionRow(title:"自定义图标",symbol:"paintbrush.pointed");Image(systemName:"chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)}
                    .padding(16).readerGlass(radius:20)
            }.buttonStyle(.plain).padding(.horizontal,20)
            if !UIApplication.shared.supportsAlternateIcons{Text("当前系统或安装方式不支持备用图标切换。").foregroundStyle(.secondary).padding()}
        }.background{ReaderPageBackground()}.navigationTitle("应用图标").readerThemedNavigation()
        .onAppear{reconcile()}
        .onChange(of:scenePhase){_,phase in if phase == .active,!changing{reconcile()}}
        .alert("应用图标",isPresented:Binding(get:{error != nil},set:{if !$0{error=nil}})){Button("确定"){error=nil}}message:{Text(error ?? "")}
    }
    private func reconcile(){
        if !hasAppliedIcon,let name=UIApplication.shared.alternateIconName,choices.contains(Optional(name)){appliedIcon=name;hasAppliedIcon=true}
        // A nil read during an icon change is not proof of a default icon.
        // Retain the last successful system callback until a new change succeeds.
    }
    private func change(_ name:String?){
        guard !changing,UIApplication.shared.supportsAlternateIcons else{return}
        changing=true
        UIApplication.shared.setAlternateIconName(name){failure in
            Task{@MainActor in
                changing=false
                if let failure{error=failure.localizedDescription}
                else{appliedIcon=name ?? "";hasAppliedIcon=true}
            }
        }
    }
}
