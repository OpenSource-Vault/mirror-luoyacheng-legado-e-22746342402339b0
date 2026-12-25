// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CoreGraphics

public enum ReaderFont:String,CaseIterable,Codable,Sendable {
    case sans,serif,bold
    public var postScriptName:String{
        switch self{case .sans:return "PingFangSC-Regular";case .serif:return "SongtiSC-Regular";case .bold:return "PingFangSC-Semibold"}
    }
}
public enum ReaderTheme:String,CaseIterable,Codable,Sendable {case system,paper,sepia,green,dark,custom}
public enum ReaderTapAction:String,CaseIterable,Codable,Sendable{
    case none,previousPage,nextPage,previousChapter,nextChapter,settings,directory
    public var title:String{
        switch self{
        case .none:return "无操作"
        case .previousPage:return "上一页"
        case .nextPage:return "下一页"
        case .previousChapter:return "上一章"
        case .nextChapter:return "下一章"
        case .settings:return "阅读设置"
        case .directory:return "目录与书签"
        }
    }
}
public enum ReaderMenuAction:String,CaseIterable,Codable,Sendable{
    case speech,cleanup,reviews,images,directory,bookmark,search,annotation,autoPage,archives
    public var title:String{
        switch self{
        case .speech:return "语音朗读"
        case .cleanup:return "正文净化"
        case .reviews:return "章节与段落评论"
        case .images:return "章节插图"
        case .directory:return "目录与书签"
        case .bookmark:return "添加书签"
        case .search:return "正文搜索与导出"
        case .annotation:return "选择文字 / 摘录 / 字典"
        case .autoPage:return "自动翻页"
        case .archives:return "旧版书签与摘录"
        }
    }
    public var symbol:String{
        switch self{
        case .speech:return "speaker.wave.2"
        case .cleanup:return "text.badge.checkmark"
        case .reviews:return "bubble.left"
        case .images:return "photo.on.rectangle"
        case .directory:return "list.bullet"
        case .bookmark:return "bookmark"
        case .search:return "magnifyingglass"
        case .annotation:return "highlighter"
        case .autoPage:return "timer"
        case .archives:return "archivebox"
        }
    }
}
public struct ReaderInteraction:Codable,Equatable,Sendable{
    public var interval:Double=15
    public var crossChapter=false
    public var preloadNext:Bool?
    public var tapEnabled:Bool?
    public var swipeEnabled:Bool?
    public var reverseDirection:Bool?
    public var turnSeconds:Double?
    public var allowTap:Bool{get{tapEnabled ?? true}set{tapEnabled=newValue}}
    public var allowSwipe:Bool{get{swipeEnabled ?? true}set{swipeEnabled=newValue}}
    public var rightToLeft:Bool{get{reverseDirection ?? false}set{reverseDirection=newValue}}
    public var animationSeconds:Double{get{let v=turnSeconds ?? 0.22;return v.isFinite ? min(0.65,max(0.1,v)):0.22}set{turnSeconds=newValue}}
    public var menuOrder:[ReaderMenuAction]?
    public var menu:[ReaderMenuAction]{
        get{
            var seen=Set<ReaderMenuAction>()
            return (menuOrder ?? ReaderMenuAction.allCases).filter{seen.insert($0).inserted}
        }
        set{menuOrder=newValue}
    }
    public var shouldPreload:Bool{get{preloadNext ?? false}set{preloadNext=newValue}}
    public var zones:[ReaderTapAction]=[.previousPage,.none,.nextPage,.previousPage,.settings,.nextPage,.previousPage,.directory,.nextPage]
    public init(){}
    public var validated:Self{
        var value=self
        value.interval=interval.isFinite ? min(120,max(5,interval)):15
        if zones.count != 9{value.zones=Self().zones}
        if menuOrder != nil{value.menuOrder=menu}
        return value
    }
    public func action(x:Double,y:Double,width:Double,height:Double)->ReaderTapAction{
        guard x.isFinite,y.isFinite,width.isFinite,height.isFinite,width>0,height>0,x>=0,y>=0,x<=width,y<=height else{return .none}
        let col=min(2,Int(x/width*3)),row=min(2,Int(y/height*3))
        return validated.zones[row*3+col]
    }
}
public enum OriginalPageAnimation:String,CaseIterable,Codable,Sendable{case simulation,cover,slide,scroll,none,circularRipple,linearRipple,shatter,fade
    public var title:String{switch self{case .simulation:return "仿真";case .cover:return "覆盖";case .slide:return "滑动";case .scroll:return "滚动";case .none:return "无动画";case .circularRipple:return "水波纹 · 圆";case .linearRipple:return "水波纹 · 直";case .shatter:return "碎片";case .fade:return "渐隐"}}
}
public enum OriginalTipContent:String,CaseIterable,Codable,Sendable{case none,book,chapter,time,battery,batteryPercentage,pageNumber,progress,progressInteger,page,timeBattery,timeBatteryPercentage,chapterProgress
    public var title:String{switch self{case .none:return "无";case .book:return "书名";case .chapter:return "章名";case .page:return "页码/总页数";case .pageNumber:return "页码";case .chapterProgress:return "本章进度";case .progress:return "全书进度";case .progressInteger:return "全书进度（整数）";case .time:return "时间";case .battery:return "电量";case .batteryPercentage:return "电量百分比";case .timeBattery:return "时间和电量";case .timeBatteryPercentage:return "时间和电量百分比"}}
}
public struct OriginalReaderLayout:Codable,Equatable,Sendable{
    public var letterSpacing:Double=0.5
    public var indent:Double=2
    public var justify=false
    public var underline=false
    public var top:Double=16
    public var bottom:Double=16
    public var left:Double=16
    public var right:Double=16
    public var headerTop:Double=0
    public var headerBottom:Double=0
    public var headerLeft:Double=0
    public var headerRight:Double=0
    public var footerTop:Double=0
    public var footerBottom:Double=0
    public var footerLeft:Double=0
    public var footerRight:Double=0
    public var headerLine=false
    public var footerLine=false
    public var headerVisible=true
    public var footerVisible=true
    public var header:[OriginalTipContent]=[.chapter,.none,.none]
    public var footer:[OriginalTipContent]=[.none,.none,.page]
    public var tipSize:Double=12
    public var tipColor:String?=nil
    public var dividerColor:String?=nil
    public var hideStatusBar=false
    public var selectText=true
    public var showBrightness=true
    public var pageSlider=true
    public var animation:OriginalPageAnimation = .slide
    public var touchSlop:Double=35
    public init(){}
    public var validated:Self{
        var v=self
        func clamp(_ n:Double,_ minValue:Double,_ maxValue:Double,_ fallback:Double)->Double{n.isFinite ? min(maxValue,max(minValue,n)):fallback}
        v.letterSpacing=clamp(letterSpacing,-1,12,0);v.indent=clamp(indent,0,4,0)
        v.top=clamp(top,0,60,16);v.bottom=clamp(bottom,0,60,16);v.left=clamp(left,0,60,16);v.right=clamp(right,0,60,16)
        v.headerTop=clamp(headerTop,0,30,0);v.headerBottom=clamp(headerBottom,0,30,0);v.headerLeft=clamp(headerLeft,0,30,0);v.headerRight=clamp(headerRight,0,30,0)
        v.footerTop=clamp(footerTop,0,30,0);v.footerBottom=clamp(footerBottom,0,30,0);v.footerLeft=clamp(footerLeft,0,30,0);v.footerRight=clamp(footerRight,0,30,0)
        v.tipSize=clamp(tipSize,8,20,12);v.touchSlop=clamp(touchSlop,15,100,35)
        if header.count != 3{v.header=Self().header};if footer.count != 3{v.footer=Self().footer}
        if let tipColor,ReadingPreferences.rgb(tipColor)==nil{v.tipColor=nil}
        if let dividerColor,ReadingPreferences.rgb(dividerColor)==nil{v.dividerColor=nil}
        return v
    }
}
public struct ReadingPreferences:Codable,Equatable,Sendable {
    public var font:ReaderFont = .sans
    public var theme:ReaderTheme = .system
    public var fontSize:Double=20
    public var lineSpacing:Double=8
    public var paragraphSpacing:Double=4
    public var margin:Double=16
    public var customBackground:String="F7F2E5"
    public var customForeground:String="38352E"
    public var systemFontName:String?
    public var resolvedFontName:String{
        guard let name=systemFontName,!name.isEmpty,name.utf8.count<=128,!name.contains("\0") else{return font.postScriptName}
        return name
    }
    // Optional for decoding preferences persisted by earlier versions.
    public var interaction:ReaderInteraction?
    public var originalLayout:OriginalReaderLayout?
    public var originalStyleName:String?
    public var originalNightBackground:String?
    public var originalNightForeground:String?
    public var backgroundAsset:String?
    public var backgroundAlpha:Double?
    private struct DayPaper:Codable,Equatable,Sendable {
        let theme:ReaderTheme
        let asset:String?
        let alpha:Double?
        let style:String?
    }
    private var dayPaper:DayPaper?

