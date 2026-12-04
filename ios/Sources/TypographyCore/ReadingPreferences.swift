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
public struct ReadingPreferences:Codable,Equatable,Sendable {
    public var font:ReaderFont = .sans
    public var theme:ReaderTheme = .system
    public var fontSize:Double=20
    public var lineSpacing:Double=8
    public var paragraphSpacing:Double=4
    public var margin:Double=16
    public var customBackground:String="F7F2E5"
    public var customForeground:String="38352E"
    public init(){}
    public var validated:ReadingPreferences {
        var value=self
        func clamp(_ n:Double,_ range:ClosedRange<Double>,_ fallback:Double)->Double{n.isFinite ? min(range.upperBound,max(range.lowerBound,n)):fallback}
        value.fontSize=clamp(fontSize,12...40,20)
        value.lineSpacing=clamp(lineSpacing,0...24,8)
        value.paragraphSpacing=clamp(paragraphSpacing,0...24,4)
        value.margin=clamp(margin,8...40,16)
        if Self.rgb(customBackground)==nil{value.customBackground="F7F2E5"}
        if Self.rgb(customForeground)==nil{value.customForeground="38352E"}
        return value
    }
    public static func decode(_ data:Data)->ReadingPreferences {
        guard data.count<=8192,let value=try? JSONDecoder().decode(Self.self,from:data) else{return Self()}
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
        case .custom:pair=(validated.customBackground,validated.customForeground)
        }
        return (Self.rgb(pair.0)!,Self.rgb(pair.1)!)
    }
}
