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
    @State private var tab=0
    @State private var paragraph=false
    @State private var index=0
    var body:some View{
        NavigationStack{
            List{
                Section{
                    Picker("评论",selection:$tab){Text("章评").tag(0);Text("段评").tag(1)}.pickerStyle(.segmented)
                    if work != nil{HStack{ProgressView();Text("正在加载评论");Spacer();Button("取消"){work?.cancel()}}}
                    else if !message.isEmpty{Text(message).font(.caption).foregroundStyle(.secondary);Button("刷新"){loadTab()}}
                }
                if !summaries.isEmpty{
                    Section("段落评论数量"){ForEach(summaries,id:\.index){item in
                        Button("段落 \(item.index) · \(item.count) 条"){paragraph=true;index=item.index;detailMode=true;summaryMode=false;load()}.disabled(work != nil)
                    }}
                }
                if !details.isEmpty{Section("评论详情与回复"){ForEach(details){item in DisclosureGroup(item.name.isEmpty ? item.content:item.name){Text(item.content);if !item.badge.isEmpty{Text(item.badge).font(.caption)};ForEach(item.replies){reply in VStack(alignment:.leading){Text(reply.name).font(.caption);Text(reply.content);if !reply.badge.isEmpty{Text(reply.badge).font(.caption2)}}}}}}}
                Section("来源返回的评论（\(comments.count)）"){
                    ForEach(Array(comments.enumerated()),id:\.offset){_,text in Text(text)}
                }
            }.navigationTitle("章节与段落评论").readerThemedNavigation()
            .task{loadTab()}
            .onChange(of:tab){_,_ in work?.cancel();work=nil;loadTab()}
        }.onDisappear{work?.cancel()}
    }
    private func loadTab(){paragraph=false;detailMode=false;summaryMode=tab==1;comments=[];details=[];summaries=[];load()}
    private func load(){
        let paragraphIndex=paragraph ? index:nil
        comments=[];details=[];message="读取中"
        work=Task{@MainActor in
            defer{work=nil}
            do{
                guard let base=URL(string:source.url),let origin=HTTPSOrigin(base) else{throw SearchFailure.permission}
                let lease=try transport.authorize(sourceID:source.id,origin:origin,purpose:.detail)
                let permission=SearchPermission(sourceID:source.id,origin:origin,authorization:lease)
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
