// SPDX-License-Identifier: GPL-3.0-only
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
    @State private var requestID=UUID()
    @State private var reloadID=UUID()
    @State private var pageActive=false
    @State private var refreshFailed=false
    @State private var lastRefreshAllowedScript=false
    @State private var operation:FeedLoadOperation?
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
    @State private var showHistory=false
    @State private var categories:[OriginalFeedCategory]=[]
    @State private var categorySource:SourceDocument?
    @State private var showingCategories=false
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
        if initialSourceID != nil,selected==nil{return []}
        let ids=Set(feeds.filter{source in (group.map{source.groups.contains($0)} ?? true) && (sourceID==nil || source.id==sourceID)}.map(\.id))
        return articles.filter{a in
            ids.contains(a.sourceID) && (sourceID==nil || (selectedCategory.map{a.belongs(to:$0.id)} ?? true)) && (filter != "favorite" || a.favorite) && (filter != "unread" || !a.isRead) && (!showHistory || a.isRead) &&
            (keyword.isEmpty || a.title.localizedCaseInsensitiveContains(keyword) || a.body.localizedCaseInsensitiveContains(keyword))
        }
    }
    var body:some View{lifecycleContent}
    private var lifecycleContent:some View{
        presentationContent
        .onAppear{
            pageActive=true
            if !initialized{initialized=true;sourceID=initialSourceID;filter=initialFilter}
            layoutMode=max(0,min(2,selected?.fields["articleStyle"]?.int ?? 0))
            loadCategories(prompt:false);Task{await reload()}
        }
        .onChange(of:sourceID){_,_ in
            stopLoading();message="";refreshFailed=false;resetPrompts()
            layoutMode=max(0,min(2,selected?.fields["articleStyle"]?.int ?? 0));loadCategories(prompt:false)
        }
        .onChange(of:sources){_,_ in
            if let sourceID,!feeds.contains(where:{$0.id==sourceID}){self.sourceID=nil}
            if let group,initialFilter != "favorite",!groups.contains(group){self.group=nil}
            if categorySource != selected{stopLoading();refreshFailed=false;resetPrompts();message=""}
            loadCategories(prompt:false);Task{await reload()}
        }
        .onDisappear{pageActive=false;reloadID=UUID();stopLoading()}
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
            .scrollContentBackground(.hidden).background{ReaderPageBackground()}
            .navigationTitle(showHistory ? "阅读记录":selected?.name ?? (filter=="favorite" ? "收藏":"订阅"))
            .readerThemedNavigation()
            .searchable(text:$keyword,prompt:"搜索已保存文章")
            .toolbar{feedToolbar}
    }
    @ViewBuilder private var feedRows:some View{
            if initialSourceID != nil,selected==nil{
                Text("订阅源已移除，请返回订阅列表重新选择。").foregroundStyle(.secondary)
            }else if selected?.enabled==false{
                Text("订阅源已停用，仍可阅读已保存的文章。").foregroundStyle(.secondary)
            }
            if sourceID != nil,categories.count>1{categoryTabs}
            if sourceID != nil,categories.isEmpty,let selected,OriginalFeedCategory.usesScript(selected){Button("加载分类",systemImage:"square.grid.2x2"){categoryConfirm=true}.disabled(work != nil)}
            if initialSourceID==nil && initialFilter != "favorite"{filters}
            if work != nil{
                HStack{ProgressView();Text("正在加载").font(.subheadline);Spacer();Button("取消",role:.cancel){cancelLoading()}}
                    .buttonStyle(.borderless).accessibilityIdentifier("feeds.loading")
            }
            if !message.isEmpty{
                Section{
                    Text(message).font(.subheadline).foregroundStyle(.secondary)
                    if refreshFailed,work==nil,selected?.enabled==true{Button("重试",systemImage:"arrow.clockwise"){refresh(allowScript:lastRefreshAllowedScript)}.accessibilityIdentifier("feeds.retry")}
                }
            }
            if visible.isEmpty,work==nil{
                ContentUnavailableView("暂无文章",systemImage:"newspaper",description:Text(initialFilter=="favorite" ? "收藏的文章会显示在这里。":"这个分类还没有文章，也可以调整筛选条件。"))
                if selected?.enabled==true,!refreshFailed{Button("刷新文章",systemImage:"arrow.clockwise"){requestRefresh()}.accessibilityIdentifier("feeds.refresh")}
            }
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
                ToolbarItem(placement:.topBarTrailing){
                    Button{if work != nil{cancelLoading()}else{requestRefresh()}}label:{ReaderHeaderIcon(name:work==nil ? "arrow.clockwise":"stop.circle")}
                        .disabled(!source.enabled).accessibilityLabel(work==nil ? "刷新文章":"取消加载")
                }
                ToolbarItem(placement:.topBarTrailing){Menu{
                    if let policy=try? LoginPolicy(source:source){NavigationLink("登录"){WebLoginView(policy:policy,registry:loginRegistry)}}
                    Button("刷新分类"){loadCategories(prompt:true)}.disabled(work != nil)
                    Button("刷新",systemImage:"arrow.clockwise"){requestRefresh()}.disabled(work != nil || !source.enabled)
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
    @ViewBuilder private var categoryTabs:some View{
        Button{showingCategories.toggle()}label:{
            HStack{
                Label(selectedCategory?.title.isEmpty == false ? (selectedCategory?.title ?? "全部"):"全部",systemImage:"folder")
                Spacer()
                Image(systemName:showingCategories ? "chevron.up":"chevron.down").foregroundStyle(.secondary)
            }.frame(maxWidth:.infinity,minHeight:44).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(work != nil).accessibilityIdentifier("feeds.categories")
        if showingCategories{
            ForEach(categories){category in
                Button{
                    guard work==nil,categories.contains(where:{$0.id==category.id}) else{return}
                    resetPrompts();categoryID=category.id;message="";refreshFailed=false
                }label:{
                    ReaderChoiceRow(title:category.title.isEmpty ? "全部":category.title,symbol:"folder",selected:selectedCategory?.id==category.id)
                }.buttonStyle(.plain).disabled(work != nil)
            }
        }
    }
    private func loadCategories(prompt:Bool){
        guard let selected else{categories=[];categoryID=nil;categorySource=nil;return}
        if categorySource != selected{categories=[];categoryID=nil;categorySource=selected}
        if OriginalFeedCategory.usesScript(selected){
            if prompt{categoryConfirm=true}
            return
        }
        do{categories=try OriginalFeedCategory.categories(selected);if !categories.contains(where:{$0.id==categoryID}){categoryID=categories.first?.id}}catch{categories=[];categoryID=nil;message=error.localizedDescription}
    }
    private func loadDynamicCategories(){
        guard pageActive,let selected,selected.enabled,work==nil else{return}
        let token=UUID();requestID=token;operation = .categories;message="";refreshFailed=false
        work=Task{@MainActor in
            defer{if requestID==token{work=nil;operation=nil}}
            do{
                guard try await repository.load().contains(selected) else{throw SearchFailure.permission}
                try Task.checkCancellation()
                guard pageActive,requestID==token,self.selected==selected else{return}
                let values=try await OriginalFeedCategory.prepare(selected)
                try Task.checkCancellation()
                guard pageActive,requestID==token,self.selected==selected else{return}
                categories=values
                if values.isEmpty{message="没有可用分类，请检查订阅规则后重新加载。"}
                if !values.contains(where:{$0.id==categoryID}){categoryID=values.first?.id}
            }catch is CancellationError{}catch{if pageActive,requestID==token{message="分类加载失败："+error.localizedDescription}}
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
            if work==nil{
                Button("刷新所选订阅源"){requestRefresh()}.disabled(selected?.enabled != true)
                Button("批量刷新当前分类（最多5源）"){batchConfirmation=true}.disabled(!feeds.contains{source in source.enabled && (group.map{source.groups.contains($0)} ?? true)})
                Button("清理未收藏文章",role:.destructive){clearing=true}.disabled(selected==nil)
            }
        }
    }
    private func articleLink(_ article:FeedArticle)->some View{
        NavigationLink{FeedArticleView(article:article,repository:repository,source:feeds.first{$0.id==article.sourceID},transport:transport,loginRegistry:loginRegistry)}label:{articleRow(article)}
            .accessibilityIdentifier("feeds.article."+article.id)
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
    @discardableResult private func reload()async -> Bool{
        let token=UUID();reloadID=token
        do{
            let saved=try await repository.feedArticles()
            guard pageActive,reloadID==token else{return false}
            articles=saved
            return true
        }catch{if pageActive,reloadID==token{message="读取订阅失败："+error.localizedDescription};return false}
    }
    private func resetPrompts(){
        showingCategories=false;confirmation=false;categoryConfirm=false;clearing=false;batchConfirmation=false
        lastRefreshAllowedScript=false
    }
    private func requestRefresh(){
        guard selected?.enabled==true,work==nil else{return}
        if let selected,OriginalFeedCategory.usesScript(selected),selectedCategory==nil{categoryConfirm=true}
        else{confirmation=true}
    }
    private func stopLoading(){
        requestID=UUID();work?.cancel();work=nil;operation=nil
    }
    private func cancelLoading(){
        let canRetry=operation == .refresh
        stopLoading();refreshFailed=canRetry;message="已取消，已保存的文章仍可阅读。"
    }
    private func refresh(allowScript:Bool=false){
        guard pageActive,work==nil,let source=selected,source.enabled else{return}
        let category=selectedCategory
        if OriginalFeedCategory.usesScript(source),category==nil{categoryConfirm=true;return}
        let token=UUID();requestID=token;operation = .refresh
        refreshFailed=false;lastRefreshAllowedScript=allowScript;message=""
        work=Task{@MainActor in
            defer{if requestID==token{work=nil;operation=nil}}
            do{
                guard try await repository.load().contains(source),let url=URL(string:source.url),let origin=HTTPSOrigin(url) else{throw SearchFailure.permission}
                try Task.checkCancellation()
                guard pageActive,requestID==token,self.selected==source else{return}
                let lease=try transport.authorize(sourceID:source.id,origin:origin,purpose:.detail)
                let plan=try FeedPlan(source:source,allowScript:allowScript,category:category,authorization:lease)
                let values=try await plan.load(using:transport)
                try Task.checkCancellation()
                guard pageActive,requestID==token,self.selected==source else{return}
                guard lease.isActive(capability:.page) else{throw SearchFailure.permission}
                try await repository.mergeAuthorizedFeed(expected:source,incoming:values,categoryID:plan.categoryID,lease:lease,issuer:transport.authorizationStore)
                try Task.checkCancellation()
                guard pageActive,requestID==token else{return}
                guard await reload() else{return}
                if pageActive,requestID==token{message=values.isEmpty ? "这个分类暂时没有文章。":"已更新 \(values.count) 篇文章"}
            }catch is CancellationError{}catch{
                if pageActive,requestID==token{refreshFailed=true;message="刷新失败："+error.localizedDescription+"。已保存的文章未被删除。"}
            }
        }
    }
    private func refreshBatch(){
        guard work==nil else{return}
        let selected=Array(feeds.filter{source in source.enabled && (group.map{source.groups.contains($0)} ?? true)}.prefix(5))
        let token=UUID();requestID=token;operation = .batch;message="";refreshFailed=false
        work=Task{@MainActor in
            defer{if requestID==token{work=nil;operation=nil}}
            var success=0,failed=0
            var firstFailure:String?
            do{
                let current=try await repository.load()
                try Task.checkCancellation()
                guard pageActive,requestID==token else{return}
                let leases=Dictionary(uniqueKeysWithValues:selected.compactMap{source -> (String,SourceAuthorizationLease)? in
                    guard current.contains(source),let url=URL(string:source.url),let origin=HTTPSOrigin(url),
                          let lease=try? transport.authorize(sourceID:source.id,origin:origin,purpose:.detail) else{return nil}
                    return (source.id,lease)
                })
                for source in selected{
                    try Task.checkCancellation()
                    guard pageActive,requestID==token else{return}
                    do{
                        guard let lease=leases[source.id],lease.isActive(capability:.page) else{throw SearchFailure.permission}
                        let plan=try FeedPlan(source:source,authorization:lease)
                        let values=try await plan.load(using:transport)
                        try Task.checkCancellation()
                        guard pageActive,requestID==token else{return}
                        guard lease.isActive(capability:.page) else{throw SearchFailure.permission}
                        try await repository.mergeAuthorizedFeed(expected:source,incoming:values,categoryID:plan.categoryID,lease:lease,issuer:transport.authorizationStore)
                        success+=1
                    }catch is CancellationError{throw CancellationError()}catch{
                        failed+=1
                        if firstFailure==nil{firstFailure=source.name+"："+error.localizedDescription}
                    }
                }
                await reload()
                guard pageActive,requestID==token else{return}
                message="已更新 \(success) 个订阅源，\(failed) 个失败"
                if let firstFailure{message+="。"+firstFailure}
            }catch is CancellationError{}catch{
                if pageActive,requestID==token{message="刷新失败："+error.localizedDescription}
            }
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
private enum FeedLoadOperation:Equatable{case categories,refresh,batch}

@MainActor private struct FeedArticleView:View{
    @State var article:FeedArticle
    let repository:SourceRepository
    let source:SourceDocument?
    let transport:AnonymousSearchTransport
    let loginRegistry:LoginRegistry
    @State private var message=""
    @State private var speech=false
    @State private var confirmRefresh=false
    @State private var work:Task<Void,Never>?
    @State private var requestID=UUID()
    @State private var pageActive=false
    @State private var loadFailed=false
    @State private var lastAllowedScript=false
    private var canLoadContent:Bool{
        guard let source,source.enabled,let base=URL(string:source.url),let origin=HTTPSOrigin(base),
              let link=article.link.flatMap(FeedArticle.externalURL),origin.allows(link) else{return false}
        return !(source.fields["ruleContent"]?.string ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
    }
    var body:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:16){
                Text(article.title).font(.title2.bold()).textSelection(.enabled)
                if !article.dateLabel.isEmpty{Text(article.dateLabel).font(.caption).foregroundStyle(.secondary)}
                Text(article.displayBody.isEmpty ? "订阅未提供正文。":article.displayBody)
                    .textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                    .accessibilityIdentifier("feeds.article.body")
                if work != nil{
                    HStack{ProgressView();Text("正在加载全文");Spacer();Button("取消",role:.cancel){cancelLoading()}}
                }else if canLoadContent,article.detailBody==nil,!loadFailed{
                    Button("阅读全文",systemImage:"doc.text"){confirmRefresh=true}
                        .buttonStyle(.bordered).accessibilityIdentifier("feeds.article.loadFull")
                }
                if !message.isEmpty{Text(message).font(.subheadline).foregroundStyle(.secondary)}
                if loadFailed,work==nil,canLoadContent{
                    Button("重新加载全文",systemImage:"arrow.clockwise"){refreshArticle(allowScript:lastAllowedScript)}
                }
                if let link=article.link,let url=FeedArticle.externalURL(link){Link("打开原文",destination:url)}
            }.padding()
        }
        .background{ReaderPageBackground()}.navigationTitle("文章").readerThemedNavigation()
        .toolbar{
            ToolbarItem(placement:.topBarTrailing){
                Button{if work != nil{cancelLoading()}else{confirmRefresh=true}}label:{ReaderHeaderIcon(name:work==nil ? "arrow.clockwise":"stop.circle")}
                    .disabled(!canLoadContent).accessibilityLabel(work==nil ? "刷新全文":"取消加载")
            }
            ToolbarItem(placement:.topBarTrailing){Button{favorite()}label:{ReaderHeaderIcon(name:article.favorite ? "star.fill":"star")}.accessibilityLabel(article.favorite ? "取消收藏":"收藏文章")}
            ToolbarItem(placement:.topBarTrailing){Menu{
                if let link=article.link,let url=FeedArticle.externalURL(link){ShareLink(item:url);Link("在浏览器中打开",destination:url)}
                else{ShareLink(item:article.title+"\n"+article.displayBody)}
                Button("朗读",systemImage:"speaker.wave.2"){speech=true}.disabled(article.displayBody.isEmpty)
                if let source,let policy=try? LoginPolicy(source:source){NavigationLink("登录"){WebLoginView(policy:policy,registry:loginRegistry)}}
            }label:{ReaderHeaderIcon(name:"ellipsis")}.accessibilityLabel("文章操作")}
        }
        .sheet(isPresented:$speech){SpeechReaderView(text:article.displayBody,start:0){_ in}}
        .confirmationDialog("加载文章全文？",isPresented:$confirmRefresh,titleVisibility:.visible){
            Button("静态规则"){refreshArticle()}
            Button("允许离线 JS 解析"){refreshArticle(allowScript:true)}
        }message:{Text("仅访问该来源的文章地址，全文单独保存。")}
        .onAppear{pageActive=true}
        .onDisappear{pageActive=false;stopLoading()}
        .task{
            do{
                try await repository.setFeedState(sourceID:article.sourceID,id:article.id,read:true,favorite:nil)
                try Task.checkCancellation()
                if pageActive{article.isRead=true}
            }catch is CancellationError{}catch{if pageActive{message="已读状态保存失败："+error.localizedDescription}}
        }
    }
    private func stopLoading(){requestID=UUID();work?.cancel();work=nil}
    private func cancelLoading(){stopLoading();loadFailed=true;message="已取消，原有内容已保留。"}
    private func refreshArticle(allowScript:Bool=false){
        guard let source,canLoadContent,work==nil else{return}
        let token=UUID();requestID=token;loadFailed=false;lastAllowedScript=allowScript;message=""
        let snapshot=article
        work=Task{@MainActor in
            defer{if requestID==token{work=nil}}
            do{
                guard try await repository.load().contains(source),let url=URL(string:source.url),let origin=HTTPSOrigin(url) else{throw SearchFailure.permission}
                try Task.checkCancellation()
                guard pageActive,requestID==token else{return}
                let lease=try transport.authorize(sourceID:source.id,origin:origin,purpose:.detail)
                let body=try await OriginalFeedContentPlan(source:source,article:snapshot,allowScript:allowScript,authorization:lease).load(using:transport)
                try Task.checkCancellation()
                guard pageActive,requestID==token else{return}
                guard lease.isActive(capability:.page) else{throw SearchFailure.permission}
                let saved=try await repository.saveAuthorizedFeedBody(expected:source,id:snapshot.id,link:snapshot.link,body:body,lease:lease,issuer:transport.authorizationStore)
                try Task.checkCancellation()
                guard pageActive,requestID==token else{return}
                article=saved
            }catch is CancellationError{}catch{
                if pageActive,requestID==token{loadFailed=true;message="全文加载失败："+error.localizedDescription}
            }
        }
    }
    private func favorite(){
        let value = !article.favorite
        Task{@MainActor in
            do{try await repository.setFeedState(sourceID:article.sourceID,id:article.id,read:nil,favorite:value);if pageActive{article.favorite=value}}
            catch{if pageActive{message="收藏保存失败："+error.localizedDescription}}
        }
    }
}
