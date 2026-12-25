// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UIKit
import BookSearchCore
import SigmaCore
import NetworkCore
import SourceCore
import ImageIO
import CryptoKit
import TypographyCore
import PhotosUI
import StorageCore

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
    var image:UIImage?=nil
    @Environment(\.readerChrome) private var chrome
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
        ReaderResultBookCover(title:hit.name,image:image)
    }
    private var metadata:some View{
        VStack(alignment:.leading,spacing:4){
            Text(hit.name).font(.system(size:16*chrome.fontScale,weight:.medium)).lineLimit(grid ? 2:3)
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
    var read=false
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
            if selected{Image(systemName:"checkmark").foregroundStyle(.primary)}
        }.foregroundStyle(read ? Color.secondary:Color.primary).accessibilityElement(children:.combine)
    }
}


// Native system navigation and glass are preferred where the SDK supports them.
enum ReaderNativeUI{
    static var available:Bool{
        #if compiler(>=6.2)
        if #available(iOS 26.0,*){return true}
        #endif
        return false
    }
}
// Shared original-style chrome. Theme colors remain separate from reader paper.
struct ReaderChrome {
    var background=Color(uiColor:.systemGroupedBackground)
    var header=Color(uiColor:.systemGroupedBackground)
    var headerInk=Color.primary
    var accent=Color.accentColor
    var fontScale:Double=1
    var shadow:Double=0
    var image:Data=Data()
    var imageBlur:Double=0
    var defaultCover:Data=Data()
    var darkHeader=false
    var liquidGlass=true
    var symbolInk=Color.primary

    static func symbolColor(_ primary:String,over background:String)->Color {
        func luminance(_ color:CGColor)->Double {
            let c=(color.components ?? []).prefix(3).map{value -> Double in
                let n=Double(value)
                return n<=0.04045 ? n/12.92:pow((n+0.055)/1.055,2.4)
            }
            guard c.count==3 else{return 0}
            return 0.2126*c[0]+0.7152*c[1]+0.0722*c[2]
        }
        guard let ink=ReadingPreferences.rgb(primary),let paper=ReadingPreferences.rgb(background) else{return .primary}
        let a=luminance(ink),b=luminance(paper)
        if (max(a,b)+0.05)/(min(a,b)+0.05)<3 {return b>0.179 ? .black:.white}
        return Color(cgColor:ink)
    }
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
        }.ignoresSafeArea()
        .accessibilityHidden(true)
    }
}
struct ReaderHeaderIcon:View{
    let name:String
    @Environment(\.readerChrome) private var chrome
    var body:some View{Image(systemName:name)}
}
struct ReaderSettingsLabel:View{
    let title:String
    var subtitle:String=""
    @Environment(\.readerChrome) private var chrome
    @ScaledMetric(relativeTo:.body) private var titleSize:CGFloat=17
    @ScaledMetric(relativeTo:.subheadline) private var subtitleSize:CGFloat=15
    var body:some View{
        VStack(alignment:.leading,spacing:6){
            Text(LocalizedStringKey(title)).font(.system(size:titleSize*CGFloat(chrome.fontScale))).foregroundStyle(.primary)
            if !subtitle.isEmpty{Text(LocalizedStringKey(subtitle)).font(.system(size:subtitleSize*CGFloat(chrome.fontScale))).foregroundStyle(.secondary)}
        }.frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,4)
    }
}

