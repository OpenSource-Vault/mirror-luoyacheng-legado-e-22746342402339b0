// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UIKit
import TypographyCore

extension OriginalPageAnimation {
    var usesPageEffect:Bool { [.circularRipple,.linearRipple,.shatter,.fade].contains(self) }
    var symbol:String {
        switch self {
        case .simulation:return "book.pages"
        case .cover:return "square.stack"
        case .slide:return "arrow.left.arrow.right"
        case .scroll:return "arrow.up.arrow.down"
        case .none:return "doc.text"
        case .circularRipple:return "water.waves"
        case .linearRipple:return "waveform.path"
        case .shatter:return "square.grid.3x3"
        case .fade:return "circle.lefthalf.filled"
        }
    }
}

/// The page index is committed by the reader once. This view only animates two
/// immutable rendered pages; it never changes pagination, text or saved state.
@MainActor struct ReaderPageTurnSurface:UIViewRepresentable {
    let text:NSAttributedString
    let span:PageSpan
    let page:Int
    let revision:UUID
    let effect:OriginalPageAnimation
    let forward:Bool
    let duration:Double
    let reduceMotion:Bool
    let background:UIColor
    let asset:String?
    let backgroundOpacity:Double
    let onSelect:(CGPoint)->Void
    var onDrag:((CGPoint)->Void)?=nil
    var selecting=false
    @Environment(\.scenePhase) private var scenePhase

    func makeUIView(context:Context)->ReaderEffectPageView { ReaderEffectPageView() }
    func updateUIView(_ view:ReaderEffectPageView,context:Context){
        view.onSelect=onSelect;view.onDrag=onDrag
        view.selecting=selecting
        view.update(text:text,span:span,page:page,revision:revision,effect:effect,forward:forward,
                    duration:duration,reduceMotion:reduceMotion || scenePhase != .active,background:background,
                    asset:asset,opacity:backgroundOpacity)
    }
    static func dismantleUIView(_ view:ReaderEffectPageView,coordinator:()){
        view.stopAnimation();view.onSelect=nil;view.onDrag=nil
    }
}

@MainActor final class ReaderEffectPageView:UIView {
    var onSelect:((CGPoint)->Void)?
    var onDrag:((CGPoint)->Void)?
    var selecting=false {
        didSet{
            if selecting != oldValue {isAccessibilityElement = !selecting;setNeedsDisplay()}
        }
    }
    private var text:NSAttributedString?
    private var span:PageSpan?
    private var revision:UUID?
    private var page:Int?
    private var paper:UIColor = .systemBackground
    private var asset:String?
    private var paperOpacity:Double=1
    private var effect:OriginalPageAnimation = .none
    private var forward=true
    private var duration=0.3
    private var renderedSize:CGSize = .zero
    private var current:UIImage?
    private var previous:UIImage?
    private var progress:CGFloat=1
    private var started:CFTimeInterval=0
    private var link:CADisplayLink?
    #if DEBUG && targetEnvironment(simulator)
    private var drewTransition=false
    #endif
    private lazy var clock=FrameClock(owner:self)

