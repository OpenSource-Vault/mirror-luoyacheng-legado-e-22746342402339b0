// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CoreGraphics

public enum OriginalStyleExchange{
    public enum Failure:Error,LocalizedError{case invalid,limit,unsupportedBackground
        public var errorDescription:String?{switch self{case .invalid:return "阅读样式格式错误";case .limit:return "样式数量或文件过大";case .unsupportedBackground:return "样式包含 Android 外部图片路径，请先改用内置背景或颜色"}}
    }
    public struct Style:Codable,Identifiable,Equatable,Sendable{
        public var id:String{name}
        public var name:String
        public var bgStr:String?
        public var bgStrNight:String?
        public var textColor:String?
        public var textColorNight:String?
        public var bgType:Int?
        public var bgTypeNight:Int?
        public var bgAlpha:Int?
        public var textBold:Int?
        public var textSize:Double?
        public var letterSpacing:Double?
        public var lineSpacingExtra:Double?
        public var paragraphSpacing:Double?
        public var paragraphIndent:String?
        public var underline:Bool?
        public var pageAnim:Int?
        public var paddingTop:Double?
        public var paddingBottom:Double?
        public var paddingLeft:Double?
        public var paddingRight:Double?
        public var headerPaddingTop:Double?
        public var headerPaddingBottom:Double?
        public var headerPaddingLeft:Double?
        public var headerPaddingRight:Double?
        public var footerPaddingTop:Double?
        public var footerPaddingBottom:Double?
        public var footerPaddingLeft:Double?
        public var footerPaddingRight:Double?
        public var showHeaderLine:Bool?
        public var showFooterLine:Bool?
        public var headerMode:Int?
        public var footerMode:Int?
        // Android knows only codes 0...11. Export page count as a compatible
        // fallback and preserve iOS-only fields separately for a round trip.
        public var iosChapterProgressSlots:[Int]?
        public var iosPageEffect:OriginalPageAnimation?
        public var tipHeaderLeft:Int?
        public var tipHeaderMiddle:Int?
        public var tipHeaderRight:Int?
        public var tipFooterLeft:Int?
        public var tipFooterMiddle:Int?
        public var tipFooterRight:Int?
        public var tipColor:Int?
        public var tipDividerColor:Int?
        public init(name:String){self.name=name}
        private static let animations:[OriginalPageAnimation]=[.cover,.slide,.simulation,.scroll,.none]
        private static let tips:[Int:OriginalTipContent]=[0:.none,1:.chapter,2:.time,3:.battery,4:.pageNumber,5:.progress,6:.page,7:.book,8:.timeBattery,9:.timeBatteryPercentage,10:.batteryPercentage,11:.progressInteger]
        private static func code(_ value:OriginalTipContent)->Int{switch value{case .none:return 0;case .chapter:return 1;case .time:return 2;case .battery:return 3;case .pageNumber:return 4;case .progress:return 5;case .page,.chapterProgress:return 6;case .book:return 7;case .timeBattery:return 8;case .timeBatteryPercentage:return 9;case .batteryPercentage:return 10;case .progressInteger:return 11}}
        private static func color(_ value:String?)throws->String?{
            guard let value else{return nil};let raw=value.hasPrefix("#") ? String(value.dropFirst()):value
            let rgb=raw.count==8 ? String(raw.suffix(6)):raw
            guard ReadingPreferences.rgb(rgb) != nil else{throw Failure.invalid};return rgb.uppercased()
        }
        private static func numberColor(_ value:Int?)->String?{
            guard let value,value != 0,(-2147483648...4294967295).contains(value) else{return nil}
            return String(format:"%06X",UInt32(truncatingIfNeeded:value)&0xffffff)
        }
        private static func colorNumber(_ value:String?)->Int?{
            guard let value,let n=UInt32(value.trimmingCharacters(in:CharacterSet(charactersIn:"#")),radix:16),n<=0xffffff else{return nil}
            return Int(Int32(bitPattern:n|0xff000000))
        }
        public static func capture(_ prefs:ReadingPreferences,name:String)throws->Self{
            var value=Self(name:name.trimmingCharacters(in:.whitespacesAndNewlines)),layout=prefs.layout
            guard !value.name.isEmpty,value.name.utf8.count<=128 else{throw Failure.invalid}
            let day=prefs.palette(dark:false),night=prefs.palette(dark:true)
            func hex(_ color:CoreGraphics.CGColor)->String{
                let c=color.components ?? [0,0,0,1]
                guard c.count>=3 else{return "000000"}
                return String(format:"#%02X%02X%02X",Int(c[0]*255+0.5),Int(c[1]*255+0.5),Int(c[2]*255+0.5))
            }
            value.bgStr=hex(day.background);value.bgStrNight=hex(night.background);value.textColor=hex(day.foreground);value.textColorNight=hex(night.foreground)
            value.bgType=0;value.bgTypeNight=0
            if let asset=prefs.backgroundAsset,let bg=OriginalReaderStyle.backgrounds.first(where:{$0.asset==asset}){value.bgType=1;value.bgStr=bg.name+".jpg"}
            value.bgAlpha=Int(prefs.backgroundOpacity*100)
            value.textBold=prefs.font == .bold ? 1:0;value.textSize=prefs.fontSize;value.letterSpacing=layout.letterSpacing
            value.lineSpacingExtra=prefs.lineSpacing;value.paragraphSpacing=prefs.paragraphSpacing;value.paragraphIndent=String(repeating:"　",count:Int(layout.indent));value.underline=layout.underline
            value.pageAnim=animations.firstIndex(of:layout.animation)
            if value.pageAnim==nil{value.iosPageEffect=layout.animation;value.pageAnim=1}
            let slots=(layout.header+layout.footer).enumerated().compactMap{$0.element == .chapterProgress ? $0.offset:nil}
            if !slots.isEmpty{value.iosChapterProgressSlots=slots}
            value.paddingTop=layout.top;value.paddingBottom=layout.bottom;value.paddingLeft=layout.left;value.paddingRight=layout.right
            value.headerPaddingTop=layout.headerTop;value.headerPaddingBottom=layout.headerBottom;value.headerPaddingLeft=layout.headerLeft;value.headerPaddingRight=layout.headerRight
            value.footerPaddingTop=layout.footerTop;value.footerPaddingBottom=layout.footerBottom;value.footerPaddingLeft=layout.footerLeft;value.footerPaddingRight=layout.footerRight
            value.showHeaderLine=layout.headerLine;value.showFooterLine=layout.footerLine;value.headerMode=layout.headerVisible ? 1:2;value.footerMode=layout.footerVisible ? 0:1
            value.tipHeaderLeft=code(layout.header[0]);value.tipHeaderMiddle=code(layout.header[1]);value.tipHeaderRight=code(layout.header[2]);value.tipFooterLeft=code(layout.footer[0]);value.tipFooterMiddle=code(layout.footer[1]);value.tipFooterRight=code(layout.footer[2])
            value.tipColor=colorNumber(layout.tipColor);value.tipDividerColor=colorNumber(layout.dividerColor)
            return value
        }
        public func applying(to prefs:ReadingPreferences,shareLayout:Bool)throws->ReadingPreferences{
            guard !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,name.utf8.count<=128 else{throw Failure.invalid}
            guard (0...1).contains(bgType ?? 0),(bgTypeNight ?? 0)==0 else{throw Failure.unsupportedBackground}
            var v=prefs,l=v.layout
            v.theme = .custom;v.originalStyleName=name;v.backgroundAsset=nil
            if bgType==1{
                guard let bgStr,let bg=OriginalReaderStyle.backgrounds.first(where:{$0.name+".jpg"==bgStr || $0.name==bgStr}) else{throw Failure.unsupportedBackground}
                v.backgroundAsset=bg.asset
            }else if let color=try Self.color(bgStr){v.customBackground=color}
            if let color=try Self.color(bgStrNight){v.originalNightBackground=color}
            if let color=try Self.color(textColor){v.customForeground=color}
            if let color=try Self.color(textColorNight){v.originalNightForeground=color}
            if let bgAlpha{v.backgroundAlpha=Double(bgAlpha)/100}
            if !shareLayout{
                if let textBold{v.font=textBold==1 ? .bold:.sans;v.systemFontName=nil}
                v.fontSize=textSize ?? v.fontSize;v.lineSpacing=lineSpacingExtra ?? v.lineSpacing;v.paragraphSpacing=paragraphSpacing ?? v.paragraphSpacing
                l.letterSpacing=letterSpacing ?? l.letterSpacing;l.underline=underline ?? l.underline
                if let paragraphIndent{l.indent=Double(min(4,paragraphIndent.count))}
                if let pageAnim,Self.animations.indices.contains(pageAnim){l.animation=Self.animations[pageAnim]}
                if pageAnim==1,let iosPageEffect,!Self.animations.contains(iosPageEffect){l.animation=iosPageEffect}
                l.top=paddingTop ?? l.top;l.bottom=paddingBottom ?? l.bottom;l.left=paddingLeft ?? l.left;l.right=paddingRight ?? l.right
                l.headerTop=headerPaddingTop ?? l.headerTop;l.headerBottom=headerPaddingBottom ?? l.headerBottom;l.headerLeft=headerPaddingLeft ?? l.headerLeft;l.headerRight=headerPaddingRight ?? l.headerRight
                l.footerTop=footerPaddingTop ?? l.footerTop;l.footerBottom=footerPaddingBottom ?? l.footerBottom;l.footerLeft=footerPaddingLeft ?? l.footerLeft;l.footerRight=footerPaddingRight ?? l.footerRight
                l.headerLine=showHeaderLine ?? l.headerLine;l.footerLine=showFooterLine ?? l.footerLine
                if let headerMode{l.headerVisible=headerMode != 2};if let footerMode{l.footerVisible=footerMode==0}
                let h=[tipHeaderLeft,tipHeaderMiddle,tipHeaderRight],ft=[tipFooterLeft,tipFooterMiddle,tipFooterRight]
                for i in 0..<3{if let code=h[i],let tip=Self.tips[code]{l.header[i]=tip};if let code=ft[i],let tip=Self.tips[code]{l.footer[i]=tip}}
                if let slots=iosChapterProgressSlots{
                    guard slots.count<=6,slots.allSatisfy({(0..<6).contains($0)}) else{throw Failure.invalid}
                    for index in slots where (h+ft)[index]==6{
                        if index<3{l.header[index] = .chapterProgress}else{l.footer[index-3] = .chapterProgress}
                    }
                }
                l.tipColor=Self.numberColor(tipColor) ?? l.tipColor;l.dividerColor=Self.numberColor(tipDividerColor) ?? l.dividerColor
                v.layout=l
            }
            return v.validated
        }
    }
    public static func decode(_ data:Data)throws->[Style]{
        guard data.count<=256*1024 else{throw Failure.limit}
        let decoder=JSONDecoder()
        let values:[Style]
        if let array=try? decoder.decode([Style].self,from:data){values=array}else{values=[try decoder.decode(Style.self,from:data)]}
        guard !values.isEmpty,values.count<=64,Set(values.map(\.name)).count==values.count else{throw Failure.limit}
        for style in values{_ = try style.applying(to:ReadingPreferences(),shareLayout:false)}
        return values
    }
    public static func encode(_ values:[Style])throws->Data{
        let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]
        let bytes=try encoder.encode(values);_ = try decode(bytes);return bytes
    }
}