/// A settings action shares the same leading column and text rhythm as other rows.
struct ReaderSettingsActionLabel:View{
    let symbol:String
    let title:String
    var subtitle:String=""
    @Environment(\.readerChrome) private var chrome
    var body:some View{
        HStack(spacing:12){
            Image(systemName:symbol).font(.body).foregroundStyle(.primary).frame(width:24)
            ReaderSettingsLabel(title:title,subtitle:subtitle)
            Image(systemName:"chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }.contentShape(Rectangle())
    }
}

/// A stable selection layout for custom popovers. System Menu/Picker can move a
/// checkmark to the leading edge, so choices that require a trailing check use
/// this row inside ReaderAnchoredMenu instead.
struct ReaderChoiceRow:View{
    let title:String
    var symbol:String=""
    var selected:Bool=false
    var subtitle:String=""
    @Environment(\.readerChrome) private var chrome
    @ScaledMetric(relativeTo:.body) private var titleSize:CGFloat=17
    var body:some View{
        HStack(spacing:12){
            if !symbol.isEmpty{Image(systemName:symbol).font(.body).frame(width:24).foregroundStyle(chrome.symbolInk).accessibilityHidden(true)}
            VStack(alignment:.leading,spacing:3){
                Text(LocalizedStringKey(title)).font(.system(size:titleSize*CGFloat(chrome.fontScale))).foregroundStyle(.primary)
                if !subtitle.isEmpty{Text(LocalizedStringKey(subtitle)).font(.caption).foregroundStyle(.secondary)}
            }.frame(maxWidth:.infinity,alignment:.leading)
            Image(systemName:"checkmark").font(.body.weight(.semibold))
                .opacity(selected ? 1:0).frame(width:20).accessibilityHidden(true)
        }.frame(minHeight:44).contentShape(Rectangle())
            .accessibilityElement(children:.combine)
            .accessibilityAddTraits(selected ? .isSelected:[])
    }
}
struct ReaderActionRow:View{
    let title:String
    let symbol:String
    var subtitle:String=""
    var value:String=""
    var destructive=false
    @Environment(\.readerChrome) private var chrome
    @ScaledMetric(relativeTo:.body) private var titleSize:CGFloat=17
    var body:some View{
        HStack(spacing:12){
            Image(systemName:symbol).font(.body).frame(width:24).foregroundStyle(destructive ? Color.red:chrome.symbolInk).accessibilityHidden(true)
            VStack(alignment:.leading,spacing:3){
                Text(LocalizedStringKey(title)).font(.system(size:titleSize*CGFloat(chrome.fontScale)))
                if !subtitle.isEmpty{Text(LocalizedStringKey(subtitle)).font(.caption).foregroundStyle(.secondary)}
            }.frame(maxWidth:.infinity,alignment:.leading)
            if !value.isEmpty{
                Text(value).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
        }.foregroundStyle(destructive ? Color.red:Color.primary)
            .frame(minHeight:44).contentShape(Rectangle())
            .accessibilityElement(children:.combine)
    }
}
private struct ReaderMenuActionKey:EnvironmentKey{
    static let defaultValue: (@escaping ()->Void)->Void = {action in action()}
}
private extension EnvironmentValues{
    var readerRunMenuAction:(@escaping ()->Void)->Void{
        get{self[ReaderMenuActionKey.self]}
        set{self[ReaderMenuActionKey.self]=newValue}
    }
}
/// Use this button in ReaderAnchoredMenu to dismiss its popover before opening
/// another destination. Ordinary Button remains available for multi-selection.
struct ReaderMenuButton:View{
    let title:String
    let symbol:String
    var selected:Bool?=nil
    var value:String=""
    var destructive=false
    let action:()->Void
    @Environment(\.readerRunMenuAction) private var run
    var body:some View{
        Button(role:destructive ? .destructive:nil){run(action)}label:{
            if let selected{ReaderChoiceRow(title:title,symbol:symbol,selected:selected)}
            else{ReaderActionRow(title:title,symbol:symbol,value:value,destructive:destructive)}
        }.buttonStyle(.plain)
    }
}
struct ReaderAnchoredMenu<MenuContent:View>:View{
    let title:String
    let symbol:String
    let showTitle:Bool
    let fillsRow:Bool
    let width:CGFloat
    let content:()->MenuContent
    @State private var presented=false
    @State private var pendingAction:(()->Void)?
    init(title:String="更多",symbol:String="ellipsis",showTitle:Bool=false,fillsRow:Bool=false,width:CGFloat=300,@ViewBuilder content:@escaping ()->MenuContent){
        self.title=title;self.symbol=symbol;self.showTitle=showTitle;self.fillsRow=fillsRow;self.width=width;self.content=content
    }
    var body:some View{
        Button{presented.toggle()}label:{
            HStack(spacing:6){
                if showTitle{Text(LocalizedStringKey(title)).lineLimit(1).fixedSize(horizontal:true,vertical:false)}
                Image(systemName:symbol).imageScale(showTitle ? .small:.medium)
            }.padding(.horizontal,showTitle ? 5:0)
                .frame(minWidth:showTitle ? 76:32,minHeight:44)
                .fixedSize(horizontal:showTitle,vertical:false)
                .frame(maxWidth:fillsRow ? .infinity:nil,alignment:.leading)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(LocalizedStringKey(title))
            .popover(isPresented:$presented,attachmentAnchor:.rect(.bounds),arrowEdge:.top){
                ScrollView{
                    VStack(alignment:.leading,spacing:2){content()}
                        .padding(12).buttonStyle(.plain)
                }.frame(idealWidth:width,maxWidth:width,maxHeight:560)
                    .fixedSize(horizontal:false,vertical:true)
                    .presentationCompactAdaptation(.popover)
                    .environment(\.readerRunMenuAction,{action in
                        guard presented,pendingAction==nil else{return}
                        pendingAction=action
                        presented=false
                    })
                    .onDisappear{
                        // A navigation push or a second presenter must wait for
                        // the actual dismissal, including under Reduce Motion.
                        guard let action=pendingAction else{return}
                        pendingAction=nil
                        DispatchQueue.main.async{action()}
                    }
            }
    }
}

/// Destructive confirmation stays attached to the control that was tapped,
/// including a row action or a bottom batch bar on iPad.
struct ReaderDeleteButton:View{
    var title:String="删除"
    let message:String
    var showTitle=false
    var fillsRow=false
    let action:()->Void
    var body:some View{
        ReaderAnchoredMenu(title:title,symbol:"trash",showTitle:showTitle,fillsRow:fillsRow,width:280){
            Text(message).font(.subheadline).foregroundStyle(.secondary).padding(.bottom,8)
            ReaderMenuButton(title:title,symbol:"trash",destructive:true,action:action)
            ReaderMenuButton(title:"取消",symbol:"xmark"){}
        }.foregroundStyle(.red).accessibilityHint(Text(message))
    }
}

private struct ReaderCanvas:ViewModifier{
    func body(content:Content)->some View{
        content.scrollContentBackground(.hidden).background{ReaderPageBackground()}
    }
}
extension View{
    /// Only paints behind the view. A reader's explicit paper/background stays
    /// above this canvas, and native navigation glass remains system-managed.
    func readerCanvas()->some View{modifier(ReaderCanvas())}
}

/// Shared navigation/control surface. Never blur the reading text itself.
private struct ReaderGlassSurface:ViewModifier{
    let radius:CGFloat
    let tint:Color
    let preview:Bool
    @Environment(\.readerChrome) private var chrome
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ViewBuilder func body(content:Content)->some View{
        let shape=RoundedRectangle(cornerRadius:radius,style:.continuous)
        if reduceTransparency{
            content.background(Color(uiColor:.systemBackground),in:shape)
        }else{
            #if compiler(>=6.2)
            if #available(iOS 26.0,*){
                if preview{content.glassEffect(.clear,in:shape)}
                else{content.glassEffect(.regular,in:shape)}
            }else{
                fallback(content,shape:shape)
            }
            #else
            fallback(content,shape:shape)
            #endif
        }
    }
    private func fallback(_ content:Content,shape:RoundedRectangle)->some View{
        content.background{shape.fill(preview ? Material.ultraThin:Material.regular)}
    }
}
extension View{
    func readerGlass(radius:CGFloat=22,tint:Color = Color(uiColor:.systemBackground),preview:Bool=false)->some View{
        modifier(ReaderGlassSurface(radius:radius,tint:tint,preview:preview))
    }
    func readerSheetChrome()->some View{modifier(ReaderSheetChrome())}
    func readerGlassButton()->some View{modifier(ReaderGlassButtonStyle())}
    func readerGlassProminentButton()->some View{modifier(ReaderGlassButtonStyle(prominent:true))}
    func readerGlassGroup()->some View{modifier(ReaderGlassGroup())}
}

/// Use system interaction and fusion only for separate floating action buttons.
private struct ReaderGlassButtonStyle:ViewModifier{
    var prominent=false
    @ViewBuilder func body(content:Content)->some View{
        #if compiler(>=6.2)
        if #available(iOS 26.0,*){
            if prominent{content.buttonStyle(.glassProminent)}
            else{content.buttonStyle(.glass)}
        }else{
            if prominent{content.buttonStyle(.borderedProminent)}
            else{content.buttonStyle(.bordered)}
        }
        #else
        if prominent{content.buttonStyle(.borderedProminent)}
        else{content.buttonStyle(.bordered)}
        #endif
    }
}
private struct ReaderGlassGroup:ViewModifier{
    @ViewBuilder func body(content:Content)->some View{
        #if compiler(>=6.2)
        if #available(iOS 26.0,*){GlassEffectContainer(spacing:12){content}}
        else{content}
        #else
        content
        #endif
    }
}
private struct ReaderSheetChrome:ViewModifier{
    @Environment(\.readerChrome) private var chrome
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ViewBuilder func body(content:Content)->some View{
        if ReaderNativeUI.available && !reduceTransparency{content}
        else{content.presentationBackground(reduceTransparency ? AnyShapeStyle(chrome.background):AnyShapeStyle(Material.regular))}
    }
}

// Explicitly requested anonymous source image. No URLSession/AsyncImage bypass.
@MainActor enum ReaderSourceImage {
    private struct Cached{let source:SourceDocument;let image:UIImage}
    private static var shared:[String:Cached]=[:]
    private static var order:[String]=[]
    private static let folder=URL.cachesDirectory.appendingPathComponent("Reader/CoverCache-v2",isDirectory:true)
    private static func diskKey(_ url:URL,source:SourceDocument)->String?{
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        guard let bytes=try? encoder.encode(source.fields) else{return nil}
        let fingerprint=SHA256.hash(data:bytes).map{String(format:"%02x",$0)}.joined()
        return SHA256.hash(data:Data((source.id+"\u{1f}"+fingerprint+"\u{1f}"+url.absoluteString).utf8)).map{String(format:"%02x",$0)}.joined()
    }
    private static func remember(_ image:UIImage,key:String,source:SourceDocument){
        order.removeAll{$0==key};order.append(key);shared[key]=Cached(source:source,image:image)
        while order.count>64{shared.removeValue(forKey:order.removeFirst())}
    }
    private static func readDisk(_ key:String)->UIImage?{
        let file=folder.appendingPathComponent(key+".jpg")
        guard let props=try? file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),props.isRegularFile==true,props.isSymbolicLink != true,(props.fileSize ?? Int.max)<=512*1024,let data=try? Data(contentsOf:file),let image=thumbnail(data) else{return nil}
        try? FileManager.default.setAttributes([.modificationDate:Date()],ofItemAtPath:file.path)
        return image
    }
    private static func thumbnail(_ data:Data)->UIImage?{
        guard data.count<=2*1024*1024,
              let image=CGImageSourceCreateWithData(data as CFData,nil),
              let props=CGImageSourceCopyPropertiesAtIndex(image,0,nil) as? [CFString:Any],
              let w=props[kCGImagePropertyPixelWidth] as? Int,let h=props[kCGImagePropertyPixelHeight] as? Int,
              w>0,h>0,w<=8192,h<=8192,Double(w)*Double(h)<=32_000_000,
              let thumb=CGImageSourceCreateThumbnailAtIndex(image,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:512] as CFDictionary) else{return nil}
        return UIImage(cgImage:thumb)
    }
    private static func persist(_ image:UIImage,key:String)throws{
        guard let data=image.jpegData(compressionQuality:0.78),data.count<=512*1024 else{return}
        let fm=FileManager.default
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        try data.write(to:folder.appendingPathComponent(key+".jpg"),options:.atomic)
        var items=try fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey,.contentModificationDateKey]).compactMap{file -> (URL,Int,Date)? in
            guard file.pathExtension=="jpg",let props=try? file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey,.contentModificationDateKey]),props.isRegularFile==true,props.isSymbolicLink != true else{return nil}
            return (file,props.fileSize ?? 0,props.contentModificationDate ?? .distantPast)
        }.sorted{$0.2<$1.2}
        var bytes=items.reduce(0){$0+$1.1}
        while items.count>256 || bytes>24*1024*1024{let item=items.removeFirst();try fm.removeItem(at:item.0);bytes-=item.1}
    }
    static func clear()throws{
        shared.removeAll();order.removeAll()
        let fm=FileManager.default
        if fm.fileExists(atPath:folder.path){try fm.removeItem(at:folder)}
    }
    private static func key(_ url:URL,source:SourceDocument)->String{source.id+"\u{1f}"+url.absoluteString}
    static func cached(_ raw:String,source:SourceDocument)->UIImage?{
        guard let (_,url)=target(raw,source:source,allowCrossOrigin:true) else{return nil}
        let memoryKey=key(url,source:source)
        if let entry=shared[memoryKey],entry.source==source{remember(entry.image,key:memoryKey,source:source);return entry.image}
        guard let disk=diskKey(url,source:source),let image=readDisk(disk) else{return nil}
        remember(image,key:memoryKey,source:source);return image
    }
    static func target(_ raw:String,source:SourceDocument,allowCrossOrigin:Bool=false)->(HTTPSOrigin,URL)?{
        guard source.enabled,let base=URL(string:source.url),let origin=HTTPSOrigin(base),
              let url=URL(string:raw,relativeTo:base)?.absoluteURL,HTTPSOrigin(url) != nil,
              allowCrossOrigin || origin.allows(url) else{return nil}
        return (origin,url)
    }
    static func load(_ raw:String,source:SourceDocument,transport:AnonymousSearchTransport,authorization:SourceAuthorizationLease?=nil,allowCrossOrigin:Bool=false) async throws -> UIImage {
        guard let (origin,url)=target(raw,source:source,allowCrossOrigin:allowCrossOrigin),let imageOrigin=HTTPSOrigin(url) else{throw SearchFailure.permission}
        let lease:SourceAuthorizationLease
        if let authorization{lease=authorization}
        else{lease=try transport.authorize(sourceID:source.id,origin:origin,purpose:.detail,approvedImageCDN:imageOrigin,imageOriginReferer:allowCrossOrigin && imageOrigin==origin)}
        func fetch(referer:Bool)async throws->UIImage{
            let response=try await transport.fetchAnonymousImage(url,source:source,authorization:lease,originReferer:referer)
            try Task.checkCancellation()
            let mime=response.contentType?.lowercased() ?? ""
            guard !mime.contains("html"),!mime.contains("svg"),let result=thumbnail(response.data) else{throw SearchFailure.invalidResponse}
            return result
        }
        let result:UIImage
        do{result=try await fetch(referer:false)}
        catch{
            try Task.checkCancellation()
            // Retry once only for explicit same-origin image loads and a
            // refused/non-image response. No credential or CAPTCHA bypass.
            let mayRetry:Bool
            if case NetworkError.httpStatus(403)=error{mayRetry=true}
            else if case SearchFailure.invalidResponse=error{mayRetry=true}
            else{mayRetry=false}
            guard mayRetry,allowCrossOrigin,imageOrigin==origin,
                lease.allows(SourceRequest(url:url,headers:["Referer":origin.display+"/"],redirectPolicy:.reject),capability:.anonymousImage) else{throw error}
            result=try await fetch(referer:true)
        }
        try lease.withAuthorizedCommit(capability:.anonymousImage){
            remember(result,key:key(url,source:source),source:source)
            if let disk=diskKey(url,source:source){try? persist(result,key:disk)}
        }
        return result
    }
}


