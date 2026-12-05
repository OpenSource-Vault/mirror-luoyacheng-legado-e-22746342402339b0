// SPDX-License-Identifier: GPL-3.0-only
// CCSSNE ThemeConfig.Config JSON schema.
import Foundation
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
        init(_ theme:OriginalAppTheme)throws{
            let valid=try OriginalAppThemeExchange.validate(theme)
            themeName=valid.name;isNightTheme=valid.night;primaryColor="#"+valid.primary;accentColor="#"+valid.accent;backgroundColor="#"+valid.background;bottomBackground="#"+valid.bottom
        }
        func theme()throws->OriginalAppTheme{try OriginalAppThemeExchange.validate(.init(name:themeName,night:isNightTheme,primary:primaryColor,accent:accentColor,background:backgroundColor,bottom:bottomBackground))}
    }
    public static func validate(_ theme:OriginalAppTheme)throws->OriginalAppTheme{
        let name=theme.name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !name.isEmpty,name.utf8.count<=128,!name.contains("\0") else{throw Failure.invalid}
        func hex(_ raw:String)throws->String{
            let value=raw.hasPrefix("#") ? String(raw.dropFirst()):raw
            guard ReadingPreferences.rgb(value) != nil else{throw Failure.invalid};return value.uppercased()
        }
        return try .init(name:name,night:theme.night,primary:hex(theme.primary),accent:hex(theme.accent),background:hex(theme.background),bottom:hex(theme.bottom))
    }
    public static func decode(_ data:Data)throws->[OriginalAppTheme]{
        guard data.count<=128*1024 else{throw Failure.limit}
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
