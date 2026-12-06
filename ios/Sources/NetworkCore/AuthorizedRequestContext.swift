// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// The network boundary accepts an actual issued lease, never an optional
/// offline plan permission. A context does not grant or renew authorization.
public struct AuthorizedRequestContext:Sendable{
    public let sourceID:String
    public let origin:HTTPSOrigin
    public let lease:SourceAuthorizationLease
    public let capability:SourceAuthorizationCapability
    public init(sourceID:String,origin:HTTPSOrigin,lease:SourceAuthorizationLease,issuer:SourceAuthorizationStore,capability:SourceAuthorizationCapability)throws{
        guard sourceID==lease.sourceKey,lease.isIssued(by:issuer),
              lease.allows(SourceRequest(url:URL(string:origin.display)!),capability:capability) else{throw NetworkError.authorizationDenied}
        self.sourceID=sourceID;self.origin=origin;self.lease=lease;self.capability=capability
    }
    public func validate(_ request:SourceRequest)throws{
        guard origin.allows(request.url),lease.allows(request,capability:capability) else{throw NetworkError.authorizationDenied}
    }
}
