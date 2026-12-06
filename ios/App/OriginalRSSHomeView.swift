// SPDX-License-Identifier: GPL-3.0-only
// Layout port of CCSSNE/legado fragment_rss.xml and item_rss.xml.
import SwiftUI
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
    @State private var editing:SourceDocument?
    @State private var deleting:SourceDocument?
    @State private var error:String?
    private var visible:[SourceDocument]{SourceQuery(kind:.rss,enabled:.enabled,sort:.priority).apply(to:sources).filter{source in
        source.kind == .rss && source.enabled && (group.map{g in source.groups.contains(g)} ?? true) && (keyword.isEmpty || (keyword.hasPrefix("group:") ? source.groups.contains(String(keyword.dropFirst(6))):source.name.localizedCaseInsensitiveContains(keyword)))
    }}
    var body:some View{
        ScrollView{
            if visible.isEmpty{Text("RSS 源目前为空！").foregroundStyle(.secondary).frame(maxWidth:.infinity).padding(.top,100)}
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:0),count:4),spacing:14){
                ForEach(visible){source in
                    NavigationLink{
                        FeedReaderView(sources:$sources,repository:repository,transport:transport,loginRegistry:loginRegistry,initialSourceID:source.id)
                    }label:{
                        VStack(spacing:10){
                            Image("image_rss").resizable().scaledToFit().frame(width:52,height:52).padding(2).background(Color.white,in:RoundedRectangle(cornerRadius:12)).clipShape(RoundedRectangle(cornerRadius:12))
                            Text(source.name).font(.system(size:14*chrome.fontScale)).foregroundStyle(.secondary).multilineTextAlignment(.center).lineLimit(2,reservesSpace:true)
                        }.frame(maxWidth:.infinity).padding(.vertical,12).padding(.horizontal,3)
                    }.buttonStyle(.plain).contextMenu{
                        Button("置顶"){change{try await repository.moveSources(ids:[source.id],toTop:true)}}
                        Button("编辑"){editing=source}
                        Button("禁用源"){change{
                            try loginRegistry.authorizationStore.revoke(sourceKey:source.id)
                            return try await repository.patch(ids:[source.id],patch:SourceMetadataPatch(enabled:false))
                        }}
                        Button("删除",role:.destructive){deleting=source}
                    }
                }
            }.padding(.horizontal,8).padding(.top,8)
        }.background{ReaderPageBackground()}.navigationTitle("订阅").navigationBarTitleDisplayMode(.inline)
        .toolbar{
            ToolbarItem(placement:.principal){ReaderHeaderSearch(placeholder:"订阅",text:$keyword)}
            ToolbarItem(placement:.topBarTrailing){NavigationLink{FeedReaderView(sources:$sources,repository:repository,transport:transport,loginRegistry:loginRegistry,initialFilter:"favorite")}label:{ReaderHeaderIcon(name:"star.fill")}}
            ToolbarItem(placement:.topBarTrailing){Menu{
                Button("全部"){group=nil;keyword=""}
                ForEach(Array(Set(sources.filter{$0.kind == .rss && $0.enabled}.flatMap(\.groups))).sorted(),id:\.self){name in Button(name){group=name;keyword=""}}
            }label:{ReaderHeaderIcon(name:"square.stack")}.tint(chrome.headerInk)}
            ToolbarItem(placement:.topBarTrailing){NavigationLink{SourceManagerView(kind:.rss,records:$sources,repository:repository,loginRegistry:loginRegistry)}label:{ReaderHeaderIcon(name:"gearshape")}}
        }
        .sheet(item:$editing){source in SourceFieldEditor(kind:.rss,original:source,repository:repository){sources=$0}}
        .confirmationDialog("删除订阅源？",isPresented:Binding(get:{deleting != nil},set:{if !$0{deleting=nil}}),titleVisibility:.visible){Button("删除",role:.destructive){if let source=deleting{change{
            try loginRegistry.authorizationStore.revoke(sourceKey:source.id)
            return try await repository.delete(ids:[source.id])
        };deleting=nil}}}message:{Text("同时删除该源缓存和收藏："+(deleting?.name ?? ""))}
        .alert("订阅",isPresented:Binding(get:{error != nil},set:{if !$0{error=nil}})){Button("确定"){error=nil}}message:{Text(error ?? "")}
    }
    private func change(_ action:@escaping @MainActor ()async throws->[SourceDocument]){Task{@MainActor in do{sources=try await action()}catch{self.error=error.localizedDescription}}}
}
