import SwiftUI
import SigmaCore
import SourceCore
import StorageCore
import BookSearchCore
import WebLoginCore
import RSSCore
import NetworkCore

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
    @State private var editing:SourceDocument?
    @State private var layoutMode=0
    @State private var favoriteClear=false
    @State private var favoriteClearAll=false
    @State private var movingFavorite:FeedArticle?
    @State private var favoriteMoveOpen=false
    @State private var favoriteGroupName=""
    private var favoriteGroups:[String]{Array(Set(articles.filter(\.favorite).map(\.resolvedFavoriteGroup))).sorted()}
    @State private var initialPrompt=false
    @State private var showHistory=false
    @State private var categories:[OriginalFeedCategory]=[]
    @State private var categoryID:String?
    @State private var categoryConfirm=false
    private var selectedCategory:OriginalFeedCategory?{categories.first{$0.id==categoryID} ?? categories.first}
    @State private var address=""
    @State private var name=""
    private var feeds:[SourceDocument]{sources.filter{$0.kind == .rss}}
    private var selected:SourceDocument?{feeds.first{$0.id==sourceID}}
    private var groups:[String]{SourceQuery.groups(in:sources,kind:.rss)}
    private var visible:[FeedArticle]{
        if initialFilter=="favorite"{return articles.filter{a in a.favorite && (group.map{a.resolvedFavoriteGroup==$0} ?? true) && (keyword.isEmpty || a.title.localizedCaseInsensitiveContains(keyword) || a.displayBody.localizedCaseInsensitiveContains(keyword))}}
        let ids=Set(feeds.filter{source in (group.map{source.groups.contains($0)} ?? true) && (sourceID==nil || source.id==sourceID)}.map(\.id))
        return articles.filter{a in
            ids.contains(a.sourceID) && (initialSourceID==nil || a.belongs(to:selectedCategory?.id)) && (filter != "favorite" || a.favorite) && (filter != "unread" || !a.isRead) && (!showHistory || a.isRead) &&
            (keyword.isEmpty || a.title.localizedCaseInsensitiveContains(keyword) || a.body.localizedCaseInsensitiveContains(keyword))
        }
    }
    var body:some View{lifecycleContent}
    private var lifecycleContent:some View{
        presentationContent
        .onAppear{if !initialized{initialized=true;sourceID=initialSourceID;filter=initialFilter;layoutMode=max(0,min(2,selected?.fields["articleStyle"]?.int ?? 0));loadCategories(prompt:false)};Task{await reload();if !initialPrompt,selected?.enabled==true,selectedCategory != nil,visible.isEmpty{initialPrompt=true;confirmation=true}}}
        .onChange(of:sources){_,_ in
            if let sourceID,!feeds.contains(where:{$0.id==sourceID}){self.sourceID=nil}
            if let group,initialFilter != "favorite",!groups.contains(group){self.group=nil}
            loadCategories(prompt:false);Task{await reload()}
        }
        .onDisappear{work?.cancel()}
    }
    private var presentationContent:some View{
        navigationContent
        .sheet(item:$editing){source in SourceFieldEditor(kind:.rss,original:source,repository:repository){sources=$0}}
        .alert("移动收藏分组",isPresented:$favoriteMoveOpen){TextField("分组名称",text:$favoriteGroupName);Button("保存"){if let item=movingFavorite{moveFavorite(item)}};Button("取消",role:.cancel){movingFavorite=nil}}
        .confirmationDialog("取消指定范围的收藏？",isPresented:$favoriteClear,titleVisibility:.visible){Button("取消收藏",role:.destructive){clearFavorites()}}
        .sheet(isPresented:$adding){addView}
        .confirmationDialog("允许离线 JS 计算订阅分类？",isPresented:$categoryConfirm,titleVisibility:.visible){Button("加载分类"){loadDynamicCategories()}}message:{Text("只执行分类脚本，不允许脚本联网。")}
        .confirmationDialog("刷新所选可信订阅源？",isPresented:$confirmation,titleVisibility:.visible){Button("静态规则刷新"){refresh()};Button("允许离线 JS 解析"){refresh(allowScript:true)}}message:{Text("匿名同源 HTTPS 请求，最多4页、200篇；JS 仅解析响应，不授权脚本网络、登录或持久状态。任一页失败保留旧数据。")}
        .confirmationDialog("刷新当前分类前5个已启用订阅源？",isPresented:$batchConfirmation,titleVisibility:.visible){Button("刷新"){refreshBatch()}}message:{Text("依次刷新，每源独立提交；失败保留该源旧数据，可取消剩余请求。")}
        .confirmationDialog("清除该源未收藏文章？",isPresented:$clearing,titleVisibility:.visible){Button("清除",role:.destructive){clear()}}
    }
    private var navigationContent:some View{
        List{feedRows}
            .listStyle(.insetGrouped)
            .navigationTitle(showHistory ? "阅读记录":selected?.name ?? (filter=="favorite" ? "收藏":"订阅"))
            .readerThemedNavigation()
            .searchable(text:$keyword,prompt:"搜索已保存文章")
            .toolbar{feedToolbar}
    }
    @ViewBuilder private var feedRows:some View{
            if initialSourceID != nil,!categories.isEmpty,categories.count>1{categoryTabs}
            if initialSourceID != nil,categories.isEmpty,let selected,OriginalFeedCategory.usesScript(selected){Button("加载动态分类"){categoryConfirm=true}.disabled(work != nil)}
            if initialSourceID==nil && initialFilter != "favorite"{filters}
            if !message.isEmpty{Text(message).font(.caption)}
            if visible.isEmpty{ContentUnavailableView("暂无文章",systemImage:"newspaper",description:Text("选择订阅源并确认刷新，或添加 RSS/Atom 地址。"))}
            if layoutMode==2 && initialFilter != "favorite"{
                LazyVGrid(columns:[GridItem(.flexible(),spacing:8),GridItem(.flexible(),spacing:8)],spacing:10){
                    ForEach(visible){article in articleLink(article)}
                }
            }else{ForEach(visible){article in articleLink(article)}}
    }
    @ToolbarContentBuilder private var feedToolbar:some ToolbarContent{
            if initialFilter=="favorite"{
                ToolbarItem(placement:.topBarTrailing){Menu{
                    Button("全部"){group=nil}
                    ForEach(favoriteGroups,id:\.self){name in Button(name){group=name}}
                }label:{Image(systemName:"folder")}}
                ToolbarItem(placement:.topBarTrailing){Menu{
                    Button("删除选中分组",role:.destructive){favoriteClearAll=false;favoriteClear=true}.disabled(group==nil)
                    Button("删除全部",role:.destructive){favoriteClearAll=true;favoriteClear=true}
                }label:{Image(systemName:"ellipsis")}}
            }else if let source=selected{
                ToolbarItem(placement:.topBarTrailing){Button{if let work{work.cancel()}else{confirmation=true}}label:{Image(systemName:work==nil ? "arrow.clockwise":"stop.circle")}}
                ToolbarItem(placement:.topBarTrailing){Menu{
                    if let policy=try? LoginPolicy(source:source){NavigationLink("登录"){WebLoginView(policy:policy,registry:loginRegistry)}}
                    Button("刷新分类"){loadCategories(prompt:true)}.disabled(work != nil)
                    Button("刷新"){confirmation=true}.disabled(work != nil || (OriginalFeedCategory.usesScript(source) && selectedCategory==nil))
                    Button("编辑源"){editing=source}
                    Button("切换布局"){switchLayout(source)}
                    Button(showHistory ? "全部文章":"阅读记录"){showHistory.toggle()}
                    Button("清除",role:.destructive){clearing=true}
                }label:{Image(systemName:"ellipsis")}}
            }else{
                ToolbarItem(placement:.topBarTrailing){Menu{
                    Button("添加 RSS / Atom"){address="";name="";adding=true}
                    NavigationLink("订阅源管理"){SourceManagerView(kind:.rss,records:$sources,repository:repository,loginRegistry:loginRegistry)}
                }label:{Image(systemName:"plus")}}
            }
        }
    private var categoryTabs:some View{
        Menu{
            ForEach(categories){category in
                Button{
                    guard work==nil else{return}
                    categoryID=category.id
                    if visible.isEmpty{confirmation=true}
                }label:{
                    if selectedCategory?.id==category.id{Label(category.title.isEmpty ? "全部":category.title,systemImage:"checkmark")}
                    else{Text(category.title.isEmpty ? "全部":category.title)}
                }
            }
        }label:{LabeledContent("文章分类",value:selectedCategory?.title.isEmpty == false ? (selectedCategory?.title ?? "全部"):"全部")}
        .disabled(work != nil)
    }
    private func loadCategories(prompt:Bool){
        guard let selected else{categories=[];categoryID=nil;return}
        if OriginalFeedCategory.usesScript(selected){
            if prompt{categoryConfirm=true}
            return
        }
        do{categories=try OriginalFeedCategory.categories(selected);if !categories.contains(where:{$0.id==categoryID}){categoryID=categories.first?.id}}catch{categories=[];categoryID=nil;message=error.localizedDescription}
    }
    private func loadDynamicCategories(){
        guard let selected,work==nil else{return}
        work=Task{@MainActor in
            defer{work=nil}
            do{let values=try await OriginalFeedCategory.prepare(selected);try Task.checkCancellation();guard self.selected==selected else{return};categories=values;categoryID=values.first?.id;if visible.isEmpty{confirmation=true}}
            catch{message=error.localizedDescription}
        }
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
    private func articleLink(_ article:FeedArticle)->some View{
        NavigationLink{FeedArticleView(article:article,repository:repository,source:feeds.first{$0.id==article.sourceID},transport:transport,loginRegistry:loginRegistry)}label:{articleRow(article)}
            .contextMenu{if article.favorite{Button("移动分组"){favoriteGroupName=article.resolvedFavoriteGroup;movingFavorite=article;favoriteMoveOpen=true}}}
            .swipeActions{
                Button(article.favorite ? "取消收藏":"收藏"){change(article,favorite:!article.favorite)}.tint(.orange)
                Button(article.isRead ? "未读":"已读"){change(article,read:!article.isRead)}.tint(.blue)
            }
    }
    private func switchLayout(_ source:SourceDocument){
        let value=(layoutMode+1)%3
        var fields=source.fields;fields["articleStyle"] = .integer(Int64(value))
        Task{@MainActor in do{sources=try await repository.save(SourceDocument(kind:.rss,fields:fields),expected:source);layoutMode=value}catch{message=error.localizedDescription}}
    }
    private func clearFavorites(){
        let target=favoriteClearAll ? nil:group
        Task{@MainActor in do{try await repository.clearFeedFavoriteGroup(target);await reload();if let group,!favoriteGroups.contains(group){self.group=nil}}catch{message=error.localizedDescription}}
    }
    private func moveFavorite(_ article:FeedArticle){
        let name=favoriteGroupName;movingFavorite=nil
        Task{@MainActor in do{try await repository.moveFeedFavorite(sourceID:article.sourceID,id:article.id,group:name);await reload()}catch{message=error.localizedDescription}}
    }
    private func articleRow(_ article:FeedArticle)->some View{
        VStack(alignment:.leading,spacing:4){
            if layoutMode != 0 && initialFilter != "favorite"{Image("image_rss_article").resizable().scaledToFill().frame(height:layoutMode==1 ? 220:180).clipped()}
            HStack{
                if !article.isRead{Circle().fill(.blue).frame(width:7,height:7)}
                Text(article.title).font(.system(size:layoutMode==2 ? 13:15)).foregroundStyle(article.isRead ? Color.secondary:Color.primary)
                if article.favorite{Image(systemName:"star.fill").foregroundStyle(.orange)}
            }
            Text((feeds.first{$0.id==article.sourceID}?.name ?? "")+" · "+article.dateLabel).font(.caption).foregroundStyle(.secondary)
            if initialSourceID==nil && initialFilter != "favorite"{Text(article.body).font(.subheadline).lineLimit(2).foregroundStyle(.secondary)}
        }
    }
    private var addView:some View{
        NavigationStack{Form{
            TextField("订阅名称",text:$name)
            TextField("https://example.com/feed.xml",text:$address).textInputAutocapitalization(.never).autocorrectionDisabled()
            Text("仅保存地址，确认刷新后才联网。删除订阅源会同时删除该源收藏与文章。").font(.caption)
            Button("添加"){add()}.disabled(address.isEmpty)
        }.navigationTitle("添加订阅").readerThemedNavigation().toolbar{ToolbarItem(placement:.cancellationAction){Button("关闭"){adding=false}}}}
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
                guard let url=URL(string:source.url),let origin=HTTPSOrigin(url) else{throw SearchFailure.permission}
                let lease=try transport.authorize(sourceID:source.id,origin:origin,purpose:.detail)
                let plan=try FeedPlan(source:source,allowScript:allowScript,category:selectedCategory,authorization:lease)
                let values=try await plan.load(using:transport)
                try Task.checkCancellation()
                guard lease.isActive(capability:.page) else{throw SearchFailure.permission}
                try await repository.mergeAuthorizedFeed(expected:source,incoming:values,categoryID:plan.categoryID,lease:lease,issuer:transport.authorizationStore)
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
            let leases=Dictionary(uniqueKeysWithValues:selected.compactMap{source -> (String,SourceAuthorizationLease)? in
                guard let url=URL(string:source.url),let origin=HTTPSOrigin(url),
                      let lease=try? transport.authorize(sourceID:source.id,origin:origin,purpose:.detail) else{return nil}
                return (source.id,lease)
            })
            for source in selected{
                do{
                    try Task.checkCancellation()
                    guard let lease=leases[source.id],lease.isActive(capability:.page) else{throw SearchFailure.permission}
                    let plan=try FeedPlan(source:source,authorization:lease)
                    let values=try await plan.load(using:transport)
                    try Task.checkCancellation()
                    guard lease.isActive(capability:.page) else{throw SearchFailure.permission}
                    try await repository.mergeAuthorizedFeed(expected:source,incoming:values,categoryID:plan.categoryID,lease:lease,issuer:transport.authorizationStore)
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
    let source:SourceDocument?
    let transport:AnonymousSearchTransport
    let loginRegistry:LoginRegistry
    @State private var message=""
    @State private var speech=false
    @State private var confirmRefresh=false
    private var canLoadContent:Bool{source?.enabled==true && article.link != nil && !(source?.fields["ruleContent"]?.string ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}
    @State private var work:Task<Void,Never>?
    var body:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:16){
                Text(article.title).font(.title2.bold())
                Text(article.dateLabel).font(.caption).foregroundStyle(.secondary)
                Text(article.displayBody.isEmpty ? "订阅未提供正文，可加载正文或打开原文。":article.displayBody).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                if canLoadContent,article.displayBody.isEmpty{Button("加载正文"){confirmRefresh=true}.disabled(work != nil)}
                if let link=article.link,let url=FeedArticle.externalURL(link){Link("打开原文（外部浏览器）",destination:url)}
                Text(message).font(.caption)
            }.padding()
        }.navigationTitle("文章").readerThemedNavigation()
        .toolbar{
            ToolbarItem(placement:.topBarTrailing){Button{confirmRefresh=true}label:{Image(systemName:"arrow.clockwise")}.disabled(!canLoadContent || work != nil)}
            ToolbarItem(placement:.topBarTrailing){Button{favorite()}label:{Image(systemName:article.favorite ? "star.fill":"star")}}
            ToolbarItem(placement:.topBarTrailing){Menu{
                if let link=article.link,let url=FeedArticle.externalURL(link){ShareLink(item:url);Link("在浏览器中打开",destination:url)}
                else{ShareLink(item:article.title+"\n"+article.displayBody)}
                Button("朗读"){speech=true}.disabled(article.displayBody.isEmpty)
                if let source,let policy=try? LoginPolicy(source:source){NavigationLink("登录"){WebLoginView(policy:policy,registry:loginRegistry)}}
            }label:{Image(systemName:"ellipsis")}}
        }
        .sheet(isPresented:$speech){SpeechReaderView(text:article.displayBody,start:0){_ in}}
        .confirmationDialog("加载已授权同源文章正文？",isPresented:$confirmRefresh,titleVisibility:.visible){Button("静态规则"){refreshArticle()};Button("允许离线 JS 解析"){refreshArticle(allowScript:true)}}message:{Text("仅访问该文章地址，正文单独保存，不刷新或删除其他列表文章。")}
        .onDisappear{work?.cancel()}
        .task{do{try await repository.setFeedState(sourceID:article.sourceID,id:article.id,read:true,favorite:nil);article.isRead=true}catch{message="已读状态保存失败"}}
    }
    private func refreshArticle(allowScript:Bool=false){
        guard let source,work==nil else{return}
        work=Task{@MainActor in
            defer{work=nil}
            do{
                guard let url=URL(string:source.url),let origin=HTTPSOrigin(url) else{throw SearchFailure.permission}
                let lease=try transport.authorize(sourceID:source.id,origin:origin,purpose:.detail)
                let body=try await OriginalFeedContentPlan(source:source,article:article,allowScript:allowScript,authorization:lease).load(using:transport)
                try Task.checkCancellation()
                guard lease.isActive(capability:.page) else{throw SearchFailure.permission}
                article=try await repository.saveAuthorizedFeedBody(expected:source,id:article.id,link:article.link,body:body,lease:lease,issuer:transport.authorizationStore);message="正文已更新"
            }catch is CancellationError{}catch{message=error.localizedDescription}
        }
    }
    private func favorite(){
        let value = !article.favorite
        Task{@MainActor in
            do{try await repository.setFeedState(sourceID:article.sourceID,id:article.id,read:nil,favorite:value);article.favorite=value}
            catch{message="收藏保存失败"}
        }
    }
}
