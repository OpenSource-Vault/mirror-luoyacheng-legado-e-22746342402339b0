// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UIKit
import SigmaCore

struct OriginalInlineSelection:UIViewRepresentable{
    let text:NSAttributedString
    @Binding var selection:NSRange
    func makeCoordinator()->Coordinator{Coordinator(selection:$selection)}
    func makeUIView(context:Context)->UITextView{
        let view=UITextView()
        view.isEditable=false;view.isSelectable=true;view.isScrollEnabled=false
        view.backgroundColor = .clear;view.textContainerInset = .zero;view.textContainer.lineFragmentPadding=0
        view.attributedText=text;view.delegate=context.coordinator
        return view
    }
    func updateUIView(_ view:UITextView,context:Context){
        context.coordinator.selection=$selection
        if !view.attributedText.isEqual(to:text){view.attributedText=text}
    }
    final class Coordinator:NSObject,UITextViewDelegate{
        var selection:Binding<NSRange>
        init(selection:Binding<NSRange>){self.selection=selection}
        func textViewDidChangeSelection(_ textView:UITextView){selection.wrappedValue=textView.selectedRange}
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
