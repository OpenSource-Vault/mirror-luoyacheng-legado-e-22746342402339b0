// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SourceCore
import SigmaCore
import NetworkCore
import RuleEngine

/// Static, non-executing preflight. This is not a source health probe.
public enum SourceCompatibilityAudit{
    public struct Report:Identifiable,Sendable,Equatable{
        public let id:String
        public let name:String
        public let enabled:Bool
        public let findings:[String]
        public let ruleCount:Int
        public let rejectedRules:[String]
        public var needsReview:Bool{!findings.isEmpty || !rejectedRules.isEmpty}
    }
    private struct ExportRow:Codable{
        let ordinal:Int
        let enabled:Bool
        let ruleCount:Int
        let findings:[String]
        let rejectedFields:[String]
    }
    private struct ExportReport:Codable{
        let schemaVersion:Int
        let scope:String
        let networkExecuted:Bool
        let corpusSHA256:String?
        let findingCounts:[String:Int]
        let rejectedFieldCounts:[String:Int]
        let total:Int
        let enabled:Int
        let needsReview:Int
        let rejected:Int
        let rows:[ExportRow]
    }
    /// Local, shareable diagnostic. No source names, IDs, URLs, script text,
    /// headers, credentials, or original definitions. Ordinals are scan order.
    public static func redactedReport(_ reports:[Report],corpusSHA256:String?=nil)throws->Data{
        guard reports.count<=10000,corpusSHA256.map({$0.utf8.count==64 && $0.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}}) ?? true else{throw SearchFailure.limit}
        let rows=reports.enumerated().map{index,report in
            ExportRow(ordinal:index+1,enabled:report.enabled,ruleCount:report.ruleCount,findings:report.findings,rejectedFields:report.rejectedRules)
        }
        var findingCounts:[String:Int]=[:],rejectedFieldCounts:[String:Int]=[:]
        for report in reports{
            for finding in Set(report.findings){findingCounts[finding,default:0]+=1}
            for field in Set(report.rejectedRules){rejectedFieldCounts[field,default:0]+=1}
        }
        let report=ExportReport(schemaVersion:2,scope:"offline-static-preflight-only",networkExecuted:false,corpusSHA256:corpusSHA256,findingCounts:findingCounts,rejectedFieldCounts:rejectedFieldCounts,total:reports.count,enabled:reports.filter(\.enabled).count,needsReview:reports.filter(\.needsReview).count,rejected:reports.filter{!$0.rejectedRules.isEmpty}.count,rows:rows)
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys,.prettyPrinted]
        let data=try encoder.encode(report)
        guard data.count<=8*1024*1024 else{throw SearchFailure.limit}
        return data
    }
    public static func scan(_ sources:[SourceDocument])throws->[Report]{
        guard sources.count<=10000 else{throw SearchFailure.limit}
        return try sources.filter{$0.kind == .book}.map{source in
            try Task.checkCancellation()
            var findings:[String]=[],rejected:[String]=[],count=0
            let origin=URL(string:source.url).flatMap{HTTPSOrigin($0)}
            if origin==nil{findings.append("非受支持 HTTPS 来源或非URL标识")}
            if source.bookType != .text{findings.append("非文本类型，另行功能验收")}
            if !(source.fields["loginCheckJs"]?.string ?? "").isEmpty{findings.append("含登录检查脚本，需独立授权与对照")}
            if let header=source.fields["header"]?.string,header.lowercased().contains("authorization"){findings.append("请求头可能含登录凭据，需独立授权")}
            if case .object(let rules)=source.fields["ruleToc"],let url=rules["chapterUrl"]?.string,url.contains("getLoginHeader"){findings.append("目录地址依赖登录状态，需独立验收")}
            if MainSourceEngine.isMain(source){
                findings.append("独立 mainJs，需要脚本授权与实测")
                if source.fields["maxBatchSize"] != nil || source.fields["ruleContent"] != nil{
                    findings.append("独立 JS 批量声明：需运行时核实函数与数量")
                }
            }
            if !(source.fields["loginUrl"]?.string ?? "").isEmpty || !(source.fields["loginUi"]?.string ?? "").isEmpty{findings.append("含登录配置")}
            if let header=source.fields["header"]?.string,OnlineRuleSession.isScript(header){findings.append("动态请求头")}
            if let lib=source.fields["jsLib"]?.string,!lib.isEmpty{
                if lib.utf8.count>256*1024{findings.append("内联库超过256 KiB")}
                if (URL(string:lib)?.host != nil && URL(string:lib)?.scheme != nil) || (lib.trimmingCharacters(in:.whitespacesAndNewlines).hasPrefix("{") && (try? JSONDecoder().decode([String:String].self,from:Data(lib.utf8))) != nil){findings.append("远程JS依赖，需要独立授权")}
            }
            let groups:[(String,Set<String>,Set<String>)]=[
                ("ruleSearch",["bookList","name","bookUrl","author","coverUrl","intro","kind","lastChapter","wordCount"],["bookList"]),
                ("ruleExplore",["bookList","name","bookUrl","author","coverUrl","intro","kind","lastChapter","wordCount"],["bookList"]),
                ("ruleBookInfo",["init","name","author","intro","kind","lastChapter","coverUrl","tocUrl","wordCount"],["init"]),
                ("ruleToc",["chapterList","chapterName","chapterUrl","nextTocUrl","isVolume","isVip","isPay","updateTime"],["chapterList"]),
                ("ruleContent",["content","title","subContent","nextContentUrl"],[])
            ]
            if let origin{
                let grant=SearchPermission(sourceID:source.id,origin:origin,allowPOST:true,allowScript:true)
                if !MainSourceEngine.isMain(source){
                    // Check the entire static entry, not just selector fields.
                    // Never evaluate JS or mint a lease during offline scanning.
                    if let raw=source.fields["searchUrl"]?.string,!raw.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{
                        if InlineRequestExpression.requiresScript(raw){findings.append("动态搜索请求：需要授权与运行差分")}
                        else{
                            do{
                                let request=try StaticRequestRule.compile(raw,key:"audit",page:1,baseURL:URL(string:source.url))
                                guard origin.allows(request.url) else{throw SearchFailure.permission}
                                if request.method == .post{findings.append("搜索POST：需要明确授权")}
                                // Disabled sources still need the same static diagnosis. No persisted edit or grant.
                                var fields=source.fields;fields["enabled"] = .bool(true)
                                _=try StaticPageRequest.validate(request,source:SourceDocument(kind:.book,fields:fields),permission:grant)
                            }catch{rejected.append("searchUrl")}
                        }
                    }else{findings.append("缺少搜索入口：需要按原版能力分类")}
                    for (group,required) in [("ruleSearch",["bookList","name","bookUrl"]),("ruleToc",["chapterList","chapterName","chapterUrl"])]{
                        if case .object(let values)=source.fields[group]{
                            if required.contains(where:{(values[$0]?.string ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}){findings.append(group+" 缺少完整链路字段")}
                        }else{findings.append(group+" 缺少完整链路字段")}
                    }
                    if source.bookType == .text{
                        if case .object(let values)=source.fields["ruleContent"],let rule=values["content"]?.string,!rule.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{}
                        else{findings.append("缺少文本正文规则")}
                    }
                }
                for (group,fields,lists) in groups{
                    guard case .object(let values)=source.fields[group] else{continue}
                    for key in fields.sorted(){
                        guard let rule=values[key]?.string,!rule.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{continue}
                        count+=1
                        if rule.lowercased().contains("@js:") || rule.lowercased().contains("<js>"){
                            if !findings.contains("包含JS规则（不执行）"){findings.append("包含JS规则（不执行）")}
                        }
                        do{try OnlineRuleSession.validate(rule,list:lists.contains(key),permission:grant)}
                        catch{rejected.append(group+"."+key)}
                    }
                }
            }
            for (group,keys) in [("ruleBookInfo",["downloadUrls"]),("ruleToc",["preUpdateJs"])]{
                if case .object(let fields)=source.fields[group]{
                    for key in keys where !(fields[key]?.string ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{
                        if key == "downloadUrls", source.bookType != .file { continue }
                        if key == "preUpdateJs", fields[key]?.string?.contains("book.tocUrl") == true {
                            findings.append("刷新前目录地址脚本需授权，仅支持隔离环境内更新 book.tocUrl")
                        } else { rejected.append(group+"."+key) }
                    }
                }
            }
            if case .object(let toc)=source.fields["ruleToc"],let format=toc["formatJs"]?.string,!format.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{
                findings.append("目录标题格式化：需脚本授权及原版对照")
            }
            if case .object(let content)=source.fields["ruleContent"]{
                if let rule=content["replaceRegex"]?.string,!rule.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{
                    count+=1
                    do{_=try BoundedRegex.wholeContentRule(rule)}
                    catch{rejected.append("ruleContent.replaceRegex")}
                }
                if let batch=content["contentBatch"]?.string,!batch.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{
                    if let size=content["maxBatchSize"]?.int,size>0,!MainSourceEngine.isMain(source){
                        findings.append("批量正文：需独立脚本授权及实测")
                    }else{rejected.append("ruleContent.contentBatch")}
                }
                if let script=content["webJs"]?.string,!script.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{
                    findings.append("WebView 正文：仅授权离线 DOM 执行，不支持远程资源")
                }
                for key in ["sourceRegex","imageDecode","payAction","callBackJs"]{
                    if let rule=content[key]?.string,!rule.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{
                        rejected.append("ruleContent."+key)
                    }
                }
            }
            return Report(id:source.id,name:source.name,enabled:source.enabled,findings:findings,ruleCount:count,rejectedRules:rejected)
        }
    }
}
