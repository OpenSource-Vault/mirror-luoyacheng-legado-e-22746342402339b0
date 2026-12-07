// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UIKit
import BookSearchCore
import SigmaCore
import NetworkCore
import SourceCore
import ImageIO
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
    var liquidGlass=true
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
        .overlay(alignment:.top){if chrome.shadow>0 && !(ReaderNativeUI.available && chrome.liquidGlass){LinearGradient(colors:[.black.opacity(0.13),.clear],startPoint:.top,endPoint:.bottom).frame(height:chrome.shadow).allowsHitTesting(false)}}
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
        .modifier(ReaderSearchSurface())
    }
}
private struct ReaderSearchSurface:ViewModifier{
    @Environment(\.readerChrome) private var chrome
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ViewBuilder func body(content:Content)->some View{
        if reduceTransparency{content.background(Color(uiColor:.secondarySystemBackground),in:Capsule())}
        else{
            #if compiler(>=6.2)
            if #available(iOS 26.0,*),chrome.liquidGlass{content.glassEffect(.regular,in:Capsule())}
            else{content.background(.regularMaterial,in:Capsule())}
            #else
            content.background(.regularMaterial,in:Capsule())
            #endif
        }
    }
}
struct ReaderHeaderIcon:View{
    let name:String
    @Environment(\.readerChrome) private var chrome
    var body:some View{Image(systemName:name).font(.system(size:16,weight:.medium)).foregroundStyle(chrome.headerInk).frame(minWidth:28,minHeight:34)}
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
            if #available(iOS 26.0,*),chrome.liquidGlass{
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
        content.background{shape.fill(preview ? .ultraThinMaterial:.regularMaterial)}
    }
}
extension View{
    func readerGlass(radius:CGFloat=22,tint:Color = Color(uiColor:.systemBackground),preview:Bool=false)->some View{
        modifier(ReaderGlassSurface(radius:radius,tint:tint,preview:preview))
    }
    func readerSheetChrome()->some View{modifier(ReaderSheetChrome())}
}

private struct ReaderSheetChrome:ViewModifier{
    @Environment(\.readerChrome) private var chrome
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ViewBuilder func body(content:Content)->some View{
        if ReaderNativeUI.available && chrome.liquidGlass && !reduceTransparency{content}
        else{content.presentationBackground(reduceTransparency ? AnyShapeStyle(chrome.background):AnyShapeStyle(Material.regular))}
    }
}

