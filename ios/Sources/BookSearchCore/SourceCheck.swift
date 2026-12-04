// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SourceCore
import NetworkCore

public enum SourceCheckStage:String,Sendable {case searchFailed,empty,searchOnly,detailAndTOC}
public struct SourceCheckResult:Sendable {
    public let stage:SourceCheckStage
    public let count:Int
    public let chapters:Int
}
public struct SourceChecker:Sendable {
    let transport:any BookSearchTransport & BookPageTransport
    public init(transport:any BookSearchTransport & BookPageTransport){self.transport=transport}
    public func check(source:SourceDocument,keyword:String,permission:SearchPermission,includeDetail:Bool)async throws->SourceCheckResult {
        let plan=try SearchPlan(source:source,keyword:keyword,permission:permission)
        let hits:[SearchHit]
        do{hits=try plan.parse(await transport.fetch(plan))}
        catch is CancellationError{throw CancellationError()}
        catch{try Task.checkCancellation();return SourceCheckResult(stage:.searchFailed,count:0,chapters:0)}
        try Task.checkCancellation()
        guard let hit=hits.first else{return SourceCheckResult(stage:.empty,count:0,chapters:0)}
        guard includeDetail else{return SourceCheckResult(stage:.searchOnly,count:hits.count,chapters:0)}
        do{
            let detail=try await BookDetailPlan(source:source,hit:hit,permission:permission).load(using:transport)
            return SourceCheckResult(stage:.detailAndTOC,count:hits.count,chapters:detail.chapters.count)
        }catch is CancellationError{throw CancellationError()}
        catch{try Task.checkCancellation();return SourceCheckResult(stage:.searchOnly,count:hits.count,chapters:0)}
    }
}