    override init(frame:CGRect){
        super.init(frame:frame)
        backgroundColor = .clear;isOpaque=false;contentMode = .redraw
        isAccessibilityElement=true;accessibilityIdentifier="reader.page"
        let press=UILongPressGestureRecognizer(target:self,action:#selector(selectText(_:)))
        press.minimumPressDuration=0.45
        addGestureRecognizer(press)
    }
    required init?(coder:NSCoder){fatalError("init(coder:) has not been implemented")}
    @objc private func selectText(_ recognizer:UILongPressGestureRecognizer){
        if recognizer.state == .began {stopAnimation();onSelect?(recognizer.location(in:self))}
        if recognizer.state == .changed || recognizer.state == .ended {onDrag?(recognizer.location(in:self))}
    }
    func update(text:NSAttributedString,span:PageSpan,page:Int,revision:UUID,effect:OriginalPageAnimation,
                forward:Bool,duration:Double,reduceMotion:Bool,background:UIColor,asset:String?,opacity:Double){
        if reduceMotion,link != nil{stopAnimation()}
        let changed=self.page != page || self.revision != revision || self.effect != effect
        let canAnimate=changed && self.page != page && self.effect==effect && self.revision==revision && self.page != nil && !reduceMotion && effect != .none && effect != .scroll && effect != .simulation
        self.text=text;self.span=span;self.effect=effect;self.forward=forward
        self.duration=max(0.1,min(0.65,duration));paper=background;self.asset=asset;paperOpacity=opacity
        accessibilityLabel=(text.string as NSString).substring(with:span.range)
        guard changed else{return}
        #if DEBUG && targetEnvironment(simulator)
        drewTransition=false
        accessibilityValue=nil
        #endif
        stopAnimation()
        let old=current
        self.page=page;self.revision=revision
        current=renderPage();renderedSize=bounds.size
        if canAnimate,let old,current != nil,bounds.width>0,bounds.height>0{
            previous=old;progress=0;started=CACurrentMediaTime()
            let timer=CADisplayLink(target:clock,selector:#selector(FrameClock.tick(_:)))
            timer.preferredFrameRateRange=CAFrameRateRange(minimum:30,maximum:60,preferred:60)
            link=timer;timer.add(to:.main,forMode:.common)
        }
        setNeedsDisplay()
    }
    override func layoutSubviews(){
        super.layoutSubviews()
        guard bounds.size != renderedSize,bounds.width>0,bounds.height>0 else{return}
        stopAnimation();renderedSize=bounds.size;current=renderPage();setNeedsDisplay()
    }
    override func didMoveToWindow(){super.didMoveToWindow();if window==nil{stopAnimation()}}
    func stopAnimation(){link?.invalidate();link=nil;previous=nil;progress=1;setNeedsDisplay()}
    fileprivate func advance(_ timer:CADisplayLink){
        progress=max(0,min(1,CGFloat((timer.timestamp-started)/duration)))
        if progress>=1{
            #if DEBUG && targetEnvironment(simulator)
            // Confirm at least one blended frame actually reached draw(_:).
            if drewTransition,ProcessInfo.processInfo.environment["READER_UI_TEST_EFFECT"] != nil {
                accessibilityValue=effect.rawValue+(forward ? ".forward":".backward")
            }
            #endif
            stopAnimation()
        }else{setNeedsDisplay()}
    }
    private func renderPage()->UIImage?{
        guard bounds.width>0,bounds.height>0,let text,let span else{return nil}
        let format=UIGraphicsImageRendererFormat();format.opaque=true
        format.scale=min(2,traitCollection.displayScale)
        return UIGraphicsImageRenderer(size:bounds.size,format:format).image{renderer in
            paper.setFill();renderer.fill(CGRect(origin:.zero,size:bounds.size))
            if let asset,let image=UIImage(named:asset){
                let scale=max(bounds.width/image.size.width,bounds.height/image.size.height)
                let size=CGSize(width:image.size.width*scale,height:image.size.height*scale)
                image.draw(in:CGRect(x:(bounds.width-size.width)/2,y:(bounds.height-size.height)/2,width:size.width,height:size.height),blendMode:.normal,alpha:paperOpacity)
            }
            let context=renderer.cgContext
            context.textMatrix = .identity
            context.translateBy(x:0,y:bounds.height);context.scaleBy(x:1,y:-1)
            Paginator.draw(text,span:span,in:context,size:bounds.size)
        }
    }
    override func draw(_ rect:CGRect){
        guard !selecting,let context=UIGraphicsGetCurrentContext(),let current else{return}
        guard let previous,progress<1 else{current.draw(in:bounds);return}
        let p=progress*progress*(3-2*progress)
        switch effect {
        case .slide,.cover:
            let sign:CGFloat=forward ? 1:-1
            if effect == .slide{previous.draw(in:bounds.offsetBy(dx:-sign*bounds.width*p,dy:0))}
            else{previous.draw(in:bounds)}
            current.draw(in:bounds.offsetBy(dx:sign*bounds.width*(1-p),dy:0))
        case .fade:
            previous.draw(in:bounds);current.draw(in:bounds,blendMode:.normal,alpha:p)
        case .shatter:
            drawShatter(context,old:previous,next:current,progress:p)
        case .circularRipple,.linearRipple:
            previous.draw(in:bounds)
            let wave=effect == .circularRipple ? circularWave(p):linearWave(p)
            context.saveGState();context.addPath(wave);context.clip();current.draw(in:bounds);context.restoreGState()
            // A moving, fading wave crest accompanies the reveal boundary.
            context.saveGState();context.addPath(wave)
            context.setStrokeColor(UIColor.white.withAlphaComponent(0.24*sin(.pi*p)).cgColor)
            context.setLineWidth(4);context.strokePath();context.restoreGState()
        default:current.draw(in:bounds)
        }
        #if DEBUG && targetEnvironment(simulator)
        if p>0 && p<1 {drewTransition=true}
        #endif
    }
    private func circularWave(_ p:CGFloat)->CGPath{
        let center=CGPoint(x:bounds.midX,y:bounds.midY)
        let maximum=hypot(bounds.width,bounds.height)/2+18
        let radius=maximum*p
        let amplitude=7*sin(.pi*p)
        let path=CGMutablePath()
        for index in 0...120{
            let angle=CGFloat(index)/120*2*CGFloat.pi
            let r=max(0,radius+sin(angle*7-p*14)*amplitude)
            let point=CGPoint(x:center.x+cos(angle)*r,y:center.y+sin(angle)*r)
            if index==0{path.move(to:point)}else{path.addLine(to:point)}
        }
        path.closeSubpath();return path
    }
    private func linearWave(_ p:CGFloat)->CGPath{
        let edge=(bounds.width+50)*p-25
        let amplitude=18*sin(.pi*p)
        let path=CGMutablePath()
        func x(_ value:CGFloat)->CGFloat{forward ? value:bounds.width-value}
        path.move(to:CGPoint(x:x(-1),y:-1))
        for index in 0...80{
            let y=CGFloat(index)/80*bounds.height
            let value=edge+sin(y/55-p*12)*amplitude
            path.addLine(to:CGPoint(x:x(value),y:y))
        }
        path.addLine(to:CGPoint(x:x(-1),y:bounds.height+1));path.closeSubpath();return path
    }
    private func drawShatter(_ context:CGContext,old:UIImage,next:UIImage,progress:CGFloat){
        next.draw(in:bounds)
        let columns=6,rows=9
        let width=bounds.width/CGFloat(columns),height=bounds.height/CGFloat(rows)
        for row in 0..<rows{for column in 0..<columns{
            let tile=CGRect(x:CGFloat(column)*width,y:CGFloat(row)*height,width:width+0.5,height:height+0.5)
            let seed=CGFloat(row*columns+column+1)
            let direction:CGFloat=forward ? 1:-1
            let dx=(tile.midX-bounds.midX)*progress*0.7+sin(seed*2.1)*bounds.width*progress*0.18
            let dy=(tile.midY-bounds.midY)*progress*0.4+bounds.height*progress*progress*0.55
            context.saveGState()
            context.setAlpha(max(0,1-progress*1.2))
            context.translateBy(x:tile.midX+dx*direction,y:tile.midY+dy)
            context.rotate(by:sin(seed)*progress*0.6*direction)
            context.translateBy(x:-tile.midX,y:-tile.midY)
            context.clip(to:tile);old.draw(in:bounds);context.restoreGState()
        }}
    }
    /// CADisplayLink retains its target; the target only weakly owns the view.
    @MainActor private final class FrameClock:NSObject{
        weak var owner:ReaderEffectPageView?
        init(owner:ReaderEffectPageView){self.owner=owner}
        @objc func tick(_ link:CADisplayLink){guard let owner else{link.invalidate();return};owner.advance(link)}
    }
}