// Explicitly requested anonymous source image. No URLSession/AsyncImage bypass.
@MainActor enum ReaderSourceImage {
    private struct Cached{let source:SourceDocument;let image:UIImage}
    private static var shared:[String:Cached]=[:]
    private static func key(_ url:URL,source:SourceDocument)->String{source.id+"\u{1f}"+url.absoluteString}
    static func cached(_ raw:String,source:SourceDocument)->UIImage?{
        guard let (_,url)=target(raw,source:source,allowCrossOrigin:true),
              let entry=shared[key(url,source:source)],entry.source==source else{return nil}
        return entry.image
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
        else{lease=try transport.authorize(sourceID:source.id,origin:origin,purpose:.detail,approvedImageCDN:imageOrigin)}
        let response=try await transport.fetchAnonymousImage(url,source:source,authorization:lease)
        try Task.checkCancellation()
        guard response.data.count<=512*1024,response.contentType?.lowercased().hasPrefix("image/")==true,
              let image=CGImageSourceCreateWithData(response.data as CFData,nil),
              let props=CGImageSourceCopyPropertiesAtIndex(image,0,nil) as? [CFString:Any],
              let w=props[kCGImagePropertyPixelWidth] as? Int,let h=props[kCGImagePropertyPixelHeight] as? Int,
              w>0,h>0,w<=4096,h<=4096,
              let thumb=CGImageSourceCreateThumbnailAtIndex(image,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:512] as CFDictionary) else{throw SearchFailure.invalidResponse}
        guard lease.isActive(capability:.anonymousImage) else{throw SearchFailure.permission}
        let result=UIImage(cgImage:thumb)
        if shared.count>=64,shared[key(url,source:source)]==nil{shared.removeValue(forKey:shared.keys.sorted().first ?? "")}
        shared[key(url,source:source)]=Cached(source:source,image:result)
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
                  let (origin,target)=ReaderSourceImage.target(url.absoluteString,source:source) else{continue}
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
                      let lease=permission.authorization,
                      lease.allows(SourceRequest(url:item.key.url,redirectPolicy:.reject),capability:.anonymousImage) else{return nil}
                return (item,lease)
            }
            guard !grants.isEmpty else{status="封面授权失败或书源已更新";return}
            var loaded=0,failed=selected.count-grants.count
            for (item,lease) in grants{
                if Task.isCancelled{return}
                do{
                    guard try await repository.load().contains(item.source),lease.isActive(capability:.anonymousImage) else{throw SearchFailure.permission}
                    let image=try await ReaderSourceImage.load(item.key.url.absoluteString,source:item.source,transport:transport,authorization:lease)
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
        Button{isOn.toggle()}label:{
            HStack(spacing:8){
                Image(systemName:isOn ? "checkmark.square.fill":"square").font(.system(size:20)).foregroundStyle(isOn ? chrome.accent:.secondary)
                Text(label).foregroundStyle(.primary)
            }.frame(minHeight:44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(label).accessibilityValue(isOn ? "开启":"关闭")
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
        PhotosPicker(selection:$selected,matching:.images){
            preview.frame(width:88,height:124).clipped()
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

/// Unified application menus: light frosted surface, readable text,
/// rounded corners and an outside dismissal target. System permission and
/// Files panels remain native. Reduce Motion disables entrance movement.
struct ReaderOriginalPopup<Content:View>:View{
    let count:Int
    let close:()->Void
    @ViewBuilder var content:()->Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared=false
    @Environment(\.readerChrome) private var chrome
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var body:some View{
        GeometryReader{geo in
            ZStack(alignment:.topTrailing){
                Rectangle().fill(Color.black.opacity(reduceTransparency ? 0.28 : 0.12))
                    .contentShape(Rectangle()).onTapGesture(perform:close)
                    .accessibilityHidden(true)
                ScrollView{
                    VStack(spacing:0,content:content)
                }
                .frame(width:min(max(geo.size.width*0.64,220),min(geo.size.width-16,340)),
                       height:min(CGFloat(max(1,count))*48+12,max(48,geo.size.height-16)))
                .readerGlass(radius:24,tint:chrome.background)
                .padding(.top,6).padding(.trailing,8)
                .scaleEffect(appeared || reduceMotion ? 1:0.96,anchor:.topTrailing)
                .opacity(appeared || reduceMotion ? 1:0)
                .accessibilityElement(children:.contain)
                .accessibilityAction(.escape){close()}
            }
        }
        .onAppear{
            withAnimation(reduceMotion ? nil:.easeOut(duration:0.18)){appeared=true}
        }
        .transition(.opacity)
    }
}
struct ReaderPopupRow:View{
    let title:String
    var icon:String?=nil
    var checked:Bool?=nil
    var centered=false
    @Environment(\.readerChrome) private var chrome
    @Environment(\.isEnabled) private var enabled
    var body:some View{
        HStack(spacing:12){
            if let icon{Image(systemName:icon).font(.system(size:18)).frame(width:23)}
            if centered{Spacer(minLength:0)}
            Text(title).font(.system(size:16*chrome.fontScale)).lineLimit(2)
            Spacer(minLength:0)
            if let checked{Image(systemName:checked ? "checkmark.square.fill":"square").foregroundStyle(checked ? chrome.accent:Color.secondary)}
        }.foregroundStyle(enabled ? Color.primary:Color.secondary).padding(.horizontal,16).frame(height:48).contentShape(Rectangle())
    }
}

private struct ReaderThemedNavigation:ViewModifier{
    @Environment(\.readerChrome) private var chrome
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ViewBuilder func body(content:Content)->some View{
        if ReaderNativeUI.available && chrome.liquidGlass && !reduceTransparency{
            content.toolbarBackground(.automatic,for:.navigationBar)
                .navigationBarTitleDisplayMode(.inline)
        }else{
            let surface=chrome.liquidGlass && !reduceTransparency ? AnyShapeStyle(Material.regular):AnyShapeStyle(chrome.header)
            content.toolbarBackground(surface,for:.navigationBar)
                .toolbarBackground(.visible,for:.navigationBar)
                .toolbarColorScheme(chrome.darkHeader ? .dark:.light,for:.navigationBar)
                .navigationBarTitleDisplayMode(.inline)
        }
    }
}
extension View{
    func readerThemedNavigation()->some View{modifier(ReaderThemedNavigation())}
}

/// Preserve each NavigationStack and its list state. Animate only its
/// presentation on selection, not the identity of the destination.
struct ReaderTabEntrance:ViewModifier{
    let active:Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible=true
    func body(content:Content)->some View{
        content.opacity(visible || reduceMotion ? 1:0.92)
            .onChange(of:active,initial:true){_,isActive in
                if !isActive{visible=false}
                else{withAnimation(reduceMotion ? nil:.easeOut(duration:0.20)){visible=true}}
            }
    }
}
