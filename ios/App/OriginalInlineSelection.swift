// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UIKit
import SigmaCore

@MainActor extension UITextView {
    func readerSelectWord(near point: CGPoint) {
        guard let position = closestPosition(to: point) else { return }
        let body = textStorage.string as NSString
        let index = offset(from: beginningOfDocument, to: position)
        var target: NSRange?
        if let word = tokenizer.rangeEnclosingPosition(position, with: .word, inDirection: UITextDirection.storage(.forward)) {
            let start = offset(from: beginningOfDocument, to: word.start)
            let length = offset(from: word.start, to: word.end)
            let span = NSRange(location: 0, length: body.length)
            target = ReaderTextSelection.chapterRange(NSRange(location: start, length: length), page: span, text: body)
        }
        guard let range = target ?? ReaderTextSelection.nearestCharacter(to: index, in: body) else { return }
        becomeFirstResponder()
        selectedRange = range
    }

    func readerExtendSelection(from word: NSRange, to point: CGPoint) {
        guard let position = closestPosition(to: point) else { return }
        let index = offset(from: beginningOfDocument, to: position)
        if let range = ReaderTextSelection.extending(word, to: index, in: textStorage.string as NSString),
           selectedRange != range {
            selectedRange = range
        }
    }
}

@MainActor struct OriginalInlineSelection:UIViewRepresentable{
    let text:NSAttributedString
    @Binding var selection:NSRange
    var initialPoint:CGPoint?=nil
    var dragPoint:CGPoint?=nil
    func makeCoordinator()->Coordinator{Coordinator(selection:$selection)}
    func makeUIView(context:Context)->SelectionTextView{
        let view=SelectionTextView(usingTextLayoutManager:false)
        view.isEditable=false;view.isSelectable=true
        // Preserve the page's coordinate space. A non-scrolling UITextView
        // can request the width of the longest paragraph from a SwiftUI overlay.
        // Allow vertical overflow if TextKit needs an extra line at the bottom.
        view.contentInsetAdjustmentBehavior = .never
        view.bounces=false;view.textContainer.widthTracksTextView=true
        view.backgroundColor = .clear;view.textContainerInset = .zero;view.textContainer.lineFragmentPadding=0
        view.attributedText=text;view.delegate=context.coordinator
        view.accessibilityIdentifier="reader.selection"
        view.initialPoint=initialPoint
        return view
    }
    func sizeThatFits(_ proposal:ProposedViewSize,uiView:SelectionTextView,context:Context)->CGSize?{
        guard let width=proposal.width,let height=proposal.height,width.isFinite,height.isFinite else{return nil}
        return CGSize(width:width,height:height)
    }
    func updateUIView(_ view:SelectionTextView,context:Context){
        context.coordinator.selection=$selection
        view.dragPoint=dragPoint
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
        private var initialWord:NSRange?
        var dragPoint:CGPoint? {
            didSet {
                guard dragPoint != oldValue,let dragPoint,let initialWord else{return}
                readerExtendSelection(from:initialWord,to:dragPoint)
            }
        }
        override func layoutSubviews(){
            super.layoutSubviews()
            guard bounds.width>0,bounds.height>0,let point=initialPoint else{return}
            initialPoint=nil
            readerSelectWord(near: point)
            initialWord=selectedRange
            if let dragPoint { readerExtendSelection(from:selectedRange,to:dragPoint) }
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
            Task{@MainActor [weak self,weak textView] in
                guard let self,self.active,textView?.selectedRange==range,self.selection.wrappedValue != range else{return}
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
