// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import TypographyCore
import ContentCore

struct ReaderNumberRow:View{
    let title:String
    @Binding var value:Double
    let range:ClosedRange<Double>
    var step:Double=1
    var unit="pt"
    @State private var expanded=false
    private var display:String{
        let number=unit=="%" ? value*100:value
        return number.formatted(.number.precision(.fractionLength(0...2)))+(unit=="pt" ? " ":"")+unit
    }
    var body:some View{
        VStack(alignment:.leading,spacing:4){
            ViewThatFits(in:.horizontal){
                HStack{toggle.fixedSize();Spacer(minLength:4);controls}
                VStack(alignment:.leading){toggle;controls}
            }
            if expanded {
                Slider(value:Binding(get:{value},set:{adjust($0-value)}),in:range,step:step)
                    .accessibilityLabel(title).accessibilityValue(display)
            }
        }.padding(.vertical,3)
        .accessibilityElement(children:.contain)
    }
    private var toggle:some View{
        Button{expanded.toggle()}label:{
            HStack(spacing:6){
                Text(title).font(.subheadline)
                Image(systemName:expanded ? "chevron.up":"chevron.down").font(.caption2).foregroundStyle(.secondary)
            }.frame(minHeight:44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel((expanded ? "收起":"展开")+title+"滑块")
    }
    private var controls:some View{
        HStack(spacing:8){
            button("minus",delta:-step)
            Text(display)
                .font(.subheadline.monospacedDigit()).fixedSize().frame(minWidth:42)
                .accessibilityLabel(title)
                .accessibilityValue(display)
                .accessibilityAdjustableAction{direction in
                    switch direction{case .increment:adjust(step);case .decrement:adjust(-step);@unknown default:break}
                }
            button("plus",delta:step)
        }
    }
    private func adjust(_ delta:Double){value=(min(range.upperBound,max(range.lowerBound,value+delta))*100).rounded()/100}
    private func button(_ symbol:String,delta:Double)->some View{
        Button{adjust(delta)}label:{
            Image(systemName:symbol).font(.subheadline.weight(.semibold)).frame(minWidth:36,minHeight:40)
                .contentShape(Rectangle())
        }.buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.regular).disabled(delta<0 ? value<=range.lowerBound:value>=range.upperBound).accessibilityLabel((delta<0 ? "减少":"增加")+title)
    }
}

@MainActor struct ReaderLiveLayoutPanel:View{
    @Binding var preferences:ReadingPreferences
    @Binding var conversion:ChineseConversion
    @Binding var cleanup:CleanupPreferences
    @Binding var replaceEnabled:Bool
    @Binding var removeDuplicateTitle:Bool
    @Binding var brightness:Double
    let onClose:()->Void
    let canSetBookAnimation:Bool
    let bookAnimation:OriginalPageAnimation?
    let changeBookAnimation:(OriginalPageAnimation?) -> Void
    var initialRoute:ReaderLayoutRoute?=nil
    var onImages:(()->Void)?=nil
    @State private var path:[ReaderLayoutRoute]=[]
    @State private var initialized=false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body:some View{
        GeometryReader{geo in
            ZStack(alignment:.bottom){
                Color.black.opacity(0.08).ignoresSafeArea().onTapGesture{
                    // A tap beside a detailed page must not dismiss its entire
                    // settings stack. The explicit close action remains available.
                    if path.isEmpty{onClose()}
                }
                NavigationStack(path:$path){
                    screen(.root).navigationDestination(for:ReaderLayoutRoute.self){screen($0)}
                }
                .frame(height:min(geo.size.height*0.86,760))
                .clipShape(RoundedRectangle(cornerRadius:28,style:.continuous))
                .readerGlass(radius:28).padding(8)
                .accessibilityAction(.escape){
                    if path.isEmpty{onClose()}else{path.removeLast()}
                }
            }
        }
        .task{if !initialized{initialized=true;if let initialRoute{path=[initialRoute]}}}
    }
    private func screen(_ route:ReaderLayoutRoute)->some View{
        ReaderLayoutSettingsContent(route:route,preferences:$preferences,conversion:$conversion,
                                    cleanup:$cleanup,replaceEnabled:$replaceEnabled,removeDuplicateTitle:$removeDuplicateTitle,
                                    brightness:$brightness,onClose:onClose,canSetBookAnimation:canSetBookAnimation,
                                    bookAnimation:bookAnimation,changeBookAnimation:changeBookAnimation,onImages:onImages)
    }
}
