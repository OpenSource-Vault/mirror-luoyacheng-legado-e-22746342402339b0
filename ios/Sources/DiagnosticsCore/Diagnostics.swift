// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Deliberately accepts only fixed event codes, never URLs, user text, errors,
/// source definitions, credentials, or article/book contents.
public enum DiagnosticEvent:String,Codable,Sendable{
    case startupOK,startupFailed,sourceImportOK,sourceImportFailed,backupOK,backupFailed,backupCancelled
    case restoreOK,storageScanOK,storageScanFailed,cacheClearOK,cacheClearFailed
}
public struct DiagnosticEntry:Codable,Equatable,Identifiable,Sendable{
    public let id:UUID
    public let date:Date
    public let event:DiagnosticEvent
    public init(event:DiagnosticEvent,date:Date=Date()){id=UUID();self.date=date;self.event=event}
}
public actor DiagnosticsJournal{
    public static let shared=DiagnosticsJournal()
    private let capacity:Int
    private var entries:[DiagnosticEntry]=[]
    public init(capacity:Int=200){self.capacity=min(500,max(1,capacity))}
    public func record(_ event:DiagnosticEvent){
        entries.append(DiagnosticEntry(event:event))
        if entries.count>capacity{entries.removeFirst(entries.count-capacity)}
    }
    public func snapshot()->[DiagnosticEntry]{entries}
    public func clear(){entries=[]}
    public func report()->String{
        let format=ISO8601DateFormatter()
        return (["Reader diagnostics v1","Session events only; no URLs or user content."]+entries.map{"\(format.string(from:$0.date)) \($0.event.rawValue)"}).joined(separator:"\n")+"\n"
    }
}
public enum AppAppearance:String,CaseIterable,Sendable{case system,light,dark}
public enum AppAccent:String,CaseIterable,Sendable{case blue,teal,purple,rose,neutral}
public enum CacheInspection{
    /// Inspect only regular files matching the cache's own SHA256 naming scheme.
    public static func usage(folder:URL,suffix:String)throws->Int64{
        let fm=FileManager.default
        guard fm.fileExists(atPath:folder.path) else{return 0}
        let urls=try fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey],options:[.skipsHiddenFiles])
        var total:Int64=0
        for url in urls where url.pathExtension==suffix{
            let key=url.deletingPathExtension().lastPathComponent
            guard key.utf8.count==64,key.utf8.allSatisfy({(48...57).contains($0)||(97...102).contains($0)}) else{continue}
            let props=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
            guard props.isRegularFile==true,props.isSymbolicLink != true else{continue}
            total+=Int64(max(0,props.fileSize ?? 0))
        }
        return total
    }
}