/// Same fallback for search and discovery; no implicit network side effects.
struct ReaderResultBookCover:View{
    let title:String
    var image:UIImage?=nil
    @Environment(\.readerChrome) private var chrome
    var body:some View{
        GeometryReader{geo in
            ZStack{
                RoundedRectangle(cornerRadius:4).fill(Color.accentColor.opacity(0.10))
                if let cover=image ?? UIImage(data:chrome.defaultCover){
                    Image(uiImage:cover).resizable().scaledToFill()
                        .frame(width:geo.size.width,height:geo.size.height).clipped()
                }else{
                    VStack(spacing:6){
                        Image(systemName:"book.closed").font(.caption)
                        Text(title).font(.caption2).multilineTextAlignment(.center).lineLimit(4)
                    }.foregroundStyle(.secondary).padding(5)
                }
            }.frame(width:geo.size.width,height:geo.size.height)
                .clipShape(RoundedRectangle(cornerRadius:4))
        }.accessibilityHidden(true)
    }
}

/// Session-only results cache. A tap authorizes a bounded batch; scrolling,
/// navigation, appearance changes and source edits never start requests.
@MainActor final class ReaderResultCoverCache:ObservableObject{
    private struct Key:Hashable{let sourceID:String;let url:URL}
    private struct Entry{let source:SourceDocument;let image:UIImage}
    private struct Candidate{let key:Key;let source:SourceDocument;let origin:HTTPSOrigin}
    @Published private var entries:[Key:Entry]=[:]
    @Published private(set) var busy=false
    @Published private(set) var status=""
    @Published private var attempted=Set<Key>()
    private var work:Task<Void,Never>?
    private var generation=UUID()
    private let capacity=48
    private let batchLimit=24
    private let attemptLimit=192

