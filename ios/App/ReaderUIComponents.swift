// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UIKit
import BookSearchCore
import SigmaCore
import NetworkCore
import SourceCore
import ImageIO

struct ReaderPill:View{
    let title:String
    let selected:Bool
    var body:some View{
        Text(title).font(.subheadline.weight(selected ? .semibold:.regular))
            .padding(.horizontal,14).frame(minHeight:44)
            .foregroundStyle(selected ? Color.accentColor:Color.primary)
            .background(selected ? Color.accentColor.opacity(0.14):Color(uiColor:.secondarySystemGroupedBackground),in:Capsule())
    }
}
struct ReaderMetric:View{
    let title:String
    let value:Int
    let icon:String
    var body:some View{
        VStack(alignment:.leading,spacing:5){
            Image(systemName:icon).foregroundStyle(Color.accentColor)
            Text(value,format:.number).font(.title2.weight(.semibold)).monospacedDigit()
            Text(title).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth:.infinity,alignment:.leading)
        .accessibilityElement(children:.combine)
    }
}
struct DiscoveryBookTile:View{
    let hit:SearchHit
    let grid:Bool
    var body:some View{
        if grid{
            VStack(alignment:.leading,spacing:8){
                cover.frame(maxWidth:.infinity).aspectRatio(0.8,contentMode:.fit)
                metadata
            }.frame(maxWidth:.infinity,alignment:.leading)
        }else{
            HStack(alignment:.top,spacing:12){
                cover.frame(width:55,height:76)
                metadata
                Spacer(minLength:0)
            }
        }
    }
    private var cover:some View{
        ZStack{
            RoundedRectangle(cornerRadius:8).fill(Color.accentColor.opacity(0.1))
            Image(systemName:"book.closed").font(.title2).foregroundStyle(Color.accentColor)
        }.accessibilityHidden(true)
    }
    private var metadata:some View{
        VStack(alignment:.leading,spacing:4){
            Text(hit.name).font(.headline).lineLimit(grid ? 2:3)
            if !hit.author.isEmpty{Text(hit.author).font(.caption).foregroundStyle(.secondary).lineLimit(2)}
            if !hit.kind.isEmpty{Text(hit.kind).font(.caption2).foregroundStyle(.secondary).lineLimit(1)}
            if !grid,!hit.intro.isEmpty{Text(hit.intro).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)}
        }
    }
}


