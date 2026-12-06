// SPDX-License-Identifier: GPL-3.0-only
// Original defaults: CCSSNE/legado aa8819f, assets/defaultData/readConfig.json.
import Foundation

public struct OriginalReaderStyle:Identifiable,Sendable{
    public let name:String
    public let background:String
    public let foreground:String
    public let nightBackground:String
    public let nightForeground:String
    public var id:String{name}
    public static let defaults:[Self]=[
        .init(name:"微信读书",background:"C0EDC6",foreground:"0B0B0B",nightBackground:"000000",nightForeground:"ADADAD"),
        .init(name:"预设1",background:"FFFFFF",foreground:"000000",nightBackground:"000000",nightForeground:"FFFFFF"),
        .init(name:"预设2",background:"DDC090",foreground:"3E3422",nightBackground:"3C3F43",nightForeground:"DCDFE1"),
        .init(name:"预设3",background:"C2D8AA",foreground:"596C44",nightBackground:"3C3F43",nightForeground:"88C16F"),
        .init(name:"预设4",background:"DBB8E2",foreground:"68516C",nightBackground:"3C3F43",nightForeground:"F6AEAE"),
        .init(name:"预设5",background:"ABCEE0",foreground:"3D4C54",nightBackground:"3C3F43",nightForeground:"90BFF5")
    ]
    public struct Background:Identifiable,Sendable{
        public let name:String
        public let asset:String
        public var id:String{asset}
    }
    public static let backgrounds:[Background]=[
        .init(name:"午后沙滩",asset:"original_read_bg_0"),
        .init(name:"宁静夜色",asset:"original_read_bg_1"),
        .init(name:"山水墨影",asset:"original_read_bg_2"),
        .init(name:"山水画",asset:"original_read_bg_3"),
        .init(name:"护眼漫绿",asset:"original_read_bg_4"),
        .init(name:"新羊皮纸",asset:"original_read_bg_5"),
        .init(name:"明媚倾城",asset:"original_read_bg_6"),
        .init(name:"深宫魅影",asset:"original_read_bg_7"),
        .init(name:"清新时光",asset:"original_read_bg_8"),
        .init(name:"羊皮纸1",asset:"original_read_bg_9"),
        .init(name:"羊皮纸2",asset:"original_read_bg_10"),
        .init(name:"羊皮纸3",asset:"original_read_bg_11"),
        .init(name:"羊皮纸4",asset:"original_read_bg_12"),
        .init(name:"边彩画布",asset:"original_read_bg_13")
    ]
    public func applying(to original:ReadingPreferences,shareLayout:Bool=true)->ReadingPreferences{
        var value=original
        value.theme = .custom;value.originalStyleName=name;value.customBackground=background;value.customForeground=foreground
        value.originalNightBackground=nightBackground;value.originalNightForeground=nightForeground;value.backgroundAsset=nil
        if !shareLayout,name=="微信读书"{
            value.fontSize=24;value.lineSpacing=10;value.paragraphSpacing=6
            var layout=value.layout;layout.indent=2;layout.top=5;layout.bottom=4;layout.left=22;layout.right=22
            layout.headerTop=10;layout.headerLeft=19;layout.headerRight=16
            layout.footerBottom=10;layout.footerLeft=13;layout.footerRight=17
            layout.headerLine=true;layout.footerLine=true;layout.header=[.book,.none,.chapter];layout.footer=[.progress,.none,.page]
            value.layout=layout
        }
        return value.validated
    }
}
public struct OriginalAppTheme:Identifiable,Equatable,Sendable{
    public let name:String
    public let night:Bool
    public let primary:String
    public let accent:String
    public let background:String
    public let bottom:String
    public let transparentNavBar:Bool?
    public let backgroundImgPath:String?
    public let backgroundImgBlur:Int?
    public let backgroundJPEG:Data?
    public var id:String{(night ? "night:":"day:")+name}
    public init(name:String,night:Bool,primary:String,accent:String,background:String,bottom:String,transparentNavBar:Bool?=nil,backgroundImgPath:String?=nil,backgroundImgBlur:Int?=nil,backgroundJPEG:Data?=nil){self.name=name;self.night=night;self.primary=primary;self.accent=accent;self.background=background;self.bottom=bottom;self.transparentNavBar=transparentNavBar;self.backgroundImgPath=backgroundImgPath;self.backgroundImgBlur=backgroundImgBlur;self.backgroundJPEG=backgroundJPEG}
    public func renamed(_ name:String)->Self{.init(name:name,night:night,primary:primary,accent:accent,background:background,bottom:bottom,transparentNavBar:transparentNavBar,backgroundImgPath:backgroundImgPath,backgroundImgBlur:backgroundImgBlur,backgroundJPEG:backgroundJPEG)}
    public static let defaults:[Self]=[
        .init(name:"默认",night:false,primary:"795548",accent:"E53935",background:"F5F5F5",bottom:"EEEEEE"),
        .init(name:"典雅蓝",night:false,primary:"03A9F4",accent:"AD1457",background:"F5F5F5",bottom:"EEEEEE"),
        .init(name:"黑白",night:true,primary:"303030",accent:"E0E0E0",background:"424242",bottom:"424242"),
        .init(name:"A屏黑",night:true,primary:"000000",accent:"FFFFFF",background:"000000",bottom:"000000")
    ]
}