    func image(for hit:SearchHit,source:SourceDocument?)->UIImage?{
        guard let source,source.id==hit.sourceID,let url=hit.coverURL else{return nil}
        if let entry=entries[Key(sourceID:hit.sourceID,url:url)],entry.source==source{return entry.image}
        return ReaderSourceImage.cached(url.absoluteString,source:source)
    }
    private func candidates(_ hits:[SearchHit],sources:[SourceDocument])->[Candidate]{
        let byID=Dictionary(sources.map{($0.id,$0)},uniquingKeysWith:{first,_ in first})
        var seen=attempted
        var result:[Candidate]=[]
        let limit=min(batchLimit,max(0,capacity-entries.count),max(0,attemptLimit-attempted.count))
        guard limit>0 else{return []}
        for hit in hits{
            guard let source=byID[hit.sourceID],let url=hit.coverURL,
                  let (origin,target)=ReaderSourceImage.target(url.absoluteString,source:source,allowCrossOrigin:true) else{continue}
            let key=Key(sourceID:hit.sourceID,url:target)
            guard seen.insert(key).inserted else{continue}
            result.append(Candidate(key:key,source:source,origin:origin))
            if result.count==limit{break}
        }
        return result
    }
    func canLoad(_ hits:[SearchHit],sources:[SourceDocument])->Bool{
        !busy && !candidates(hits,sources:sources).isEmpty
    }
    func cancel(){work?.cancel()}
    func reset(){cancel();generation=UUID();work=nil;busy=false;entries.removeAll();attempted.removeAll();status=""}
    func load(_ hits:[SearchHit],sources:[SourceDocument],repository:SourceRepository,transport:AnonymousSearchTransport,permissions:[String:SearchPermission]){
        guard !busy else{return}
        let selected=candidates(hits,sources:sources)
        guard !selected.isEmpty else{return}
        let requestID=UUID();generation=requestID
        attempted.formUnion(selected.map(\.key))
        busy=true;status="正在加载封面"
        work=Task{@MainActor in
            defer{
                if generation==requestID{
                    if Task.isCancelled{
                        attempted.subtract(selected.map(\.key).filter{entries[$0]==nil})
                        status="封面加载已取消"
                    }
                    busy=false;work=nil
                }
            }
            // Verify persisted source snapshots before issuing any grants.
            // Issue all grants once for the confirmed batch, never mint a
            // replacement after a later fetch failure or revocation.
            guard let current=try? await repository.load() else{if generation==requestID{status="无法核对书源"};return}
            guard !Task.isCancelled,generation==requestID else{return}
            let grants=selected.compactMap{item -> (Candidate,SourceAuthorizationLease)? in
                guard current.contains(item.source),
                      let permission=permissions[item.source.id],permission.isReusable(for:item.source,issuer:transport.authorizationStore),
                      let imageOrigin=HTTPSOrigin(item.key.url),
                      let lease=try? transport.authorize(sourceID:item.source.id,origin:item.origin,purpose:.detail,approvedImageCDN:imageOrigin,imageOriginReferer:imageOrigin==item.origin) else{return nil}
                return (item,lease)
            }
            guard !grants.isEmpty else{status="封面授权失败或书源已更新";return}
            var loaded=0,failed=selected.count-grants.count
            for (item,lease) in grants{
                if Task.isCancelled{return}
                do{
                    guard try await repository.load().contains(item.source),lease.isActive(capability:.anonymousImage) else{throw SearchFailure.permission}
                    let image:UIImage
                    if let cached=ReaderSourceImage.cached(item.key.url.absoluteString,source:item.source){image=cached}
                    else{image=try await ReaderSourceImage.load(item.key.url.absoluteString,source:item.source,transport:transport,authorization:lease,allowCrossOrigin:true)}
                    try Task.checkCancellation()
                    guard try await repository.load().contains(item.source),lease.isActive(capability:.anonymousImage) else{throw SearchFailure.permission}
                    try Task.checkCancellation()
                    guard generation==requestID else{return}
                    entries[item.key]=Entry(source:item.source,image:image);loaded+=1
                }catch is CancellationError{return}
                catch{if Task.isCancelled{return};failed+=1}
                guard generation==requestID else{return}
                status="封面：已加载 \(loaded)，失败 \(failed)"
            }
        }
    }
}


