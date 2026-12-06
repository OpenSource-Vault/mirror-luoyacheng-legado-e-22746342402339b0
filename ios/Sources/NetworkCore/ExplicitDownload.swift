// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// A user-initiated, anonymous, single-origin operation. Call only after
/// the UI action has been confirmed; never from source JS or background jobs.
public enum ExplicitDownload {
    public static func perform(_ request:SourceRequest,maxBytes:Int,allowPOST:Bool=false)async throws->SourceResponse {
        guard maxBytes>0,let origin=HTTPSOrigin(request.url),
              request.method != .post || allowPOST,
              !request.headers.keys.contains(where:{["cookie","authorization","proxy-authorization","x-api-key"].contains($0.lowercased())}) else{throw NetworkError.authorizationDenied}
        let store=SourceAuthorizationStore(maxRequests:8,maxConcurrent:1,maxReceivedBytes:maxBytes)
        let id="explicit:"+UUID().uuidString
        let lease=try store.grant(sourceKey:id,origin:origin,expiresAt:Date().addingTimeInterval(120),allowPOST:allowPOST)
        let context=try AuthorizedRequestContext(sourceID:id,origin:origin,lease:lease,issuer:store,capability:.page)
        let client=SourceHTTPClient(cookiesEnabled:false,maxConcurrent:1,maxBytes:maxBytes,loginOrigin:origin)
        return try await SourceRequestExecutor.execute(request,context:context,client:client,responseLimit:maxBytes)
    }
}
