// SPDX-License-Identifier: GPL-3.0-only
import Foundation
public struct FeedArticle:Codable,Equatable,Identifiable,Sendable{
    public let id:String
    public let sourceID:String
    public let title:String
    public let body:String
    public let link:String?
    public let dateLabel:String
    public var categoryIDs:[String]?
    public var imageURL:String?
    public var detailBody:String?
    public var displayBody:String{detailBody ?? body}
    public func belongs(to categoryID:String?)->Bool{guard let categoryID,!categoryID.isEmpty else{return categoryIDs?.isEmpty ?? true};return categoryIDs?.contains(categoryID) ?? false}
    public var isRead:Bool
    public var favorite:Bool
    public var favoriteGroup:String?
    public var resolvedFavoriteGroup:String{favoriteGroup ?? "默认分组"}
    public static func validFavoriteGroup(_ raw:String)->Bool{!raw.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && raw.utf8.count<=128 && !raw.contains("\0") }
    public init(id:String,sourceID:String,title:String,body:String,link:String?,dateLabel:String,isRead:Bool=false,favorite:Bool=false,categoryIDs:[String]?=nil,imageURL:String?=nil,detailBody:String?=nil){
        self.id=id;self.sourceID=sourceID;self.title=title;self.body=body;self.link=link;self.dateLabel=dateLabel;self.isRead=isRead;self.favorite=favorite;self.categoryIDs=categoryIDs;self.imageURL=imageURL;self.detailBody=detailBody
    }
    public var valid:Bool{
        id.utf8.count==64 && id.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)} &&
        !sourceID.isEmpty && sourceID.utf8.count<=8192 && !title.isEmpty && title.utf8.count<=4096 &&
        body.utf8.count<=64*1024 && dateLabel.utf8.count<=1024 && (link.map{Self.externalURL($0) != nil} ?? true) &&
        (favoriteGroup.map(Self.validFavoriteGroup) ?? true) && (detailBody.map{!$0.isEmpty && $0.utf8.count<=64*1024} ?? true) && (imageURL.map{Self.externalURL($0) != nil} ?? true) &&
        (categoryIDs.map{ids in ids.count<=32 && Set(ids).count==ids.count && ids.allSatisfy{$0.utf8.count==64 && $0.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}}} ?? true)
    }
    public static func externalURL(_ raw:String)->URL?{
        guard raw.utf8.count<=8192,let url=URL(string:raw),["https","http"].contains(url.scheme?.lowercased() ?? ""),
              let host=url.host,!host.isEmpty,url.user==nil,url.password==nil else{return nil}
        return url
    }
}