/// Original text TOC row semantics: item_chapter_list.xml and
/// ChapterListAdapter.kt. Keep network access policy separate from the icon.
struct OriginalTOCLabel:View{
    let chapter:ChapterRecord
    var offline=false
    var selected=false
    var body:some View{
        HStack(spacing:8){
            if chapter.fields["isVip"] == .bool(true) && chapter.fields["isPay"] != .bool(true){
                Image(systemName:"lock").font(.subheadline).foregroundStyle(.secondary)
                    .accessibilityLabel("VIP")
            }
            VStack(alignment:.leading,spacing:3){
                Text(chapter.title+(offline ? " · 离线":""))
                    .font(chapter.fields["isVolume"] == .bool(true) ? .headline:.body)
                    .lineLimit(1)
                if let tag=chapter.fields["tag"]?.string,!tag.isEmpty{
                    Text(tag).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength:0)
            if selected{Image(systemName:"checkmark").foregroundStyle(Color.accentColor)}
        }.accessibilityElement(children:.combine)
    }
}


// Shared original-style chrome. Theme colors remain separate from reader paper.
struct ReaderChrome {
    var background=Color(uiColor:.systemBackground)
    var header=Color(uiColor:.systemBackground)
    var headerInk=Color.primary
    var accent=Color.accentColor
    var fontScale:Double=1
    var shadow:Double=0
    var image:Data=Data()
    var imageBlur:Double=0
    var defaultCover:Data=Data()
    var darkHeader=false
}
private struct ReaderChromeKey:EnvironmentKey{static let defaultValue=ReaderChrome()}
extension EnvironmentValues{
    var readerChrome:ReaderChrome{get{self[ReaderChromeKey.self]}set{self[ReaderChromeKey.self]=newValue}}
}
struct ReaderPageBackground:View{
    @Environment(\.readerChrome) private var chrome
    var body:some View{
        GeometryReader{geo in
            ZStack{
                chrome.background
                if !chrome.image.isEmpty,let image=UIImage(data:chrome.image){
                    Image(uiImage:image).resizable().scaledToFill().frame(width:geo.size.width,height:geo.size.height).blur(radius:CGFloat(chrome.imageBlur)).clipped()
                    chrome.background.opacity(0.78)
                }
            }
        }.ignoresSafeArea(edges:.bottom)
        .overlay(alignment:.top){if chrome.shadow>0{LinearGradient(colors:[.black.opacity(0.13),.clear],startPoint:.top,endPoint:.bottom).frame(height:chrome.shadow).allowsHitTesting(false)}}
        .accessibilityHidden(true)
    }
}
struct ReaderHeaderSearch:View{
    let placeholder:String
    @Binding var text:String
    @Environment(\.readerChrome) private var chrome
    var body:some View{
        HStack(spacing:6){
            Image(systemName:"magnifyingglass").font(.system(size:16,weight:.medium))
                .accessibilityHidden(true)
            TextField("",text:$text,prompt:Text(placeholder).foregroundColor(chrome.headerInk.opacity(0.92)))
                .textFieldStyle(.plain).autocorrectionDisabled().textInputAutocapitalization(.never)
                .submitLabel(.search).accessibilityLabel(placeholder)
            if !text.isEmpty{Button{ text="" }label:{Image(systemName:"xmark.circle.fill").font(.system(size:14))}.buttonStyle(.plain).accessibilityLabel("清空搜索")}
        }.font(.system(size:16*chrome.fontScale)).foregroundStyle(chrome.headerInk)
        .padding(.horizontal,10).frame(minHeight:34)
        .background(chrome.headerInk.opacity(0.12),in:Capsule())
    }
}
struct ReaderHeaderIcon:View{
    let name:String
    @Environment(\.readerChrome) private var chrome
    var body:some View{Image(systemName:name).font(.system(size:20,weight:.regular)).foregroundStyle(chrome.headerInk)}
}
struct ReaderSettingsLabel:View{
    let title:String
    var subtitle:String=""
    @Environment(\.readerChrome) private var chrome
    var body:some View{
        VStack(alignment:.leading,spacing:6){
            Text(title).font(.system(size:17*chrome.fontScale)).foregroundStyle(.primary)
            if !subtitle.isEmpty{Text(subtitle).font(.system(size:14*chrome.fontScale)).foregroundStyle(.secondary)}
        }.frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,9)
    }
}

// Explicitly requested anonymous source image. No URLSession/AsyncImage bypass.
@MainActor enum ReaderSourceImage {
    static func load(_ raw:String,source:SourceDocument,transport:AnonymousSearchTransport) async throws -> UIImage {
        guard source.enabled,let base=URL(string:source.url),let origin=HTTPSOrigin(base),let url=URL(string:raw,relativeTo:base)?.absoluteURL,origin.allows(url) else{throw SearchFailure.permission}
        let lease=try transport.authorize(sourceID:source.id,origin:origin,purpose:.detail)
        let permission=SearchPermission(sourceID:source.id,origin:origin,allowPOST:false,allowScript:false,authorization:lease)
        let response=try await transport.fetchPage(SourceRequest(url:url),source:source,permission:permission)
        try Task.checkCancellation()
        guard response.data.count<=512*1024,response.contentType?.lowercased().hasPrefix("image/")==true,
              let image=CGImageSourceCreateWithData(response.data as CFData,nil),
              let props=CGImageSourceCopyPropertiesAtIndex(image,0,nil) as? [CFString:Any],
              let w=props[kCGImagePropertyPixelWidth] as? Int,let h=props[kCGImagePropertyPixelHeight] as? Int,
              w>0,h>0,w<=4096,h<=4096,
              let thumb=CGImageSourceCreateThumbnailAtIndex(image,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:512] as CFDictionary) else{throw SearchFailure.invalidResponse}
        return UIImage(cgImage:thumb)
    }
}
