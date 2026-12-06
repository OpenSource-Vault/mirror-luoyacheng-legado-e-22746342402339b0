// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CoreText
import CoreGraphics

public struct PageSpan:Equatable,Sendable {
    public let location:Int
    public let length:Int
    public var range:NSRange{NSRange(location:location,length:length)}
}
public enum PaginationError:Error {case invalidSize,limit,noProgress}
/// Core Text is used for both measurement and drawing. Positions are UTF-16,
/// independent of page size. No arbitrary substring splitting inside graphemes.
public enum Paginator {
    public static func attributed(_ text:String,fontName:String="PingFangSC-Regular",fontSize:CGFloat=20,lineSpacing:CGFloat=8,paragraphSpacing:CGFloat=0,color:CGColor=CGColor(gray:0,alpha:1),letterSpacing:CGFloat=0,indent:CGFloat=0,justify:Bool=false,underline:Bool=false)->NSAttributedString{
        let font=CTFontCreateWithName(fontName as CFString,max(12,min(40,fontSize)),nil)
        var spacing=max(0,min(40,lineSpacing))
        var paragraph=max(0,min(40,paragraphSpacing))
        var firstIndent=max(0,min(4,indent))*max(12,min(40,fontSize))
        var alignment:CTTextAlignment=justify ? .justified:.natural
        let style=withUnsafePointer(to:&spacing){line in
            withUnsafePointer(to:&paragraph){para in
                withUnsafePointer(to:&firstIndent){first in
                    withUnsafePointer(to:&alignment){align in
                        var settings=[
                            CTParagraphStyleSetting(spec:.lineSpacingAdjustment,valueSize:MemoryLayout<CGFloat>.size,value:line),
                            CTParagraphStyleSetting(spec:.paragraphSpacing,valueSize:MemoryLayout<CGFloat>.size,value:para),
                            CTParagraphStyleSetting(spec:.firstLineHeadIndent,valueSize:MemoryLayout<CGFloat>.size,value:first),
                            CTParagraphStyleSetting(spec:.alignment,valueSize:MemoryLayout<CTTextAlignment>.size,value:align)
                        ]
                        return CTParagraphStyleCreate(&settings,settings.count)
                    }
                }
            }
        }
        var attributes:[NSAttributedString.Key:Any]=[
            NSAttributedString.Key(kCTFontAttributeName as String):font,
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String):style,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String):color,
            NSAttributedString.Key(kCTKernAttributeName as String):max(-1,min(12,letterSpacing))
        ]
        if underline{attributes[NSAttributedString.Key(kCTUnderlineStyleAttributeName as String)]=CTUnderlineStyle.single.rawValue}
        return NSAttributedString(string:text,attributes:attributes)
    }
    public static func pages(_ text:NSAttributedString,size:CGSize)throws->[PageSpan]{
        guard size.width.isFinite,size.height.isFinite,size.width>=64,size.height>=64,size.width<=4096,size.height<=4096 else{throw PaginationError.invalidSize}
        guard text.length<=512*1024 else{throw PaginationError.limit}
        if text.length==0{return []}
        let setter=CTFramesetterCreateWithAttributedString(text)
        let path=CGPath(rect:CGRect(origin:.zero,size:size),transform:nil)
        let original=text.string as NSString
        var offset=0,result:[PageSpan]=[]
        while offset<text.length{
            try Task.checkCancellation()
            let frame=CTFramesetterCreateFrame(setter,CFRange(location:offset,length:0),path,nil)
            let visible=CTFrameGetVisibleStringRange(frame)
            guard visible.location==offset,visible.length>0 else{throw PaginationError.noProgress}
            var end=min(text.length,offset+visible.length)
            if end<text.length {
                let cluster=original.rangeOfComposedCharacterSequence(at:end)
                if cluster.location<end{end=cluster.location}
            }
            guard end>offset else{throw PaginationError.noProgress}
            result.append(PageSpan(location:offset,length:end-offset))
            guard result.count<=10000 else{throw PaginationError.limit}
            offset=end
        }
        return result
    }
    public static func pageIndex(for offset:Int,in pages:[PageSpan])->Int {
        guard !pages.isEmpty else{return 0}
        return pages.lastIndex(where:{$0.location<=max(0,offset)}) ?? 0
    }
    public static func draw(_ text:NSAttributedString,span:PageSpan,in context:CGContext,size:CGSize){
        guard span.location>=0,span.length>0,span.location<=text.length,span.length<=text.length-span.location else{return}
        let setter=CTFramesetterCreateWithAttributedString(text)
        let path=CGPath(rect:CGRect(origin:.zero,size:size),transform:nil)
        let frame=CTFramesetterCreateFrame(setter,CFRange(location:span.location,length:span.length),path,nil)
        CTFrameDraw(frame,context)
    }
}
