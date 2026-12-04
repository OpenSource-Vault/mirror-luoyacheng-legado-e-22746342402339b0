// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SourceCore
import SigmaCore

/// Implements the inline branch of upstream SharedJsScope. No remote imports,
/// shared mutable global scope, or implicit execution at import time.
public enum InlineSourceLibrary {
    public static func resolve(_ source:SourceDocument,allowMain:Bool=false)throws->String{
        if !allowMain,let main=source.fields["mainJs"],main != .null,main != .string(""){
            guard let text=main.string,text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{throw SearchFailure.unsupported}
        }
        guard let raw=source.fields["jsLib"],raw != .null else{return ""}
        guard let library=raw.string else{throw SearchFailure.unsupported}
        let trimmed=library.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !trimmed.isEmpty else{return ""}
        guard library.utf8.count<=128*1024,!library.contains("\0") else{throw SearchFailure.limit}
        // Upstream interprets JSON maps as remote library references. Do not
        // silently evaluate them as code or fetch an unapproved dependency.
        if trimmed.hasPrefix("{"),let value=try? JSONDecoder().decode(JSONValue.self,from:Data(trimmed.utf8)),case .object=value{throw SearchFailure.unsupported}
        if let url=URL(string:trimmed),url.scheme != nil, url.host != nil{throw SearchFailure.unsupported}
        return library
    }
}
