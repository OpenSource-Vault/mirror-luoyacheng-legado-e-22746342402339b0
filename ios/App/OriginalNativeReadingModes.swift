// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UIKit
import TypographyCore
import SigmaCore

// Native TextKit continuous vertical reading; character offsets remain UTF-16.
@MainActor struct OriginalContinuousReader:UIViewRepresentable{
    let text:NSAttributedString
    let anchor:Int
    let lineOffset:Int?
    let revision:UUID
    let onPosition:(Int,Int?)->Void
    let onBoundary:(Int)->Void
    let onMenu:()->Void
    let onSelect:()->Void
    @Binding var selection:NSRange
    var selecting:Bool
    var allowsSelection:Bool
    func makeCoordinator()->Coordinator{Coordinator(self)}
    func makeUIView(context:Context)->ContinuousTextView{
        let view=ContinuousTextView(usingTextLayoutManager:false)
        view.isEditable=false;view.isSelectable=allowsSelection;view.isScrollEnabled=true
        view.backgroundColor = .clear;view.textContainerInset = .zero;view.textContainer.lineFragmentPadding=0
        view.showsVerticalScrollIndicator=false;view.alwaysBounceVertical=true
        view.contentInsetAdjustmentBehavior = .never;view.delegate=context.coordinator
        let tap=UITapGestureRecognizer(target:context.coordinator,action:#selector(Coordinator.tap(_:)))
        tap.cancelsTouchesInView=false;tap.delegate=context.coordinator;view.addGestureRecognizer(tap)
        let long=UILongPressGestureRecognizer(target:context.coordinator,action:#selector(Coordinator.longPress(_:)))
        long.cancelsTouchesInView=false;long.delegate=context.coordinator;view.addGestureRecognizer(long);tap.require(toFail:long)
        view.onLayout={[weak coordinator=context.coordinator,weak view] in if let view{coordinator?.restore(view)}}
        view.accessibilityIdentifier="reader.scroll"
        #if DEBUG && targetEnvironment(simulator)
        let mode=ProcessInfo.processInfo.environment["READER_UI_TEST_SCROLL"]
        if mode == "1" || mode == "reflow" {
            view.isAccessibilityElement=true
            view.measureOffset=true
            view.measureLine=mode == "reflow"
        }
        #endif
        context.coordinator.view=view
        NotificationCenter.default.addObserver(context.coordinator,selector:#selector(Coordinator.resigning),
                                               name:UIApplication.willResignActiveNotification,object:nil)
        return view
    }

    static func dismantleUIView(_ view:ContinuousTextView,coordinator:Coordinator){
        view.onLayout=nil
        view.delegate=nil
        view.resignFirstResponder()
        coordinator.active=false
        coordinator.stopTracking()
        NotificationCenter.default.removeObserver(coordinator)
    }

    func updateUIView(_ view:ContinuousTextView,context:Context){
        let coordinator=context.coordinator
        coordinator.parent=self
        if view.isSelectable != allowsSelection{view.isSelectable=allowsSelection}
        if coordinator.wasSelecting && !selecting{
            coordinator.updatingSelection=true
            view.selectedRange=NSRange(location:min(max(0,anchor),view.textStorage.length),length:0)
            view.resignFirstResponder()
            coordinator.updatingSelection=false
        }
        coordinator.wasSelecting=selecting
        let changed=coordinator.revision != revision
        let target=Position(anchor:anchor,shift:lineOffset)
        guard changed || coordinator.last != target else{return}
        coordinator.stopTracking()
        coordinator.revision=revision
        coordinator.last=target
        coordinator.pending=target
        if changed {
            coordinator.updatingSelection=true
            let range=view.selectedRange
            view.attributedText=text
            if selecting,let valid=ReaderTextSelection.chapterRange(range,page:NSRange(location:0,length:text.length),text:text.string as NSString){
                view.selectedRange=valid
            }
            coordinator.updatingSelection=false
        }
        view.setNeedsLayout()
    }

    struct Position:Equatable {
        let anchor:Int
        let shift:Int?
    }

    final class ContinuousTextView:UITextView{
        var onLayout:(()->Void)?
        #if DEBUG && targetEnvironment(simulator)
        var measureOffset=false
        var measureLine=false
        // Inspect actual glyph geometry after layout, independently of the
        // requested position. Never send text through test identifiers.
        private func geometryID(y:Int)->String? {
            let manager=layoutManager
            guard textStorage.length>0,manager.numberOfGlyphs>0,
                  let font=textStorage.attribute(.font,at:0,effectiveRange:nil) as? UIFont else { return nil }
            let top=CGPoint(x:0,y:max(0,contentOffset.y))
            let glyph=min(manager.numberOfGlyphs-1,manager.glyphIndex(for:top,in:textContainer))
            var glyphs=NSRange()
            _=manager.lineFragmentRect(forGlyphAt:glyph,effectiveRange:&glyphs)
            let chars=manager.characterRange(forGlyphRange:glyphs,actualGlyphRange:nil)
            let chapter=textStorage.string.contains("白帆靠岸") ? 2:1
            return "reader.reflow.\(chapter).\(y).\(Int((font.pointSize*100).rounded())).\(chars.location).\(NSMaxRange(chars))"
        }
        #endif
        override func layoutSubviews(){
            super.layoutSubviews()
            onLayout?()
            #if DEBUG && targetEnvironment(simulator)
            if measureOffset,let y=Int(exactly:(contentOffset.y*100).rounded()){
                let id=measureLine ? geometryID(y:y) : "reader.scroll.\(y)"
                if let id,accessibilityIdentifier != id { accessibilityIdentifier=id }
            }
            #endif
        }
    }

    @MainActor final class Coordinator:NSObject,UITextViewDelegate,UIGestureRecognizerDelegate{
        var parent:OriginalContinuousReader
        weak var view:UITextView?
        var revision:UUID?
        var pending:Position?
        var last:Position?
        var active=true
        var updatingSelection=false
        var wasSelecting=false
        private var size:CGSize = .zero
        private var containerWidth:CGFloat=0
        private var restoredHeight:CGFloat?
        private var restoring=false
        private var tracking=false
        private var checkpoint:Task<Void,Never>?
        private var dragWord:NSRange?
        private var startedAtTop=false
        private var startedAtBottom=false
        init(_ parent:OriginalContinuousReader){self.parent=parent}
        private func maximum(_ view:UIScrollView)->CGFloat{max(0,view.contentSize.height-view.bounds.height)}

        func restore(_ view:UITextView){
            guard !restoring,view.bounds.width>0,view.bounds.height>0,view.textStorage.length>0 else{return}
            // UIKit can publish the new bounds before TextKit updates the
            // wrapping width or content height. Reuse the original character
            // through those layouts, never the first glyph of an interim line.
            let width=view.textContainer.size.width
            if size != view.bounds.size || containerWidth != width {
                size=view.bounds.size
                containerWidth=width
                stopTracking()
                pending=last
            } else if !tracking,let restoredHeight,abs(restoredHeight-view.contentSize.height)>0.5 {
                pending=last
            }
            guard let target=pending,width>0 else{return}
            restoring=true
            defer{restoring=false}
            let manager=view.layoutManager
            manager.ensureLayout(for:view.textContainer)
            let index=min(max(0,target.anchor),view.textStorage.length-1)
            let glyph=manager.glyphIndexForCharacter(at:index)
            guard glyph<manager.numberOfGlyphs else{return}
            let rect=manager.lineFragmentRect(forGlyphAt:glyph,effectiveRange:nil)
            guard rect.height>0 else{return}
            let maxY=max(maximum(view),manager.usedRect(for:view.textContainer).maxY-view.bounds.height)
            let y=ScrollLineOffset.restored(target.shift,lineY:rect.minY,height:rect.height,maximum:maxY)
            pending=nil
            restoredHeight=view.contentSize.height
            view.setContentOffset(CGPoint(x:0,y:y),animated:false)
        }

        // Use the same TextKit fragment for measurement and restoration. Neither
        // a tap on the overlay nor layout-induced scrolling updates the anchor.
        private func report(){
            guard tracking,!restoring,pending==nil,let view,view.textStorage.length>0 else{return}
            let manager=view.layoutManager
            guard manager.numberOfGlyphs>0 else{return}
            let y=min(maximum(view),max(0,view.contentOffset.y))
            let glyph=min(manager.numberOfGlyphs-1,manager.glyphIndex(for:CGPoint(x:0,y:y),in:view.textContainer))
            var range=NSRange()
            let rect=manager.lineFragmentRect(forGlyphAt:glyph,effectiveRange:&range)
            guard range.length>0 else{return}
            let offset=manager.characterRange(forGlyphRange:range,actualGlyphRange:nil).location
            guard offset<view.textStorage.length else{return}
            let shift=ScrollLineOffset.capture(y:y,lineY:rect.minY,height:rect.height)
            let next=Position(anchor:offset,shift:shift)
            guard last != next else{return}
            last=next
            parent.onPosition(offset,shift)
        }

        func stopTracking(){
            tracking=false
            checkpoint?.cancel()
            checkpoint=nil
        }
        @objc func resigning(){report()}
        func scrollViewDidScroll(_ scrollView:UIScrollView){
            guard tracking,!restoring,checkpoint==nil else{return}
            checkpoint=Task { @MainActor [weak self] in
                do { try await Task.sleep(for:.milliseconds(350)) } catch { return }
                self?.checkpoint=nil
                self?.report()
            }
        }
        func scrollViewWillBeginDragging(_ scrollView:UIScrollView){
            restoredHeight=nil
            tracking=true
            startedAtTop=scrollView.contentOffset.y<=2
            startedAtBottom=scrollView.contentOffset.y>=maximum(scrollView)-2
        }
        func scrollViewDidEndDragging(_ scrollView:UIScrollView,willDecelerate decelerate:Bool){
            guard tracking else{return}
            let movement=scrollView.panGestureRecognizer.translation(in:scrollView).y
            report()
            if parent.selecting{if !decelerate{stopTracking()};return}
            if startedAtTop && movement>50 && scrollView.contentOffset.y<=2{stopTracking();parent.onBoundary(-1);return}
            if startedAtBottom && movement < -50 && scrollView.contentOffset.y>=maximum(scrollView)-2{stopTracking();parent.onBoundary(1);return}
            if !decelerate{stopTracking()}
        }
        func scrollViewDidEndDecelerating(_ scrollView:UIScrollView){report();stopTracking()}
        func scrollViewDidScrollToTop(_ scrollView:UIScrollView){restoredHeight=nil;tracking=true;report();stopTracking()}
        @objc func tap(_ recognizer:UITapGestureRecognizer){
            guard recognizer.state == .ended,!parent.selecting else{return}
            report();parent.onMenu()
        }
        @objc func longPress(_ recognizer:UILongPressGestureRecognizer){
            guard parent.allowsSelection,let textView=recognizer.view as? UITextView else{return}
            let point=recognizer.location(in:textView)
            switch recognizer.state {
            case .began:
                report();stopTracking();parent.onSelect()
                textView.readerSelectWord(near:point)
                dragWord=textView.selectedRange
            case .changed,.ended:
                if let dragWord { textView.readerExtendSelection(from:dragWord,to:point) }
                if recognizer.state == .ended { dragWord=nil }
            default:dragWord=nil
            }
        }
        func gestureRecognizer(_ gestureRecognizer:UIGestureRecognizer,shouldRecognizeSimultaneouslyWith otherGestureRecognizer:UIGestureRecognizer)->Bool{
            gestureRecognizer is UILongPressGestureRecognizer || otherGestureRecognizer is UILongPressGestureRecognizer
        }
        func gestureRecognizer(_ gestureRecognizer:UIGestureRecognizer,shouldReceive touch:UITouch)->Bool{
            // Once selected, subsequent touches belong to native TextKit handles.
            !parent.selecting
        }
        func textViewDidChangeSelection(_ textView:UITextView){
            guard !updatingSelection,parent.allowsSelection else{return}
            let range=textView.selectedRange
            guard parent.selecting || range.length>0 else{return}
            Task{@MainActor [weak self,weak textView] in
                guard let self,self.active,let textView,textView.selectedRange==range else{return}
                if !self.parent.selecting,range.length>0{self.parent.onSelect()}
                self.parent.selection=range
            }
        }
    }
}

// UIPageViewController uses the platform's actual page curl, not an opacity or slide approximation.
@MainActor struct OriginalCurlReader:UIViewControllerRepresentable{
    let text:NSAttributedString
    let spans:[PageSpan]
    let page:Int
    let revision:UUID
    let background:UIColor
    let asset:String?
    let opacity:Double
    let onPage:(Int)->Void
    let onTap:(CGPoint)->Void
    let onSelect:(CGPoint)->Void
    func makeCoordinator()->Coordinator{Coordinator(self)}
    func makeUIViewController(context:Context)->UIPageViewController{
        let controller=UIPageViewController(transitionStyle:.pageCurl,navigationOrientation:.horizontal)
        controller.isDoubleSided=false;controller.dataSource=context.coordinator;controller.delegate=context.coordinator
        context.coordinator.revision=revision
        if let initial=context.coordinator.makePage(page){controller.setViewControllers([initial],direction:.forward,animated:false,completion:nil)}
        let tap=UITapGestureRecognizer(target:context.coordinator,action:#selector(Coordinator.tap(_:)))
        tap.cancelsTouchesInView=false;tap.delegate=context.coordinator;controller.view.addGestureRecognizer(tap)
        let long=UILongPressGestureRecognizer(target:context.coordinator,action:#selector(Coordinator.longPress(_:)))
        long.cancelsTouchesInView=false;long.delegate=context.coordinator;controller.view.addGestureRecognizer(long)
        tap.require(toFail:long)
        return controller
    }
    func updateUIViewController(_ controller:UIPageViewController,context:Context){
        let coordinator=context.coordinator;coordinator.parent=self
        guard !coordinator.transitioning else{return}
        let old=(controller.viewControllers?.first as? CurlPage)?.index
        let changed=coordinator.revision != revision
        guard changed || old != page,let next=coordinator.makePage(page) else{return}
        coordinator.revision=revision
        // Programmatic turns are kept synchronous to avoid racing a user gesture.
        controller.setViewControllers([next],direction:page >= (old ?? 0) ? .forward:.reverse,animated:false,completion:nil)
    }
    @MainActor final class CurlPage:UIViewController{
        let index:Int
        let text:NSAttributedString
        let span:PageSpan
        let paper:UIColor
        let asset:String?
        let opacity:Double
        init(index:Int,text:NSAttributedString,span:PageSpan,paper:UIColor,asset:String?,opacity:Double){
            self.index=index;self.text=text;self.span=span;self.paper=paper;self.asset=asset;self.opacity=opacity;super.init(nibName:nil,bundle:nil)
        }
        required init?(coder:NSCoder){fatalError("init(coder:) has not been implemented")}
        override func loadView(){
            let container=UIView();container.backgroundColor=paper
            if let asset,let image=UIImage(named:asset){
                let background=UIImageView(image:image);background.contentMode = .scaleAspectFill;background.clipsToBounds=true;background.alpha=CGFloat(opacity);background.autoresizingMask=[.flexibleWidth,.flexibleHeight];background.frame=container.bounds;container.addSubview(background)
            }
            let reader=CoreTextPageView(frame:container.bounds);reader.autoresizingMask=[.flexibleWidth,.flexibleHeight];reader.text=text;reader.span=span;container.addSubview(reader)
            view=container
        }
    }
    @MainActor final class Coordinator:NSObject,UIPageViewControllerDataSource,UIPageViewControllerDelegate,UIGestureRecognizerDelegate{
        var parent:OriginalCurlReader
        var revision:UUID?
        var transitioning=false
        init(_ parent:OriginalCurlReader){self.parent=parent}
        func makePage(_ index:Int)->CurlPage?{
            guard parent.spans.indices.contains(index) else{return nil}
            return CurlPage(index:index,text:parent.text,span:parent.spans[index],paper:parent.background,asset:parent.asset,opacity:parent.opacity)
        }
        func pageViewController(_ pageViewController:UIPageViewController,viewControllerBefore viewController:UIViewController)->UIViewController?{guard let item=viewController as? CurlPage else{return nil};return makePage(item.index-1)}
        func pageViewController(_ pageViewController:UIPageViewController,viewControllerAfter viewController:UIViewController)->UIViewController?{guard let item=viewController as? CurlPage else{return nil};return makePage(item.index+1)}
        func pageViewController(_ pageViewController:UIPageViewController,willTransitionTo pendingViewControllers:[UIViewController]){transitioning=true}
        func pageViewController(_ pageViewController:UIPageViewController,didFinishAnimating finished:Bool,previousViewControllers:[UIViewController],transitionCompleted completed:Bool){
            transitioning=false
            if completed,let visible=pageViewController.viewControllers?.first as? CurlPage{parent.onPage(visible.index)}
        }
        func gestureRecognizer(_ gestureRecognizer:UIGestureRecognizer,shouldRecognizeSimultaneouslyWith otherGestureRecognizer:UIGestureRecognizer)->Bool{true}
        func gestureRecognizer(_ gestureRecognizer:UIGestureRecognizer,shouldReceive touch:UITouch)->Bool{
            guard let view=gestureRecognizer.view else{return false}
            if gestureRecognizer is UILongPressGestureRecognizer{return !transitioning}
            let fraction=touch.location(in:view).x/max(1,view.bounds.width)
            return !transitioning && ((fraction>=1.0/3 && fraction<=2.0/3) || (fraction<1.0/3 && parent.page==0) || (fraction>2.0/3 && parent.page==parent.spans.count-1))
        }
        @objc func tap(_ recognizer:UITapGestureRecognizer){if recognizer.state == .ended,let view=recognizer.view,!transitioning{parent.onTap(recognizer.location(in:view))}}
        @objc func longPress(_ recognizer:UILongPressGestureRecognizer){if recognizer.state == .began,!transitioning,let view=recognizer.view{parent.onSelect(recognizer.location(in:view))}}
    }
}
