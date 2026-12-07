import SwiftUI
import ContentCore
import SourceCore
import SigmaCore
import NetworkCore
import BookSearchCore

@MainActor struct ChapterReviewView:View {
    let source:SourceDocument
    let chapter:ChapterRecord
    let transport:AnonymousSearchTransport
    @State private var comments:[String]=[]
    @State private var summaries:[ReviewParagraphSummary]=[]
    @State private var summaryMode=false
    @State private var detailMode=false
    @State private var details:[ReviewDetail]=[]
    @State private var work:Task<Void,Never>?
    @State private var message=""
    @State private var confirm=false
    @State private var paragraph=false
    @State private var index=0
    var body:some View{
        NavigationStack{
            List{
                Section{
                    Toggle("按段落查询（来源需支持）",isOn:$paragraph).disabled(work != nil)
                    if paragraph{Stepper("段落索引（从 0 开始）：\(index)",value:$index,in:0...9999).disabled(work != nil)}
                    if work != nil{Button("取消",role:.cancel){work?.cancel()}}
                    else{Button("读取评论"){detailMode=false;summaryMode=false;confirm=true};Button("读取段落评论数量"){detailMode=false;summaryMode=true;confirm=true};if paragraph{Button("读取详情与回复"){detailMode=true;summaryMode=false;confirm=true}}}
                    Text(message).font(.caption)
                    Text("仅发送章节地址及可选的段落索引，读取同源静态评论。索引由来源定义，尚未与原版段落自动匹配。支持配置了静态详情规则的回复读取；不支持发送、点赞或删除。").font(.caption)
                }
                if !summaries.isEmpty{
                    Section("段落评论数量"){ForEach(summaries,id:\.index){item in
                        Button("段落 \(item.index) · \(item.count) 条"){paragraph=true;index=item.index;detailMode=false;summaryMode=false;confirm=true}.disabled(work != nil)
                    }}
                }
                if !details.isEmpty{Section("评论详情与回复"){ForEach(details){item in DisclosureGroup(item.name.isEmpty ? item.content:item.name){Text(item.content);if !item.badge.isEmpty{Text(item.badge).font(.caption)};ForEach(item.replies){reply in VStack(alignment:.leading){Text(reply.name).font(.caption);Text(reply.content);if !reply.badge.isEmpty{Text(reply.badge).font(.caption2)}}}}}}}
                Section("来源返回的评论（\(comments.count)）"){
                    ForEach(Array(comments.enumerated()),id:\.offset){_,text in Text(text)}
                }
            }.navigationTitle("章节与段落评论").readerThemedNavigation()
            .confirmationDialog("访问可信书源评论接口？",isPresented:$confirm,titleVisibility:.visible){Button("读取"){load()}}
        }.onDisappear{work?.cancel()}
    }
    private func load(){
        let paragraphIndex=paragraph ? index:nil
        comments=[];details=[];message="读取中"
        work=Task{@MainActor in
            defer{work=nil}
            do{
                guard let base=URL(string:source.url),let origin=HTTPSOrigin(base) else{throw SearchFailure.permission}
                let permission=SearchPermission(sourceID:source.id,origin:origin)
                if detailMode,let paragraphIndex{
                    let values=try await ReviewDetailPlan(source:source,chapter:chapter,permission:permission,paragraphIndex:paragraphIndex).load(using:transport)
                    try Task.checkCancellation();details=values;message="已读取 \(values.count) 条详情";return
                }
                if summaryMode{
                    let values=try await ChapterReviewSummaryPlan(source:source,chapter:chapter,permission:permission).load(using:transport)
                    try Task.checkCancellation();summaries=values;message="已读取 \(values.count) 个段落统计";return
                }
                let plan=try ChapterReviewPlan(source:source,chapter:chapter,permission:permission,paragraphIndex:paragraphIndex)
                let values=try await plan.load(using:transport)
                try Task.checkCancellation()
                comments=values;message=values.isEmpty ? "未返回评论":"已读取"
            }catch is CancellationError{message="已取消"}catch{message="此书源评论规则尚不支持或请求失败"}
        }
    }
}