    /// Preserve the paper independently of any font or spacing changes
    /// made while reading at night. Old dark-only records fall back to white.
    public mutating func setNightMode(_ enabled:Bool){
        guard enabled != (theme == .dark) else{return}
        if enabled {
            dayPaper=DayPaper(theme:theme,asset:backgroundAsset,alpha:backgroundAlpha,style:originalStyleName)
            theme = .dark
            originalStyleName=nil
            backgroundAsset=nil
            backgroundAlpha=nil
        }else{
            theme=dayPaper?.theme ?? .paper
            if let dayPaper {
                backgroundAsset=dayPaper.asset
                backgroundAlpha=dayPaper.alpha
                originalStyleName=dayPaper.style
            }
            dayPaper=nil
        }
    }
    public mutating func selectPaper(_ next:ReaderTheme){
        if next == .dark {setNightMode(true);return}
        setNightMode(false)
        theme=next
        originalStyleName=nil
    }
    public var backgroundOpacity:Double{min(1,max(0,(backgroundAlpha ?? 1).isFinite ? (backgroundAlpha ?? 1):1))}
    public var layout:OriginalReaderLayout{
        get{if let originalLayout{return originalLayout.validated};var value=OriginalReaderLayout();value.top=margin;value.bottom=margin;value.left=margin;value.right=margin;return value.validated}
        set{originalLayout=newValue.validated}
    }
    public var controls:ReaderInteraction{
        get{(interaction ?? ReaderInteraction()).validated}
        set{interaction=newValue.validated}
    }
    public init(){}
    public var validated:ReadingPreferences {
        var value=self
        if theme != .dark || dayPaper?.theme == .dark {
            value.dayPaper=nil
        }else if let paper=dayPaper {
            let asset=paper.asset.flatMap{key in OriginalReaderStyle.backgrounds.contains(where:{$0.asset==key}) ? key:nil}
            value.dayPaper=DayPaper(theme:paper.theme,asset:asset,alpha:paper.alpha.map{clamp($0,0...1,1)},style:paper.style)
        }
        func clamp(_ n:Double,_ range:ClosedRange<Double>,_ fallback:Double)->Double{n.isFinite ? min(range.upperBound,max(range.lowerBound,n)):fallback}
        value.fontSize=clamp(fontSize,12...40,20)
        value.lineSpacing=clamp(lineSpacing,0...40,8)
        value.paragraphSpacing=clamp(paragraphSpacing,0...40,4)
        value.margin=clamp(margin,8...40,16)
        if let interaction{value.interaction=interaction.validated}
        if let originalLayout{value.originalLayout=originalLayout.validated}
        if let backgroundAsset,!OriginalReaderStyle.backgrounds.contains(where:{$0.asset==backgroundAsset}){value.backgroundAsset=nil}
        if let originalNightBackground,Self.rgb(originalNightBackground)==nil{value.originalNightBackground=nil}
        if let originalNightForeground,Self.rgb(originalNightForeground)==nil{value.originalNightForeground=nil}
        if backgroundAlpha != nil{value.backgroundAlpha=backgroundOpacity}
        if let name=systemFontName,name.isEmpty || name.utf8.count>128 || name.contains("\0"){value.systemFontName=nil}
        if Self.rgb(customBackground)==nil{value.customBackground="F7F2E5"}
        if Self.rgb(customForeground)==nil{value.customForeground="38352E"}
        return value
    }
    public static var whiteIndented:Self{
        var v=Self();v.theme = .paper;v.fontSize=21.9;v.lineSpacing=15;v.paragraphSpacing=25
        v.layout.letterSpacing=0.2;v.layout.indent=2;v.layout.justify=true
        v.layout.left=27;v.layout.right=27;v.layout.top=18;v.layout.bottom=11
        v.layout.header=[.chapter,.none,.timeBattery];v.layout.footer=[.page,.book,.progress]
        v.layout.headerTop=2;v.layout.footerBottom=10;v.layout.tipSize=12
        v.layout.animation = .slide;return v.validated
    }
    public static func decode(_ data:Data)->ReadingPreferences {
        guard data.count<=8192,let value=try? JSONDecoder().decode(Self.self,from:data) else{return data.isEmpty ? .whiteIndented:Self()}
        return value.validated
    }
    public static func rgb(_ raw:String)->CGColor?{
        let text=raw.hasPrefix("#") ? String(raw.dropFirst()):raw
        guard text.utf8.count==6,text.utf8.allSatisfy({(48...57).contains($0)||(65...70).contains($0)||(97...102).contains($0)}),let n=UInt32(text,radix:16) else{return nil}
        return CGColor(red:CGFloat((n>>16)&255)/255,green:CGFloat((n>>8)&255)/255,blue:CGFloat(n&255)/255,alpha:1)
    }
    public func palette(dark:Bool)->(background:CGColor,foreground:CGColor){
        let pair:(String,String)
        switch theme{
        case .system:pair=dark ? ("171717","EDEDED"):("FFFFFF","202020")
        case .paper:pair=("FFFFFF","202020")
        case .sepia:pair=("F7F2E5","38352E")
        case .green:pair=("E1EDDF","283D2A")
        case .dark:pair=("171717","EDEDED")
        case .custom:pair=dark && originalStyleName != nil ? (validated.originalNightBackground ?? validated.customBackground,validated.originalNightForeground ?? validated.customForeground):(validated.customBackground,validated.customForeground)
        }
        return (Self.rgb(pair.0)!,Self.rgb(pair.1)!)
    }
}
