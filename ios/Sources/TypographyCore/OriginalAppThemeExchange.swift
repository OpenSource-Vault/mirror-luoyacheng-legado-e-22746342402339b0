// SPDX-License-Identifier: GPL-3.0-only
// CCSSNE ThemeConfig.Config JSON schema.
import Foundation
import ImageIO
public enum OriginalAppThemeExchange{
    public enum Failure:Error,LocalizedError{case invalid,limit
        public var errorDescription:String?{self == .invalid ? "应用主题格式或颜色无效":"主题数量或文件大小超限"}
    }
    private struct Wire:Codable{
        let themeName:String
        let isNightTheme:Bool
        let primaryColor:String
        let accentColor:String
        let backgroundColor:String
        let bottomBackground:String
        let transparentNavBar:Bool?
        let backgroundImgPath:String?
        let backgroundImgBlur:Int?
        // Optional iOS extension: bounded local JPEG, never a dereferenced Android path.
        let readerIOSBackgroundJPEG:Data?
        init(_ theme:OriginalAppTheme)throws{
            let valid=try OriginalAppThemeExchange.validate(theme)
            themeName=valid.name;isNightTheme=valid.night;primaryColor="#"+valid.primary;accentColor="#"+valid.accent;backgroundColor="#"+valid.background;bottomBackground="#"+valid.bottom;transparentNavBar=valid.transparentNavBar;backgroundImgPath=valid.backgroundImgPath;backgroundImgBlur=valid.backgroundImgBlur;readerIOSBackgroundJPEG=valid.backgroundJPEG
        }
        func theme()throws->OriginalAppTheme{try OriginalAppThemeExchange.validate(.init(name:themeName,night:isNightTheme,primary:primaryColor,accent:accentColor,background:backgroundColor,bottom:bottomBackground,transparentNavBar:transparentNavBar,backgroundImgPath:backgroundImgPath,backgroundImgBlur:backgroundImgBlur,backgroundJPEG:readerIOSBackgroundJPEG))}
    }
    public static func validate(_ theme:OriginalAppTheme)throws->OriginalAppTheme{
        let name=theme.name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !name.isEmpty,name.utf8.count<=128,!name.contains("\0") else{throw Failure.invalid}
        func hex(_ raw:String)throws->String{
            let value=raw.hasPrefix("#") ? String(raw.dropFirst()):raw
            guard ReadingPreferences.rgb(value) != nil else{throw Failure.invalid};return value.uppercased()
        }
        if let path=theme.backgroundImgPath{guard path.utf8.count<=4096,!path.contains("\0") else{throw Failure.invalid}}
        if let blur=theme.backgroundImgBlur{guard (0...100).contains(blur) else{throw Failure.invalid}}
        if let bytes=theme.backgroundJPEG{
            guard bytes.count<=512*1024,bytes.starts(with:[0xff,0xd8]),
                  let source=CGImageSourceCreateWithData(bytes as CFData,nil),
                  let props=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
                  let w=props[kCGImagePropertyPixelWidth] as? Int,let h=props[kCGImagePropertyPixelHeight] as? Int,
                  w>0,h>0,w<=1000,h<=1000 else{throw Failure.invalid}
        }
        return try .init(name:name,night:theme.night,primary:hex(theme.primary),accent:hex(theme.accent),background:hex(theme.background),bottom:hex(theme.bottom),transparentNavBar:theme.transparentNavBar,backgroundImgPath:theme.backgroundImgPath,backgroundImgBlur:theme.backgroundImgBlur,backgroundJPEG:theme.backgroundJPEG)
    }
    public static let maxBytes=8*1024*1024
    public static func decode(_ data:Data)throws->[OriginalAppTheme]{
        guard data.count<=maxBytes else{throw Failure.limit}
        let decoder=JSONDecoder()
        let rows:[Wire]
        if let array=try? decoder.decode([Wire].self,from:data){rows=array}else{rows=[try decoder.decode(Wire.self,from:data)]}
        let values=try rows.map{try $0.theme()}
        guard values.count<=64,Set(values.map(\.id)).count==values.count else{throw Failure.limit}
        return values
    }
    public static func encode(_ values:[OriginalAppTheme])throws->Data{
        guard values.count<=64 else{throw Failure.limit}
        let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
        let bytes=try encoder.encode(values.map{try Wire($0)});_ = try decode(bytes);return bytes
    }
}
