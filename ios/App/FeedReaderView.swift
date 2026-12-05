import SwiftUI
import SigmaCore
import SourceCore
import StorageCore
import BookSearchCore
import WebLoginCore
import RSSCore

@MainActor struct FeedReaderView:View{
    @Binding var sources:[SourceDocument]
    let repository:SourceRepository
    let transport:AnonymousSearchTransport
    let loginRegistry:LoginRegistry
    var initialSourceID:String?=nil
    var initialFilter="all"
    @State private var initialized=false
    @State private var articles:[FeedArticle]=[]
    @State private var sourceID:String?=nil
    @State private var group:String?=nil
    @State private var filter="all"
    @State private var keyword=""
    @State private var message=""
    @State private var work:Task<Void,Never>?
    @State private var confirmation=false
    @State private var batchConfirmation=false
    @State private var clearing=false
    @State private var adding=false
    @State private var address=""
    @State private var name=""
    private var feeds:[SourceDocument]{sources.filter{$0.kind == .rss}}
    private var selected:SourceDocument?{feeds.first{$0.id==sourceID}}
    private var groups:[String]{SourceQuery.groups(in:sources,kind:.rss)}
    private var visible:[FeedArticle]{
        let ids=Set(feeds.filter{source in (group.map{source.groups.contains($0)} ?? true) && (sourceID==nil || source.id==sourceID)}.map(\.id))
        return articles.filter{a in
            ids.contains(a.sourceID) && (filter != "favorite" || a.favorite) && (filter != "unread" || !a.isRead) &&
            (keyword.isEmpty || a.title.localizedCaseInsensitiveContains(keyword) || a.body.localizedCaseInsensitiveContains(keyword))
        }
    }
    var body:some View{
        List{
            filters
            if !message.isEmpty{Text(message).font(.caption)}
            if visible.isEmpty{ContentUnavailableView("暂无文章",systemImage:"newspaper",description:Text("选择订阅源并确认刷新，或添加 RSS/Atom 地址。"))}
            ForEach(visible){article in
                NavigationLink{FeedArticleView(article:article,repository:repository)}label:{articleRow(article)}
                    .swipeActions{
                        Button(article.favorite ? "取消收藏":"收藏"){change(article,favorite:!article.favorite)}.tint(.orange)
                        Button(article.isRead ? "未读":"已读"){change(article,read:!article.isRead)}.tint(.blue)
                    }
            }
        }.navigationTitle(selected?.name ?? (filter=="favorite" ? "收藏":"订阅")).navigationBarTitleDisplayMode(.inline).listStyle(.plain)
        .searchable(text:$keyword,prompt:"搜索已保存文章")
        .toolbar{ToolbarItem(placement:.topBarTrailing){Menu{
            Button("添加 RSS / Atom"){address="";name="";adding=true}
            NavigationLink("订阅源管理"){SourceManagerView(kind:.rss,records:$sources,repository:repository,loginRegistry:loginRegistry)}
        }label:{Image(systemName:"plus")}}}
        .sheet(isPresented:$adding){addView}
        .confirmationDialog("刷新所选可信订阅源？",isPresented:$confirmation,titleVisibility:.visible){Button("静态规则刷新"){refresh()};Button("允许离线 JS 解析"){refresh(allowScript:true)}}message:{Text("匿名同源 HTTPS 请求，最多4页、200篇；JS 仅解析响应，不授权脚本网络、登录或持久状态。任一页失败保留旧数据。")}
        .confirmationDialog("刷新当前分类前5个已启用订阅源？",isPresented:$batchConfirmation,titleVisibility:.visible){Button("刷新"){refreshBatch()}}message:{Text("依次刷新，每源独立提交；失败保留该源旧数据，可取消剩余请求。")}
        .confirmationDialog("清除该源未收藏文章？",isPresented:$clearing,titleVisibility:.visible){Button("清除",role:.destructive){clear()}}
        .onAppear{if !initialized{initialized=true;sourceID=initialSourceID;filter=initialFilter};Task{await reload()}}
        .onChange(of:sources){_,_ in
            if let sourceID,!feeds.contains(where:{$0.id==sourceID}){self.sourceID=nil}
            if let group,!groups.contains(group){self.group=nil}
            Task{await reload()}
        }
        .onDisappear{work?.cancel()}
    }
    private var filters:some View{
        Section{
            Picker("分类",selection:$group){
                Text("全部").tag(Optional<String>.none)
                ForEach(groups,id:\.self){Text($0).tag(Optional($0))}
            }
            Picker("订阅源",selection:$sourceID){
                Text("全部（浏览缓存）").tag(Optional<String>.none)
                ForEach(feeds.filter{source in group.map{source.groups.contains($0)} ?? true}){source in Text(source.name).tag(Optional(source.id))}
            }
            .onChange(of:group){_,_ in sourceID=nil}
            Picker("文章",selection:$filter){
                Text("全部").tag("all");Text("未读").tag("unread");Text("收藏").tag("favorite")
            }.pickerStyle(.segmented)
            if work != nil{Button("取消刷新",role:.cancel){work?.cancel()}}
            else{
                Button("刷新所选订阅源"){confirmation=true}.disabled(selected?.enabled != true)
                Button("批量刷新当前分类（最多5源）"){batchConfirmation=true}.disabled(!feeds.contains{source in source.enabled && (group.map{source.groups.contains($0)} ?? true)})
                Button("清理未收藏文章",role:.destructive){clearing=true}.disabled(selected==nil)
            }
        }
    }
    private func articleRow(_ article:FeedArticle)->some View{
        VStack(alignment:.leading,spacing:4){
            HStack{
                if !article.isRead{Circle().fill(.blue).frame(width:7,height:7)}
                Text(article.title).font(.headline)
                if article.favorite{Image(systemName:"star.fill").foregroundStyle(.orange)}
            }
            Text((feeds.first{$0.id==article.sourceID}?.name ?? "")+" · "+article.dateLabel).font(.caption).foregroundStyle(.secondary)
            Text(article.body).font(.subheadline).lineLimit(2).foregroundStyle(.secondary)
        }
    }
    private var addView:some View{
        NavigationStack{Form{
            TextField("订阅名称",text:$name)
            TextField("https://example.com/feed.xml",text:$address).textInputAutocapitalization(.never).autocorrectionDisabled()
            Text("仅保存地址，确认刷新后才联网。删除订阅源会同时删除该源收藏与文章。").font(.caption)
            Button("添加"){add()}.disabled(address.isEmpty)
        }.navigationTitle("添加订阅").toolbar{ToolbarItem(placement:.cancellationAction){Button("关闭"){adding=false}}}}
    }
    private func add(){
        let url=address.trimmingCharacters(in:.whitespacesAndNewlines)
        let title=name.trimmingCharacters(in:.whitespacesAndNewlines)
        Task{@MainActor in
            do{
                let data=try JSONSerialization.data(withJSONObject:["sourceUrl":url,"sourceName":title.isEmpty ? url:title,"enabled":true])
                let source=try SourceDocument.parseSingle(String(decoding:data,as:UTF8.self),kind:.rss)
                _=try FeedPlan(source:source)
                sources=try await repository.save(source,expected:nil);sourceID=source.id;group=nil;adding=false;message="已添加，请确认刷新"
            }catch{message="添加失败：需要有效 HTTPS 地址，且不可重复";adding=false}
        }
    }
    private func reload()async{
        do{articles=try await repository.feedArticles()}catch{message="读取订阅失败"}
    }
    private func refresh(allowScript:Bool=false){
        guard work==nil,let source=selected else{return}
        work=Task{@MainActor in
            defer{work=nil}
            do{
                let values=try await FeedPlan(source:source,allowScript:allowScript).load(using:transport)
                try Task.checkCancellation()
                try await repository.mergeFeed(expected:source,incoming:values)
                await reload();message="已刷新 \(values.count) 篇"
            }catch is CancellationError{message="已取消"}catch{message="刷新失败：订阅格式、静态规则或网络不支持"}
        }
    }
    private func refreshBatch(){
        guard work==nil else{return}
        let selected=Array(feeds.filter{source in source.enabled && (group.map{source.groups.contains($0)} ?? true)}.prefix(5))
        work=Task{@MainActor in
            defer{work=nil}
            var success=0,failed=0
            for source in selected{
                do{
                    try Task.checkCancellation()
                    let values=try await FeedPlan(source:source).load(using:transport)
                    try Task.checkCancellation()
                    try await repository.mergeFeed(expected:source,incoming:values)
                    success+=1
                }catch is CancellationError{break}catch{failed+=1}
            }
            await reload();message="批量刷新：成功 \(success)，失败 \(failed)，未处理 \(selected.count-success-failed)"
        }
    }
    private func change(_ article:FeedArticle,read:Bool?=nil,favorite:Bool?=nil){
        Task{@MainActor in
            do{try await repository.setFeedState(sourceID:article.sourceID,id:article.id,read:read,favorite:favorite);await reload()}
            catch{message="保存失败或超出收藏限制"}
        }
    }
    private func clear(){
        guard let source=selected else{return}
        Task{@MainActor in
            do{try await repository.clearFeed(sourceID:source.id);await reload()}catch{message="清理失败"}
        }
    }
}
@MainActor private struct FeedArticleView:View{
    @State var article:FeedArticle
    let repository:SourceRepository
    @State private var message=""
    var body:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:16){
                Text(article.title).font(.title2.bold())
                Text(article.dateLabel).font(.caption).foregroundStyle(.secondary)
                Text(article.body.isEmpty ? "订阅未提供正文，可打开原文。":article.body).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                if let link=article.link,let url=FeedArticle.externalURL(link){Link("打开原文（外部浏览器）",destination:url)}
                Text(message).font(.caption)
            }.padding()
        }.navigationTitle("文章")
        .toolbar{ToolbarItem(placement:.topBarTrailing){Button{favorite()}label:{Image(systemName:article.favorite ? "star.fill":"star")}}}
        .task{do{try await repository.setFeedState(sourceID:article.sourceID,id:article.id,read:true,favorite:nil);article.isRead=true}catch{message="已读状态保存失败"}}
    }
    private func favorite(){
        let value = !article.favorite
        Task{@MainActor in
            do{try await repository.setFeedState(sourceID:article.sourceID,id:article.id,read:nil,favorite:value);article.favorite=value}
            catch{message="收藏保存失败"}
        }
    }
}
