// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers
import SourceCore
import BookSearchCore

@MainActor struct SourceCompatibilityView:View{
    let sources:[SourceDocument]
    @State private var reports:[SourceCompatibilityAudit.Report]=[]
    @State private var work:Task<Void,Never>?
    @State private var message=""
    @State private var onlyReview=true
    @State private var keyword=""
    @State private var exporting=false
    @State private var exportFile=SourceJSONFile()
    var body:some View{
        List{
            Section("离线静态检查"){
                Text("仅检查字段、语法与权限边界。不会运行脚本、访问网站、读取登录凭证或修改书源。预检通过不等于可用。").font(.caption)
                if work != nil{ProgressView();Button("取消",role:.cancel){work?.cancel()}}
                else{Button("检查全部书源"){scan()}}
                Text(message).font(.caption)
                if !reports.isEmpty{
                    LabeledContent("已检查",value:"\(reports.count)")
                    LabeledContent("需进一步核验",value:"\(reports.filter(\.needsReview).count)")
                    LabeledContent("存在未支持规则",value:"\(reports.filter{!$0.rejectedRules.isEmpty}.count)")
                    LabeledContent("未发现已知静态差异",value:"\(reports.filter{!$0.needsReview}.count)")
                    LabeledContent("实际联网验证",value:"未执行")
                    Toggle("仅显示需核验",isOn:$onlyReview)
                    Button("导出脱敏检查报告"){do{exportFile=SourceJSONFile(data:try SourceCompatibilityAudit.redactedReport(reports));exporting=true}catch{message=error.localizedDescription}}.disabled(work != nil)
                }
            }
            ForEach(reports.filter{(!onlyReview || $0.needsReview) && (keyword.isEmpty || $0.name.localizedCaseInsensitiveContains(keyword))}){report in
                DisclosureGroup(report.name){
                    Text(report.enabled ? "已启用":"已停用").font(.caption)
                    Text("检查规则字段：\(report.ruleCount)").font(.caption)
                    ForEach(report.findings,id:\.self){Text($0).font(.caption)}
                    ForEach(report.rejectedRules,id:\.self){Text("未通过静态预检："+$0).font(.caption).foregroundStyle(.orange)}
                    if !report.needsReview{Text("所检查字段未发现已知差异；仍需实际验证").font(.caption)}
                }
            }
        }.navigationTitle("书源兼容性检查").readerThemedNavigation().searchable(text:$keyword)
            .fileExporter(isPresented:$exporting,document:exportFile,contentType:.json,defaultFilename:"source-compatibility-redacted"){result in if case .failure(let error)=result{message=error.localizedDescription}}
            .onDisappear{work?.cancel()}
    }
    private func scan(){
        guard work==nil else{return}
        let snapshot=sources
        work=Task{@MainActor in
            defer{work=nil}
            let job=Task.detached(priority:.userInitiated){try SourceCompatibilityAudit.scan(snapshot)}
            do{
                let result=try await withTaskCancellationHandler(operation:{try await job.value},onCancel:{job.cancel()})
                try Task.checkCancellation()
                reports=result;message="静态检查完成（未联网）"
            }catch{message=Task.isCancelled ? "已取消":"检查失败或超过容量限制"}
        }
    }
}