/// Android-style switch with an accessible native button action.
struct ReaderOriginalSwitch:View{
    let label:String
    @Binding var isOn:Bool
    @Environment(\.readerChrome) private var chrome
    var body:some View{
        Toggle(label,isOn:$isOn).labelsHidden().tint(chrome.accent)
            .accessibilityLabel(label)
    }
}
struct ReaderOriginalCheck:View{
    let label:String
    @Binding var isOn:Bool
    @Environment(\.readerChrome) private var chrome
    var body:some View{
        Toggle(label,isOn:$isOn).tint(chrome.accent)
    }
}
/// Shared local-only image pipeline. Explicitly typed ImageIO options and
/// small validation steps keep SwiftUI's result-builder type checking bounded.
@MainActor enum ReaderLocalImageJPEG {
    static func load(_ item:PhotosPickerItem,maxPixelSize:Int) async throws -> Data {
        guard let raw=try await item.loadTransferable(type:Data.self) else{
            throw CocoaError(.fileReadCorruptFile)
        }
        try Task.checkCancellation()
        return try thumbnail(raw,maxPixelSize:maxPixelSize)
    }

    private static func thumbnail(_ raw:Data,maxPixelSize:Int)throws->Data{
        guard raw.count<=16*1024*1024,
              let source=CGImageSourceCreateWithData(raw as CFData,nil) else{
            throw CocoaError(.fileReadCorruptFile)
        }
        guard let props=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
              let width=props[kCGImagePropertyPixelWidth] as? Int,
              let height=props[kCGImagePropertyPixelHeight] as? Int else{
            throw CocoaError(.fileReadCorruptFile)
        }
        guard width>0,height>0,width<=12000,height<=12000,
              Double(width)*Double(height)<=48_000_000 else{
            throw CocoaError(.fileReadCorruptFile)
        }
        let options:[CFString:Any]=[
            kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceCreateThumbnailWithTransform:true,
            kCGImageSourceThumbnailMaxPixelSize:maxPixelSize
        ]
        guard let image=CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary) else{
            throw CocoaError(.fileReadCorruptFile)
        }
        guard let jpeg=UIImage(cgImage:image).jpegData(compressionQuality:0.65),
              jpeg.count<=512*1024 else{
            throw CocoaError(.fileReadCorruptFile)
        }
        try Task.checkCancellation()
        return jpeg
    }
}

