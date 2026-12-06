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
                            Text(name.map{"原版图标 "+String($0.dropFirst("Launcher".count))} ?? "默认图标").font(.system(size:14*chrome.fontScale)).foregroundStyle(.primary)
                            Image(systemName:selected==name ? "checkmark.circle.fill":"circle").foregroundStyle(selected==name ? chrome.accent:.secondary)
                        }.frame(maxWidth:.infinity)
                    }.buttonStyle(.plain).disabled(changing || !UIApplication.shared.supportsAlternateIcons)
                    .accessibilityAddTraits(selected==name ? .isSelected:[])
                }
            }.padding(20)
            if !UIApplication.shared.supportsAlternateIcons{Text("当前系统或安装方式不支持备用图标切换。").foregroundStyle(.secondary).padding()}
        }.background{ReaderPageBackground()}.navigationTitle("应用图标").navigationBarTitleDisplayMode(.inline)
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
