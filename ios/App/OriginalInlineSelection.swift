// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UIKit
import SigmaCore

@MainActor struct OriginalInlineSelection:UIViewRepresentable{
    let text:NSAttributedString
    @Binding var selection:NSRange
    var initialPoint:CGPoint?=nil
    func makeCoordinator()->Coordinator{Coordinator(selection:$selection)}
    func makeUIView(context:Context)->SelectionTextView{
        let view=SelectionTextView(usingTextLayoutManager:false)
        view.isEditable=false;view.isSelectable=true;view.isScrollEnabled=false
        view.backgroundColor = .clear;view.textContainerInset = .zero;view.textContainer.lineFragmentPadding=0
        view.attributedText=text;view.delegate=context.coordinator
        view.accessibilityIdentifier="reader.selection"
        view.initialPoint=initialPoint
        return view
    }
    func updateUIView(_ view:SelectionTextView,context:Context){
        context.coordinator.selection=$selection
        if !view.attributedText.isEqual(to:text){
            let range=view.selectedRange
            view.attributedText=text
            if range.location != NSNotFound,range.location<=text.length,range.length<=text.length-range.location{
                view.selectedRange=range
            }
        }
    }
    static func dismantleUIView(_ view:SelectionTextView,coordinator:Coordinator){
        coordinator.active=false
        view.delegate=nil
        view.resignFirstResponder()
    }
    final class SelectionTextView:UITextView{
        var initialPoint:CGPoint?
        override func layoutSubviews(){
            super.layoutSubviews()
            guard bounds.width>0,bounds.height>0,let point=initialPoint else{return}
            initialPoint=nil
            guard let position=closestPosition(to:point),
                  let word=tokenizer.rangeEnclosingPosition(position,with:.word,inDirection:UITextDirection.storage(.forward)) else{return}
            becomeFirstResponder()
            selectedTextRange=word
        }
    }
    @MainActor final class Coordinator:NSObject,UITextViewDelegate{
        var selection:Binding<NSRange>
        var active=true
        init(selection:Binding<NSRange>){self.selection=selection}
        func textViewDidChangeSelection(_ textView:UITextView){
            let range=textView.selectedRange
            // TextKit can report selection during its own layout. Publish after
            // that pass, and ignore callbacks from a dismantled reader.
            Task{@MainActor [weak self] in
                guard let self,self.active,self.selection.wrappedValue != range else{return}
                self.selection.wrappedValue=range
            }
        }
    }
}
struct OriginalChapterEditView:View{
    @State var title:String
    @State var text:String
    let hasEdit:Bool
    let onSave:(OriginalChapterEdit?)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var restore=false
    var body:some View{
        NavigationStack{
            VStack(spacing:8){
                TextField("章节标题",text:$title).textFieldStyle(.roundedBorder)
                TextEditor(text:$text).font(.body).border(Color.secondary.opacity(0.2))
                Text("保存为本书本章的独立修改；不修改源文件或网络原文。").font(.caption).foregroundStyle(.secondary)
                if hasEdit{Button("恢复原文",role:.destructive){restore=true}}
            }.padding().navigationTitle("编辑正文").navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}};ToolbarItem(placement:.confirmationAction){Button("保存"){onSave(OriginalChapterEdit(title:title,text:text))}.disabled(!OriginalChapterEdit(title:title,text:text).valid)}}
            .confirmationDialog("删除本章修改记录？",isPresented:$restore){Button("恢复",role:.destructive){onSave(nil)}}
        }
    }
}
