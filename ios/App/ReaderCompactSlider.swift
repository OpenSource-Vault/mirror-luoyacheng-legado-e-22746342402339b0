// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UIKit

/// A small visual thumb with a full-height UIKit hit target and native
/// adjustable accessibility. A discrete jump is committed only on release.
@MainActor struct ReaderCompactSlider:UIViewRepresentable{
    @Binding var value:Double
    let maximum:Double
    let label:String
    let onCommit:()->Void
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
        view.onAccessibilityAdjustment={[weak coordinator=context.coordinator] value in coordinator?.adjusted(value)}
        view.accessibilityIdentifier="reader.progress"
        return view
    }
    func updateUIView(_ view:Slider,context:Context){
        if view.maximumValue != Float(max(1,maximum)){context.coordinator.dragStart=nil}
        context.coordinator.parent=self
        view.maximumValue=Float(max(1,maximum))
        if !view.isTracking,context.coordinator.dragStart==nil{view.value=Float(value)}
        view.accessibilityLabel=label
        view.accessibilityValue="\(Int(value)+1) / \(Int(maximum)+1)"
    }
    static func dismantleUIView(_ view:Slider,coordinator:Coordinator){
        coordinator.dragStart=nil
        view.onAccessibilityAdjustment=nil
        view.removeTarget(coordinator,action:nil,for:.allEvents)
    }
    final class Slider:UISlider{
        var onAccessibilityAdjustment:((Float)->Void)?
        override var intrinsicContentSize:CGSize{CGSize(width:UIView.noIntrinsicMetric,height:44)}
        override func trackRect(forBounds bounds:CGRect)->CGRect{
            let rect=super.trackRect(forBounds:bounds)
            return CGRect(x:rect.minX,y:bounds.midY-1.5,width:rect.width,height:3)
        }
        override func accessibilityIncrement(){
            guard isEnabled,value<maximumValue else{return}
            value=min(maximumValue,value+1);onAccessibilityAdjustment?(value)
        }
        override func accessibilityDecrement(){
            guard isEnabled,value>minimumValue else{return}
            value=max(minimumValue,value-1);onAccessibilityAdjustment?(value)
        }
    }
    @MainActor final class Coordinator:NSObject{
        var parent:ReaderCompactSlider
        var dragStart:Double?
        init(_ parent:ReaderCompactSlider){self.parent=parent}
        @objc func began(_ slider:UISlider){dragStart=parent.value}
        @objc func changed(_ slider:UISlider){
            guard dragStart != nil else{return}
            parent.value=Double(slider.value.rounded())
        }
        @objc func finished(_ slider:UISlider){
            guard let original=dragStart else{return}
            let target=Double(slider.value.rounded())
            dragStart=nil;parent.value=target
            if target != original{parent.onCommit()}
        }
        @objc func cancelled(_ slider:UISlider){
            guard let original=dragStart else{return}
            dragStart=nil;slider.setValue(Float(original),animated:false);parent.value=original
        }
        func adjusted(_ value:Float){
            // Accessibility is a separate discrete action, never also a drag
            // release. This avoids submitting the same page jump twice.
            dragStart=nil;parent.value=Double(value.rounded());parent.onCommit()
        }
    }
}
