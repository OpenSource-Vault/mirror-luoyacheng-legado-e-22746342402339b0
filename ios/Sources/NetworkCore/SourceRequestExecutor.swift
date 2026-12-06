// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Shared typed HTTP execution boundary. Higher layers still decide which
/// client may own a login jar or an anonymous source session.
public enum SourceRequestExecutor{
    public static func execute(_ request:SourceRequest,context:AuthorizedRequestContext,client:SourceHTTPClient,acceptHTTPError:Bool=false,responseLimit:Int?=nil,additionalCheck:(@Sendable ()->Bool)?=nil)async throws->SourceResponse{
        try context.validate(request)
        try Task.checkCancellation()
        let response=try await client.performAuthorized(request,authorization:context.lease,capability:context.capability,acceptHTTPError:acceptHTTPError,responseLimit:responseLimit,additionalCheck:additionalCheck)
        try Task.checkCancellation()
        try context.validate(SourceRequest(url:response.url,method:request.method,headers:request.headers,body:request.body,charset:request.charset,retry:request.retry,redirectPolicy:request.redirectPolicy))
        guard additionalCheck?() ?? true else{throw NetworkError.authorizationDenied}
        return response
    }
}
