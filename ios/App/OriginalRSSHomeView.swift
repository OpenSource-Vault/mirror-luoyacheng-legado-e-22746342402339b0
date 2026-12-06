// SPDX-License-Identifier: GPL-3.0-only
// Layout port of CCSSNE/legado fragment_rss.xml and item_rss.xml.
import SwiftUI
import UIKit
import SourceCore
import StorageCore
import BookSearchCore
import WebLoginCore

@MainActor struct OriginalRSSHomeView:View{
    @Binding var sources:[SourceDocument]
    let repository:SourceRepository
    let transport:AnonymousSearchTransport
    let loginRegistry:LoginRegistry
    @Environment(\.readerChrome) private var chrome
    @State private var keyword=""
    @State private var group:String?
    @State private var groupPopup=false
    private var groupNames:[String]{SourceQuery.groups(in:sources.filter{$0.kind == .rss && $0.enabled},kind:.rss)}
    @State private var editing:SourceDocument?
    @State private var deleting:SourceDocument?
    @State private var error:String?
    @State private var icons:[String:UIImage]=[:]
    @State private var iconTask:Task<Void,Never>?
    @State private var iconSource:SourceDocument?
    private var visible:[SourceDocument]{SourceQuery(kind:.rss,enabled:.enabled,sort:.priority).apply(to:sources).filter{source in
        source.kind == .rss && source.enabled && (group.map{g in source.groups.contains(g)} ?? true) && (keyword.isEmpty || (keyword.hasPrefix("group:") ? source.groups.contains(String(keyword.dropFirst(6))):source.name.localizedCaseInsensitiveContains(keyword)))
    }}
    var body:some View{
        ScrollView{
            if visible.isEmpty{Text("RSS 源目前为空！").foregroundStyle(.secondary).frame(maxWidth:.infinity).padding(.top,100)}
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:0),count:4),spacing:20){
                ForEach(visible){source in
                    NavigationLink{
                        FeedReaderView(sources:$sources,repository:repository,transport:transport,loginRegistry:loginRegistry,initialSourceID:source.id)
                    }label:{
                        VStack(spacing:16){
                            Group{if let image=icons[iconKey(source)]{Image(uiImage:image).resizable().scaledToFit()}else{Image("image_rss").resizable().scaledToFit()}}.frame(width:52,height:52).padding(2).background(Color.white,in:RoundedRectangle(cornerRadius:12)).clipShape(RoundedRectangle(cornerRadius:12))
                            Text(source.name).font(.system(size:14*chrome.fontScale)).foregroundStyle(.secondary).multilineTextAlignment(.center).lineLimit(2,reservesSpace:true)
                        }.frame(maxWidth:.infinity,minHeight:110,alignment:.top).padding(.vertical,8).padding(.horizontal,3)
                    }.buttonStyle(.plain).contextMenu{
                        Button("置顶"){change{try await repository.moveSources(ids:[source.id],toTop:true)}}
                        Button("编辑"){editing=source}
                        if let raw=source.fields["sourceIcon"]?.string,!raw.isEmpty{Button("加载源图标"){iconSource=source}.disabled(iconTask != nil)}
                        Button("禁用源"){change{
                            try loginRegistry.authorizationStore.revoke(sourceKey:source.id)
                            return try await repository.patch(ids:[source.id],patch:SourceMetadataPatch(enabled:false))
                        }}
                        Button("删除",role:.destructive){deleting=source}
                    }
                }
            }.padding(.horizontal,8).padding(.top,8)
        }.background{ReaderPageBackground()}.navigationTitle("订阅").navigationBarTitleDisplayMode(.inline)
        .overlay{
            if groupPopup{
                ReaderOriginalPopup(count:groupNames.count+1,close:{groupPopup=false}){
                    Button{group=nil;keyword="";groupPopup=false}label:{ReaderPopupRow(title:"全部")}.buttonStyle(.plain)
                    ForEach(groupNames,id:\.self){name in
                        Button{group=name;keyword="";groupPopup=false}label:{ReaderPopupRow(title:name)}.buttonStyle(.plain)
                    }
                }
            }
        }
        .toolbar{
            ToolbarItem(placement:.principal){ReaderHeaderSearch(placeholder:"订阅",text:$keyword)}
            ToolbarItem(placement:.topBarTrailing){NavigationLink{FeedReaderView(sources:$sources,repository:repository,transport:transport,loginRegistry:loginRegistry,initialFilter:"favorite")}label:{ReaderHeaderIcon(name:"star.fill")}}
            ToolbarItem(placement:.topBarTrailing){Button{groupPopup.toggle()}label:{ReaderHeaderIcon(name:"rectangle.3.group")}.tint(chrome.headerInk).accessibilityLabel("订阅分组")}
            ToolbarItem(placement:.topBarTrailing){NavigationLink{SourceManagerView(kind:.rss,records:$sources,repository:repository,loginRegistry:loginRegistry,transport:transport)}label:{ReaderHeaderIcon(name:"gearshape")}}
        }
        .sheet(item:$editing){source in SourceFieldEditor(kind:.rss,original:source,repository:repository){sources=$0}}
        .confirmationDialog("删除订阅源？",isPresented:Binding(get:{deleting != nil},set:{if !$0{deleting=nil}}),titleVisibility:.visible){Button("删除",role:.destructive){if let source=deleting{change{
            try loginRegistry.authorizationStore.revoke(sourceKey:source.id)
            return try await repository.delete(ids:[source.id])
        };deleting=nil}}}message:{Text("删除订阅源及普通缓存，保留已收藏文章："+(deleting?.name ?? ""))}
        .confirmationDialog("访问订阅源以获取图标？",isPresented:Binding(get:{iconSource != nil},set:{if !$0{iconSource=nil}}),titleVisibility:.visible){Button("加载"){if let source=iconSource{loadIcon(source)};iconSource=nil}}message:{Text("仅当前订阅源的匿名 HTTPS 访问；不执行脚本。")}
        .onDisappear{iconTask?.cancel()}
        .alert("订阅",isPresented:Binding(get:{error != nil},set:{if !$0{error=nil}})){Button("确定"){error=nil}}message:{Text(error ?? "")}
    }
    private func iconKey(_ source:SourceDocument)->String{source.id+"\u{1f}"+(source.fields["sourceIcon"]?.string ?? "")}
    private func loadIcon(_ source:SourceDocument){
        guard iconTask==nil,let raw=source.fields["sourceIcon"]?.string,!raw.isEmpty else{return}
        iconTask=Task{@MainActor in
            defer{iconTask=nil}
            do{let image=try await ReaderSourceImage.load(raw,source:source,transport:transport);try Task.checkCancellation();guard sources.contains(source) else{return};if icons.count>=32{icons.removeAll()};icons[iconKey(source)]=image}
            catch is CancellationError{}catch{self.error="订阅图标加载失败，已保留默认图标"}
        }
    }
    private func change(_ action:@escaping @MainActor ()async throws->[SourceDocument]){Task{@MainActor in do{sources=try await action()}catch{self.error=error.localizedDescription}}}
}
