// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SourceCore
import NetworkCore

public enum SourceCheckStage:String,Sendable {case searchFailed,empty,searchOnly,detailAndTOC,contentPassed,contentFailed,contentUnavailable}
public struct SourceCheckResult:Sendable {
    public let stage:SourceCheckStage
    public let count:Int
    public let chapters:Int
    public var failure:String?=nil
}
public struct SourceChecker:Sendable {
    let transport:any BookSearchTransport & BookPageTransport
    public init(transport:any BookSearchTransport & BookPageTransport){self.transport=transport}
    public func check(source:SourceDocument,keyword:String,permission:SearchPermission,includeDetail:Bool,allowScript:Bool=false,probe:(@Sendable (BookDetail,SearchPermission)async throws->Bool?)?=nil)async throws->SourceCheckResult {
        let hits:[SearchHit]
        do{if MainSourceEngine.isMain(source){hits=try await MainSourceEngine.search(source:source,keyword:keyword,permission:permission.grantingScript(allowScript),transport:transport)}else{let plan=try await SearchPlan.prepare(source:source,keyword:keyword,permission:permission,allowScript:allowScript,transport:transport);hits=try await plan.parseOnline(await transport.fetch(plan),transport:transport)}}
        catch is CancellationError{throw CancellationError()}
        catch{try Task.checkCancellation();return SourceCheckResult(stage:.searchFailed,count:0,chapters:0,failure:SearchDiagnostic.message(error))}
        try Task.checkCancellation()
        let exact=SearchGrouping.normalized(keyword)
        guard let hit=hits.first(where:{SearchGrouping.normalized($0.name)==exact}) ?? hits.first else{return SourceCheckResult(stage:.empty,count:0,chapters:0)}
        guard includeDetail else{return SourceCheckResult(stage:.searchOnly,count:hits.count,chapters:0)}
        do{
            let detail=try await BookDetailPlan(source:source,hit:hit,permission:permission.grantingScript(allowScript)).load(using:transport)
            if let probe{
                let stage:SourceCheckStage
                var failure:String?
                do{
                    let result=try await probe(detail,permission.grantingScript(allowScript))
                    try Task.checkCancellation()
                    stage=result.map{$0 ? .contentPassed:.contentFailed} ?? .contentUnavailable
                }catch is CancellationError{throw CancellationError()}
                catch{try Task.checkCancellation();stage = .contentFailed;failure=SearchDiagnostic.message(error)}
                return SourceCheckResult(stage:stage,count:hits.count,chapters:detail.chapters.count,failure:failure)
            }
            return SourceCheckResult(stage:.detailAndTOC,count:hits.count,chapters:detail.chapters.count)
        }catch is CancellationError{throw CancellationError()}
        catch{try Task.checkCancellation();return SourceCheckResult(stage:.searchOnly,count:hits.count,chapters:0,failure:SearchDiagnostic.message(error))}
    }
}
