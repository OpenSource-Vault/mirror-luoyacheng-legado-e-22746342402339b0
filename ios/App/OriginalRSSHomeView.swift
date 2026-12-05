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
    @State private var keyword=""
    @State private var group:String?
    private var visible:[SourceDocument]{sources.filter{source in
        source.kind == .rss && source.enabled && (group.map{g in source.groups.contains(g)} ?? true) && (keyword.isEmpty || source.name.localizedCaseInsensitiveContains(keyword))
    }}
    var body:some View{
        ScrollView{
            if visible.isEmpty{Text("RSS 源目前为空！").foregroundStyle(.secondary).frame(maxWidth:.infinity).padding(.top,100)}
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:0),count:4),spacing:0){
                ForEach(visible){source in
                    NavigationLink{
                        FeedReaderView(sources:$sources,repository:repository,transport:transport,loginRegistry:loginRegistry,initialSourceID:source.id)
                    }label:{
                        VStack(spacing:16){
                            Image(systemName:"newspaper").font(.system(size:24)).frame(width:50,height:50)
                                .foregroundStyle(Color.accentColor).background(Color(uiColor:.secondarySystemBackground),in:RoundedRectangle(cornerRadius:12))
                            Text(source.name).font(.system(size:13)).foregroundStyle(.secondary).multilineTextAlignment(.center).lineLimit(2,reservesSpace:true)
                        }.frame(maxWidth:.infinity).padding(.vertical,16).padding(.horizontal,4)
                    }.buttonStyle(.plain)
                }
            }
        }.navigationTitle("订阅").navigationBarTitleDisplayMode(.inline)
        .toolbar{
            ToolbarItem(placement:.principal){TextField("搜索",text:$keyword).textFieldStyle(.plain).font(.subheadline)}
            ToolbarItem(placement:.topBarTrailing){NavigationLink{FeedReaderView(sources:$sources,repository:repository,transport:transport,loginRegistry:loginRegistry,initialFilter:"favorite")}label:{Image(systemName:"star")}}
            ToolbarItem(placement:.topBarTrailing){Menu{
                Button("全部"){group=nil}
                ForEach(SourceQuery.groups(in:sources,kind:.rss),id:\.self){name in Button(name){group=name}}
            }label:{Image(systemName:"square.stack")}}
            ToolbarItem(placement:.topBarTrailing){NavigationLink{SourceManagerView(kind:.rss,records:$sources,repository:repository,loginRegistry:loginRegistry)}label:{Image(systemName:"gearshape")}}
        }
    }
}
