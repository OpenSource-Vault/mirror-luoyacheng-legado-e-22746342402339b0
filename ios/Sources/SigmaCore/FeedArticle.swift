// SPDX-License-Identifier: GPL-3.0-only
import Foundation
public struct FeedArticle:Codable,Equatable,Identifiable,Sendable{
    public let id:String
    public let sourceID:String
    public let title:String
    public let body:String
    public let link:String?
    public let dateLabel:String
    public var isRead:Bool
    public var favorite:Bool
    public init(id:String,sourceID:String,title:String,body:String,link:String?,dateLabel:String,isRead:Bool=false,favorite:Bool=false){
        self.id=id;self.sourceID=sourceID;self.title=title;self.body=body;self.link=link;self.dateLabel=dateLabel;self.isRead=isRead;self.favorite=favorite
    }
    public var valid:Bool{
        id.utf8.count==64 && id.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)} &&
        !sourceID.isEmpty && sourceID.utf8.count<=8192 && !title.isEmpty && title.utf8.count<=4096 &&
        body.utf8.count<=64*1024 && dateLabel.utf8.count<=1024 && (link.map{Self.externalURL($0) != nil} ?? true)
    }
    public static func externalURL(_ raw:String)->URL?{
        guard raw.utf8.count<=8192,let url=URL(string:raw),["https","http"].contains(url.scheme?.lowercased() ?? ""),
              let host=url.host,!host.isEmpty,url.user==nil,url.password==nil else{return nil}
        return url
    }
}
