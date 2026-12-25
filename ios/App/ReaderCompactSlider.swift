// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UIKit
import SigmaCore

/// A small visual thumb with a full-height UIKit hit target and native
/// adjustable accessibility. A discrete jump is committed only on release.
@MainActor struct ReaderCompactSlider:UIViewRepresentable{
    let index:Int
    let count:Int
    let label:String
    let onCommit:(Int)->Void
    func makeCoordinator()->Coordinator{Coordinator(self)}
    func makeUIView(context:Context)->Slider{
        let view=Slider()
        view.minimumValue=0
        let image=UIGraphicsImageRenderer(size:CGSize(width:18,height:18)).image{renderer in
            UIColor.white.setFill();UIBezierPath(ovalIn:CGRect(x:1,y:1,width:16,height:16)).fill()
            UIColor.black.withAlphaComponent(0.12).setStroke()
            UIBezierPath(ovalIn:CGRect(x:1,y:1,width:16,height:16)).stroke()
        }
        view.setThumbImage(image,for:.normal);view.setThumbImage(image,for:.highlighted)
        view.addTarget(context.coordinator,action:#selector(Coordinator.began(_:)),for:.touchDown)
        view.addTarget(context.coordinator,action:#selector(Coordinator.changed(_:)),for:.valueChanged)
        view.addTarget(context.coordinator,action:#selector(Coordinator.finished(_:)),for:[.touchUpInside,.touchUpOutside])
        view.addTarget(context.coordinator,action:#selector(Coordinator.cancelled(_:)),for:.touchCancel)
        view.onAccessibilityAdjustment={[weak coordinator=context.coordinator,weak view] forward in
            if let view{coordinator?.adjusted(view,forward:forward)}
        }
        view.accessibilityIdentifier="reader.progress"
        return view
    }
    func updateUIView(_ view:Slider,context:Context){
        let coordinator=context.coordinator
        coordinator.parent=self
        coordinator.progress.synchronize(index:index,count:count)
        view.maximumValue=Float(max(1,count-1))
        view.isEnabled=context.environment.isEnabled && count>1
        if !view.isEnabled{coordinator.progress.cancel()}
        view.accessibilityLabel=label
        coordinator.refresh(view)
    }
    static func dismantleUIView(_ view:Slider,coordinator:Coordinator){
        coordinator.progress.cancel()
        view.onAccessibilityAdjustment=nil
        view.removeTarget(coordinator,action:nil,for:.allEvents)
    }
    final class Slider:UISlider{
        var onAccessibilityAdjustment:((Bool)->Void)?
        override var intrinsicContentSize:CGSize{CGSize(width:UIView.noIntrinsicMetric,height:44)}
        override func trackRect(forBounds bounds:CGRect)->CGRect{
            let rect=super.trackRect(forBounds:bounds)
            return CGRect(x:rect.minX,y:bounds.midY-1.5,width:rect.width,height:3)
        }
        override func accessibilityIncrement(){
            if isEnabled{onAccessibilityAdjustment?(true)}
        }
        override func accessibilityDecrement(){
            if isEnabled{onAccessibilityAdjustment?(false)}
        }
    }
    @MainActor final class Coordinator:NSObject{
        var parent:ReaderCompactSlider
        var progress=ReaderProgressControl()
        init(_ parent:ReaderCompactSlider){self.parent=parent}
        func refresh(_ slider:UISlider){
            if !progress.dragging{slider.setValue(Float(progress.index),animated:false)}
            slider.accessibilityValue=progress.description(for:Double(slider.value))
        }
        @objc func began(_ slider:UISlider){progress.begin()}
        @objc func changed(_ slider:UISlider){refresh(slider)}
        @objc func finished(_ slider:UISlider){
            let target=progress.release(Double(slider.value))
            refresh(slider)
            if let target{parent.onCommit(target)}
        }
        @objc func cancelled(_ slider:UISlider){
            progress.cancel()
            refresh(slider)
        }
        func adjusted(_ slider:UISlider,forward:Bool){
            let target=progress.adjust(forward:forward)
            refresh(slider)
            if let target{parent.onCommit(target)}
        }
    }
}
