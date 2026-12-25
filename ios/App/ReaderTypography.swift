// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UIKit
import TypographyCore

@MainActor enum ReaderTypography {
    static func attributed(_ body:String,preferences prefs:ReadingPreferences,color:CGColor)->NSAttributedString{
        let layout=prefs.layout
        return Paginator.attributed(body,fontName:UIFont(name:prefs.resolvedFontName,size:CGFloat(prefs.fontSize)) == nil ? prefs.font.postScriptName:prefs.resolvedFontName,fontSize:CGFloat(prefs.fontSize),lineSpacing:CGFloat(prefs.lineSpacing),paragraphSpacing:CGFloat(prefs.paragraphSpacing),color:color,letterSpacing:CGFloat(layout.letterSpacing),indent:CGFloat(layout.indent),justify:layout.justify,underline:layout.underline)
    }
}

/// The layout preview and the live page share the same six fields and insets.
@MainActor struct ReaderTipBar:View {
    let header:Bool
    let layout:OriginalReaderLayout
    let ink:CGColor
    let bookTitle:String
    let chapterTitle:String
    let page:Int
    let pageCount:Int
    let position:Int
    let chapterCount:Int
    private func tip(_ item:OriginalTipContent)->String{
        switch item{
        case .none:return ""
        case .book:return bookTitle
        case .chapter:return chapterTitle
        case .page:return "\(page+1) / \(pageCount)"
        case .pageNumber:return String(page+1)
        case .battery,.batteryPercentage,.timeBattery,.timeBatteryPercentage:
            let device=UIDevice.current
            let previous=device.isBatteryMonitoringEnabled
            device.isBatteryMonitoringEnabled=true
            let level=device.batteryLevel
            device.isBatteryMonitoringEnabled=previous
            let percentage=level>=0 ? String(format:"%.0f%%",level*100):"—"
            let time=Date().formatted(date:.omitted,time:.shortened)
            return (item == .timeBattery || item == .timeBatteryPercentage) ? time+" "+percentage:percentage
        case .chapterProgress:
            return String(format:"%.1f%%",100*Double(page+1)/Double(max(1,pageCount)))
        case .progress,.progressInteger:
            let fraction=Double(position)+Double(page+1)/Double(max(1,pageCount))
            return String(format:item == .progressInteger ? "%.0f%%":"%.1f%%",100*fraction/Double(max(1,chapterCount)))
        case .time:return Date().formatted(date:.omitted,time:.shortened)
        }
    }
    var body:some View{
        let values=header ? layout.header:layout.footer
        let color=layout.tipColor.flatMap{ReadingPreferences.rgb($0)}.map{Color(cgColor:$0)} ?? Color(cgColor:ink).opacity(0.65)
        let divider=layout.dividerColor.flatMap{ReadingPreferences.rgb($0)}.map{Color(cgColor:$0)} ?? color
        return VStack(spacing:3){
            if !header && layout.footerLine{Rectangle().fill(divider).frame(height:0.5)}
            TimelineView(.periodic(from:.now,by:60)){_ in HStack(spacing:4){
                Text(tip(values[0])).frame(maxWidth:.infinity,alignment:.leading)
                if values[1] != .none{Text(tip(values[1])).frame(maxWidth:.infinity,alignment:.center)}
                Text(tip(values[2])).frame(maxWidth:.infinity,alignment:.trailing)
            }.font(.system(size:CGFloat(layout.tipSize))).lineLimit(1).minimumScaleFactor(0.8).truncationMode(.tail).foregroundStyle(color)}
            if header && layout.headerLine{Rectangle().fill(divider).frame(height:0.5)}
        }.padding(EdgeInsets(top:CGFloat(header ? layout.headerTop:layout.footerTop),leading:CGFloat(header ? layout.headerLeft:layout.footerLeft),bottom:CGFloat(header ? layout.headerBottom:layout.footerBottom),trailing:CGFloat(header ? layout.headerRight:layout.footerRight)))
    }
}
