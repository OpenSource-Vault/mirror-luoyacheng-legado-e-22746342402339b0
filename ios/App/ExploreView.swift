import SwiftUI
import SourceCore
import NetworkCore
import StorageCore
import BookSearchCore

@MainActor struct ExploreView:View {
    let records:[SourceDocument]
    let transport:AnonymousSearchTransport
    let repository:SourceRepository
    var body:some View{
        List{
            ForEach(records.filter{$0.kind == .book && $0.enabled && $0.discoveryEnabled}){source in
                if let categories=try? ExploreCategory.categories(source),!categories.isEmpty{
                    Section(source.name){
                        ForEach(categories){category in
                            NavigationLink(category.title){CategoryBooksView(source:source,category:category,transport:transport,repository:repository)}
                        }
                    }
                }
            }
            Text("仅显示支持的静态同源发现分类。动态分类暂不执行。").font(.caption)
        }.navigationTitle("发现分类")
    }
}
@MainActor private struct CategoryBooksView:View{
    let source:SourceDocument
    let category:ExploreCategory
    let transport:AnonymousSearchTransport
    let repository:SourceRepository
    @State private var hits:[SearchHit]=[]
    @State private var page=1
    @State private var work:Task<Void,Never>?
    @State private var confirm=false
    @State private var allowPOST=false
    @State private var message=""
    var body:some View {
        List{
            Section{
                Toggle("允许 POST 请求",isOn:$allowPOST).disabled(work != nil)
                Stepper("页码 \(page)",value:$page,in:1...100).disabled(work != nil)
                if work != nil{Button("取消",role:.cancel){work?.cancel()}}
                else{Button("加载该页"){confirm=true}}
                Text(message).font(.caption)
            }
            ForEach(hits){hit in
                NavigationLink{BookDetailView(hit:hit,source:source,transport:transport,repository:repository)}label:{
                    VStack(alignment:.leading){Text(hit.name);Text(hit.author).font(.caption)}
                }
            }
        }.navigationTitle(category.title)
        .confirmationDialog("访问此可信书源分类？",isPresented:$confirm,titleVisibility:.visible){Button("加载"){load()}}
        .onDisappear{work?.cancel()}
    }
    private func load(){
        let current=page,post=allowPOST
        work=Task{@MainActor in
            defer{work=nil}
            do{
                guard let base=URL(string:source.url),let origin=HTTPSOrigin(base) else{throw SearchFailure.permission}
                let permission=SearchPermission(sourceID:source.id,origin:origin,allowPOST:post)
                let plan=try SearchPlan(source:source,keyword:"",page:current,permission:permission,category:category)
                let response=try await transport.fetch(plan)
                hits=try plan.parse(response);message="第 \(current) 页 · \(hits.count) 条结果"
            }catch is CancellationError{message="已取消"}catch{message="分类加载失败或规则暂不支持"}
        }
    }
}
