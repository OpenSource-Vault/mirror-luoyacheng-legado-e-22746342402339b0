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
    @State private var keyword=""
    @State private var sourceGroup:String?
    private var groupNames:[String]{SourceQuery.groups(in:sources.filter{$0.kind == .rss && $0.enabled},kind:.rss)}
    @State private var editing:SourceDocument?
    @State private var deleting:SourceDocument?
    @State private var error:String?
    @State private var icons:[String:UIImage]=[:]
    @State private var iconTask:Task<Void,Never>?
    @State private var iconSource:SourceDocument?
    private var visible:[SourceDocument]{SourceQuery(kind:.rss,enabled:.enabled,sort:.priority).apply(to:sources).filter{source in
        (sourceGroup == nil || source.groups.contains(sourceGroup ?? "")) && source.matchesHomeQuery(keyword)
    }}
    var body:some View{
        List{
            if visible.isEmpty{ContentUnavailableView("暂无匹配的订阅源",systemImage:"newspaper",description:Text("请在订阅源管理中添加来源，或调整搜索与分组。"))}
            Section{
                ForEach(visible){source in
                    NavigationLink{
                        FeedReaderView(sources:$sources,repository:repository,transport:transport,loginRegistry:loginRegistry,initialSourceID:source.id)
                    }label:{
                        HStack(spacing:16){
                            Group{if let image=icons[iconKey(source)]{Image(uiImage:image).resizable().scaledToFit()}else{Image("image_rss").resizable().scaledToFit()}}.frame(width:36,height:36).clipShape(RoundedRectangle(cornerRadius:8))
                            Text(source.name).font(.body).foregroundStyle(.primary).lineLimit(2)
                        }.frame(minHeight:44,alignment:.leading)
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
            }
        }.listStyle(.insetGrouped).scrollContentBackground(.hidden).background{ReaderPageBackground()}.navigationTitle("订阅").readerThemedNavigation(root:true)
        .toolbar{
            ToolbarItem(placement:.topBarTrailing){NavigationLink{FeedReaderView(sources:$sources,repository:repository,transport:transport,loginRegistry:loginRegistry,initialFilter:"favorite")}label:{ReaderHeaderIcon(name:"star.fill")}}
            ToolbarItem(placement:.topBarTrailing){Menu{Button{sourceGroup=nil}label:{if sourceGroup==nil{Label("全部",systemImage:"checkmark")}else{Text("全部")}};ForEach(groupNames,id:\.self){name in Button{sourceGroup=name}label:{if sourceGroup==name{Label(name,systemImage:"checkmark")}else{Text(name)}}}}label:{ReaderHeaderIcon(name:"rectangle.3.group")}.accessibilityLabel("订阅分组")}
            ToolbarItem(placement:.topBarTrailing){NavigationLink{SourceManagerView(kind:.rss,records:$sources,repository:repository,loginRegistry:loginRegistry,transport:transport)}label:{ReaderHeaderIcon(name:"gearshape")}}
        }
        .searchable(text:$keyword,placement:.navigationBarDrawer(displayMode:.always),prompt:"筛选订阅源")
        .sheet(item:$editing){source in SourceFieldEditor(kind:.rss,original:source,repository:repository){sources=$0}}
        .confirmationDialog("删除订阅源？",isPresented:Binding(get:{deleting != nil},set:{if !$0{deleting=nil}}),titleVisibility:.visible){Button("删除",role:.destructive){if let source=deleting{change{
            try loginRegistry.authorizationStore.revoke(sourceKey:source.id)
            return try await repository.delete(ids:[source.id])
        };deleting=nil}}}message:{Text("删除订阅源及该源已保存的文章、已读记录与收藏："+(deleting?.name ?? ""))}
        .confirmationDialog("访问订阅源以获取图标？",isPresented:Binding(get:{iconSource != nil},set:{if !$0{iconSource=nil}}),titleVisibility:.visible){Button("加载"){if let source=iconSource{loadIcon(source)};iconSource=nil}}message:{Text(iconConsent)}
        .onChange(of:groupNames){_,names in if let sourceGroup,!names.contains(sourceGroup){self.sourceGroup=nil}}
        .onDisappear{iconTask?.cancel()}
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
        iconTask=Task{@MainActor in
            defer{iconTask=nil}
            do{
                guard try await repository.load().contains(source) else{throw SearchFailure.permission}
                let image=try await ReaderSourceImage.load(raw,source:source,transport:transport,allowCrossOrigin:true)
                try Task.checkCancellation()
                guard try await repository.load().contains(source),sources.contains(source) else{return}
                if icons.count>=32{icons.removeAll()};icons[iconKey(source)]=image
            }
            catch is CancellationError{}catch{self.error="订阅图标加载失败，已保留默认图标"}
        }
    }
    private func change(_ action:@escaping @MainActor ()async throws->[SourceDocument]){Task{@MainActor in do{sources=try await action()}catch{self.error=error.localizedDescription}}}
}
