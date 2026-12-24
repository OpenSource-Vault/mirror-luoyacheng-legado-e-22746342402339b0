// SPDX-License-Identifier: GPL-3.0-only
// Layout port of CCSSNE/legado fragment_rss.xml and item_rss.xml.
import SwiftUI
import UIKit
import SourceCore
import StorageCore
import BookSearchCore
import NetworkCore
import WebLoginCore

@MainActor struct OriginalRSSHomeView:View{
    @Binding var sources:[SourceDocument]
    let repository:SourceRepository
    let transport:AnonymousSearchTransport
    let loginRegistry:LoginRegistry
    @Environment(\.readerChrome) private var chrome
    let showsNavigationTitle:Bool
    @StateObject private var browseState:SubscriptionBrowseState
    private var groupNames:[String]{SourceQuery.groups(in:sources.filter{$0.kind == .rss && $0.enabled},kind:.rss)}
    @State private var editing:SourceDocument?
    @State private var deleting:SourceDocument?
    @State private var error:String?
    @State private var iconRequestID=UUID()
    @State private var iconTask:Task<Void,Never>?
    @State private var iconSource:SourceDocument?
    private var visible:[SourceDocument]{SourceQuery(kind:.rss,enabled:.enabled,sort:.priority).apply(to:sources).filter{source in
        (browseState.sourceGroup == nil || source.groups.contains(browseState.sourceGroup ?? "")) && source.matchesHomeQuery(browseState.keyword)
    }}
    init(sources:Binding<[SourceDocument]>,repository:SourceRepository,transport:AnonymousSearchTransport,
         loginRegistry:LoginRegistry,browseState:SubscriptionBrowseState?=nil,showsNavigationTitle:Bool=true){
        _sources=sources;self.repository=repository;self.transport=transport;self.loginRegistry=loginRegistry
        self.showsNavigationTitle=showsNavigationTitle
        _browseState=StateObject(wrappedValue:browseState ?? SubscriptionBrowseState())
    }
    var body:some View{
        if showsNavigationTitle{
            sourceList.searchable(text:$browseState.keyword,placement:.navigationBarDrawer(displayMode:.always),prompt:"筛选订阅源")
        }else{
            sourceList.safeAreaInset(edge:.top,spacing:0){
                SourceFilterField(text:$browseState.keyword,prompt:"筛选订阅源")
                    .frame(height:52).padding(.horizontal,8).background{ReaderPageBackground()}
            }.scrollDismissesKeyboard(.interactively)
        }
    }
    private var sourceList:some View{
        List{
            if visible.isEmpty{ContentUnavailableView("暂无匹配的订阅源",systemImage:"newspaper",description:Text("请在订阅源管理中添加来源，或调整搜索与分组。"))}
            Section{
                ForEach(visible){source in
                    NavigationLink{
                        FeedReaderView(sources:$sources,repository:repository,transport:transport,loginRegistry:loginRegistry,initialSourceID:source.id)
                    }label:{
                        HStack(spacing:16){
                            Group{if let image=browseState.icons[iconKey(source)]{Image(uiImage:image).resizable().scaledToFit()}else{Image("image_rss").resizable().scaledToFit()}}.frame(width:36,height:36).clipShape(RoundedRectangle(cornerRadius:8))
                            Text(source.name).font(.body).foregroundStyle(.primary).lineLimit(2)
                        }.frame(minHeight:44,alignment:.leading)
                    }.buttonStyle(.plain).accessibilityIdentifier("feeds.source."+source.id).contextMenu{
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
            }
        }.listStyle(.insetGrouped).scrollContentBackground(.hidden).background{ReaderPageBackground()}.navigationTitle(showsNavigationTitle ? "订阅":"").readerThemedNavigation(root:true)
        .toolbar{
            ToolbarItem(placement:.topBarTrailing){NavigationLink{FeedReaderView(sources:$sources,repository:repository,transport:transport,loginRegistry:loginRegistry,initialFilter:"favorite")}label:{ReaderHeaderIcon(name:"star.fill")}.accessibilityLabel("订阅收藏")}
            ToolbarItem(placement:.topBarTrailing){
                ReaderAnchoredMenu(title:"订阅分组",symbol:"rectangle.3.group",width:260){
                    ReaderMenuButton(title:"全部",symbol:"square.grid.2x2",selected:browseState.sourceGroup==nil){browseState.sourceGroup=nil}
                    ForEach(groupNames,id:\.self){name in
                        ReaderMenuButton(title:name,symbol:"folder",selected:browseState.sourceGroup==name){browseState.sourceGroup=name}
                    }
                }
            }
            ToolbarItem(placement:.topBarTrailing){NavigationLink{SourceManagerView(kind:.rss,records:$sources,repository:repository,loginRegistry:loginRegistry,transport:transport)}label:{ReaderHeaderIcon(name:"gearshape")}.accessibilityLabel("订阅源管理")}
        }

        .sheet(item:$editing){source in SourceFieldEditor(kind:.rss,original:source,repository:repository){sources=$0}}
        .confirmationDialog("删除订阅源？",isPresented:Binding(get:{deleting != nil},set:{if !$0{deleting=nil}}),titleVisibility:.visible){Button("删除",role:.destructive){if let source=deleting{change{
            try loginRegistry.authorizationStore.revoke(sourceKey:source.id)
            return try await repository.delete(ids:[source.id])
        };deleting=nil}}}message:{Text("删除订阅源及该源已保存的文章、已读记录与收藏："+(deleting?.name ?? ""))}
        .confirmationDialog("访问订阅源以获取图标？",isPresented:Binding(get:{iconSource != nil},set:{if !$0{iconSource=nil}}),titleVisibility:.visible){Button("加载"){if let source=iconSource{loadIcon(source)};iconSource=nil}}message:{Text(iconConsent)}
        .onChange(of:groupNames){_,names in if let group=browseState.sourceGroup,!names.contains(group){browseState.sourceGroup=nil}}
        .onDisappear{iconRequestID=UUID();iconTask?.cancel();iconTask=nil}
        .alert("订阅",isPresented:Binding(get:{error != nil},set:{if !$0{error=nil}})){Button("确定"){error=nil}}message:{Text(error ?? "")}
    }
    private func iconKey(_ source:SourceDocument)->String{source.id+"\u{1f}"+(source.fields["sourceIcon"]?.string ?? "")}
    private var iconConsent:String{
        guard let source=iconSource,let raw=source.fields["sourceIcon"]?.string,
              let (_,url)=ReaderSourceImage.target(raw,source:source,allowCrossOrigin:true),let host=HTTPSOrigin(url) else{return "没有可授权的 HTTPS 图标地址。"}
        return "仅访问 "+host.display+" 的这一张图标。匿名 HTTPS，不携带书源请求头、Cookie 或脚本，不跟随重定向。"
    }
    private func loadIcon(_ source:SourceDocument){
        guard iconTask==nil,let raw=source.fields["sourceIcon"]?.string,!raw.isEmpty else{return}
        let token=UUID();iconRequestID=token
        iconTask=Task{@MainActor in
            defer{if iconRequestID==token{iconTask=nil}}
            do{
                guard try await repository.load().contains(source) else{throw SearchFailure.permission}
                let image=try await ReaderSourceImage.load(raw,source:source,transport:transport,allowCrossOrigin:true)
                try Task.checkCancellation()
                guard try await repository.load().contains(source),sources.contains(source),iconRequestID==token else{return}
                if browseState.icons.count>=32{browseState.icons.removeAll()};browseState.icons[iconKey(source)]=image
            }
            catch is CancellationError{}catch{if iconRequestID==token{self.error="订阅图标加载失败，已保留默认图标"}}
        }
    }
    private func change(_ action:@escaping @MainActor ()async throws->[SourceDocument]){Task{@MainActor in do{sources=try await action()}catch{self.error=error.localizedDescription}}}
}