@MainActor struct ReaderOriginalGroupCover:View{
    @Binding var bytes:Data
    @Environment(\.readerChrome) private var chrome
    @State private var selected:PhotosPickerItem?
    @State private var showError=false

    var body:some View{
        picker
            .contextMenu{Button("清除分组封面"){clearCover()}}
            .task(id:selected){await loadCover()}
            .alert("无法读取封面",isPresented:$showError){Button("确定"){}}
    }
    private var picker:some View{
        let label = preview.frame(width:88,height:124).clipped()
        return PhotosPicker(selection:$selected,matching:.images){
            label
        }
        .buttonStyle(.plain)
        .accessibilityLabel("选择分组封面")
    }
    @ViewBuilder private var preview:some View{
        if let image=UIImage(data:bytes.isEmpty ? chrome.defaultCover:bytes){
            Image(uiImage:image).resizable().scaledToFill()
        }else{
            ZStack{
                Color(uiColor:.secondarySystemBackground)
                Rectangle().strokeBorder(Color.secondary.opacity(0.35),lineWidth:1).padding(3)
                Image(systemName:"book.closed").foregroundStyle(.secondary)
            }
        }
    }
    private func clearCover(){
        selected=nil
        bytes=Data()
    }
    private func loadCover()async{
        guard let item=selected else{return}
        do{
            let jpeg=try await ReaderLocalImageJPEG.load(item,maxPixelSize:800)
            try Task.checkCancellation()
            guard selected==item else{return}
            bytes=jpeg
        }catch is CancellationError{}catch{
            if !Task.isCancelled,selected==item{showError=true}
        }
    }
}

private struct ReaderThemedNavigation:ViewModifier{
    @Environment(\.readerChrome) private var chrome
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var root=false
    func body(content:Content)->some View{
        content.navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible,for:.navigationBar)
            .toolbarColorScheme(chrome.darkHeader ? .dark:.light,for:.navigationBar)
            .toolbar(root ? .automatic:.hidden,for:.tabBar)
            .readerCanvas()
    }
}
extension View{
    func readerThemedNavigation(root:Bool=false)->some View{modifier(ReaderThemedNavigation(root:root))}
    func readerBatchBar()->some View{
        self.font(.subheadline).buttonStyle(.borderless).padding(.horizontal,16).padding(.vertical,12)
            .readerGlass(radius:28).padding(.horizontal,12).padding(.bottom,6)
    }
}

