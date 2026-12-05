// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UIKit
import TypographyCore

// Native TextKit continuous vertical reading; character offsets remain UTF-16.
@MainActor struct OriginalContinuousReader:UIViewRepresentable{
    let text:NSAttributedString
    let anchor:Int
    let revision:UUID
    let onPosition:(Int)->Void
    let onBoundary:(Int)->Void
    let onMenu:()->Void
    let onSelect:()->Void
    func makeCoordinator()->Coordinator{Coordinator(self)}
    func makeUIView(context:Context)->ContinuousTextView{
        let view=ContinuousTextView(usingTextLayoutManager:false)
        view.isEditable=false;view.isSelectable=false;view.isScrollEnabled=true
        view.backgroundColor = .clear;view.textContainerInset = .zero;view.textContainer.lineFragmentPadding=0
        view.showsVerticalScrollIndicator=false;view.alwaysBounceVertical=true
        view.contentInsetAdjustmentBehavior = .never;view.delegate=context.coordinator
        let tap=UITapGestureRecognizer(target:context.coordinator,action:#selector(Coordinator.tap(_:)))
        tap.cancelsTouchesInView=false;view.addGestureRecognizer(tap)
        let long=UILongPressGestureRecognizer(target:context.coordinator,action:#selector(Coordinator.longPress(_:)))
        long.cancelsTouchesInView=false;view.addGestureRecognizer(long);tap.require(toFail:long)
        view.onLayout={[weak coordinator=context.coordinator,weak view] in if let view{coordinator?.restore(view)}}
        return view
    }
    func updateUIView(_ view:ContinuousTextView,context:Context){
        let coordinator=context.coordinator;coordinator.parent=self
        if coordinator.revision != revision{
            coordinator.revision=revision;coordinator.pending=anchor;coordinator.lastAnchor=anchor
            view.attributedText=text
        }else if coordinator.lastAnchor != anchor{
            coordinator.pending=anchor;coordinator.lastAnchor=anchor
        }
        coordinator.restore(view)
    }
    final class ContinuousTextView:UITextView{
        var onLayout:(()->Void)?
        override func layoutSubviews(){super.layoutSubviews();onLayout?()}
    }
    @MainActor final class Coordinator:NSObject,UITextViewDelegate{
        var parent:OriginalContinuousReader
        var revision:UUID?
        var pending:Int?
        var lastAnchor:Int?
        private var restoring=false
        private var startedAtTop=false
        private var startedAtBottom=false
        init(_ parent:OriginalContinuousReader){self.parent=parent}
        private func maximum(_ view:UIScrollView)->CGFloat{max(0,view.contentSize.height-view.bounds.height)}
        func restore(_ view:UITextView){
            guard !restoring,let target=pending,view.bounds.width>0,view.bounds.height>0,view.attributedText.length>0 else{return}
            restoring=true;defer{restoring=false}
            let manager=view.layoutManager;manager.ensureLayout(for:view.textContainer)
            let index=min(max(0,target),view.attributedText.length-1)
            let glyph=manager.glyphRange(forCharacterRange:NSRange(location:index,length:1),actualCharacterRange:nil)
            guard glyph.length>0,glyph.location<manager.numberOfGlyphs else{return}
            let rect=manager.boundingRect(forGlyphRange:glyph,in:view.textContainer)
            pending=nil
            let maxY=max(maximum(view),max(0,manager.usedRect(for:view.textContainer).height-view.bounds.height))
            view.setContentOffset(CGPoint(x:0,y:min(maxY,max(0,rect.minY))),animated:false)
        }
        private func report(_ scrollView:UIScrollView){
            guard !restoring,pending==nil,let view=scrollView as? UITextView,view.attributedText.length>0 else{return}
            let manager=view.layoutManager;manager.ensureLayout(for:view.textContainer)
            guard manager.numberOfGlyphs>0 else{return}
            let point=CGPoint(x:0,y:max(0,view.contentOffset.y))
            let glyph=min(manager.numberOfGlyphs-1,manager.glyphIndex(for:point,in:view.textContainer))
            let offset=manager.characterIndexForGlyph(at:glyph)
            if lastAnchor != offset{lastAnchor=offset;parent.onPosition(offset)}
        }
        func scrollViewWillBeginDragging(_ scrollView:UIScrollView){
            startedAtTop=scrollView.contentOffset.y<=2
            startedAtBottom=scrollView.contentOffset.y>=maximum(scrollView)-2
        }
        func scrollViewDidEndDragging(_ scrollView:UIScrollView,willDecelerate decelerate:Bool){
            let movement=scrollView.panGestureRecognizer.translation(in:scrollView).y
            if startedAtTop && movement>50 && scrollView.contentOffset.y<=2{parent.onBoundary(-1);return}
            if startedAtBottom && movement < -50 && scrollView.contentOffset.y>=maximum(scrollView)-2{parent.onBoundary(1);return}
            if !decelerate{report(scrollView)}
        }
        func scrollViewDidEndDecelerating(_ scrollView:UIScrollView){report(scrollView)}
        @objc func tap(_ recognizer:UITapGestureRecognizer){
            guard recognizer.state == .ended,let view=recognizer.view as? UITextView else{return}
            report(view);parent.onMenu()
        }
        @objc func longPress(_ recognizer:UILongPressGestureRecognizer){
            guard recognizer.state == .began,let view=recognizer.view as? UITextView else{return}
            report(view);parent.onSelect()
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
    let onSelect:()->Void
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
        @objc func longPress(_ recognizer:UILongPressGestureRecognizer){if recognizer.state == .began,!transitioning{parent.onSelect()}}
    }
}
