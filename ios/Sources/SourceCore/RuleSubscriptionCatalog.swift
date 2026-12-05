// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public struct RuleSubscriptionRecord:Codable,Equatable,Sendable,Identifiable{
    public let id:UUID
    public var name:String
    public let url:String
    public let type:Int
    public var lastApplied:Date?
    public init(id:UUID=UUID(),name:String,url:String,type:Int,lastApplied:Date?=nil){
        self.id=id;self.name=name;self.url=url;self.type=type;self.lastApplied=lastApplied
    }
    public var valid:Bool{
        guard [0,1,3].contains(type),!name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,name.utf8.count<=256,url.utf8.count<=8192,
              let parts=URLComponents(string:url),parts.scheme?.lowercased()=="https",parts.host != nil,parts.user==nil,parts.password==nil,parts.fragment==nil else{return false}
        return !url.contains("\0") && !name.contains("\0") && (lastApplied?.timeIntervalSince1970.isFinite ?? true)
    }
}
public enum RuleSubscriptionCatalog{
    public static func decode(_ data:Data)throws->[RuleSubscriptionRecord]{
        if data.isEmpty{return []}
        guard data.count<=512*1024 else{throw SourceEditError.invalid}
        let records=try JSONDecoder().decode([RuleSubscriptionRecord].self,from:data)
        try validate(records);return records
    }
    public static func encode(_ records:[RuleSubscriptionRecord])throws->Data{
        try validate(records)
        let data=try JSONEncoder().encode(records)
        guard data.count<=512*1024 else{throw SourceEditError.invalid}
        return data
    }
    private static func validate(_ records:[RuleSubscriptionRecord])throws{
        guard records.count<=64,records.allSatisfy(\.valid),Set(records.map(\.id)).count==records.count,
              Set(records.map{String($0.type)+"\n"+$0.url}).count==records.count else{throw SourceEditError.invalid}
    }
    public static func save(_ record:RuleSubscriptionRecord,in records:[RuleSubscriptionRecord])throws->[RuleSubscriptionRecord]{
        var next=records
        if let index=next.firstIndex(where:{$0.type==record.type && $0.url==record.url}){
            next[index].name=record.name
            if let date=record.lastApplied{next[index].lastApplied=date}
        }else{next.append(record)}
        try validate(next);return next
    }
}
