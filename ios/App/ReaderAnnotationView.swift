// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UIKit
import SigmaCore

@MainActor struct ReaderAnnotationView:View{
    let text:String
    let chapter:ChapterRecord
    let digest:String
    let initialOffset:Int
    let items:[ReadingAnnotation]
    let onChange:(BookmarkChange)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var selection=NSRange(location:0,length:0)
    @State private var note=""
    @State private var selectedItem:ReadingAnnotation?
    @State private var editing=false
    @State private var showDictionary=false
    @State private var lookup=""
    private var quote:String{
        let ns=text as NSString
        guard selection.location>=0,selection.location<=ns.length,selection.length>0,selection.length<=ns.length-selection.location else{return ""}
        let range=ns.rangeOfComposedCharacterSequences(for:selection)
        return ns.substring(with:range)
    }
    var body:some View{
        NavigationStack{
            List{
                Section("长按文字选择"){
                    SelectableChapter(text:text,initialOffset:initialOffset,selection:$selection).frame(height:280)
                    if !quote.isEmpty{Text(String(quote.prefix(160))).font(.caption)}
                    TextField("摘录笔记（可选）",text:$note,axis:.vertical).lineLimit(1...4)
                    Button("保存选中文字为摘录"){save()}.disabled(quote.isEmpty || quote.utf8.count>4096 || note.utf8.count>2048)
                    Button("系统字典查询"){lookup=quote;showDictionary=true}.disabled(quote.isEmpty || quote.utf8.count>128)
                }
                Section("本章及其他章节摘录"){
                    ForEach(items){item in
                        VStack(alignment:.leading,spacing:5){
                            Text(item.position.chapterTitle).font(.caption).foregroundStyle(.secondary)
                            Text(item.quote).font(.body)
                            if !item.note.isEmpty{Text(item.note).font(.subheadline)}
                            if item.position.chapterURL==chapter.url && item.position.contentDigest != digest{Text("正文已变化，保留摘录但不自动定位").font(.caption).foregroundStyle(.secondary)}
                        }.swipeActions{
                            Button("删除",role:.destructive){onChange(.removeAnnotation(item.id));dismiss()}
                            Button("编辑"){selectedItem=item;note=item.note;editing=true}.tint(.blue)
                        }
                    }
                }
            }.navigationTitle("摘录与笔记").readerThemedNavigation()
                .toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}}}
                .sheet(isPresented:$showDictionary){DictionaryReference(term:lookup)}
                .alert("编辑摘录笔记",isPresented:$editing){
                    TextField("笔记",text:$note)
                    Button("保存"){if let item=selectedItem,note.utf8.count<=2048{onChange(.editAnnotation(item.id,note));dismiss()}}
                    Button("取消",role:.cancel){}
                }
        }
    }
    private func save(){
        let ns=text as NSString
        guard !quote.isEmpty,quote.utf8.count<=4096,note.utf8.count<=2048 else{return}
        let range=ns.rangeOfComposedCharacterSequences(for:selection)
        let position=ReadingPosition(chapterURL:chapter.url,chapterIndex:chapter.index,chapterTitle:chapter.title,offset:range.location,contentDigest:digest)
        let item=ReadingAnnotation(position:position,length:range.length,quote:quote,note:note)
        guard item.valid else{return}
        onChange(.addAnnotation(item));dismiss()
    }
}
private struct SelectableChapter:UIViewRepresentable{
    let text:String
    let initialOffset:Int
    @Binding var selection:NSRange
    func makeCoordinator()->Coordinator{Coordinator(selection:$selection)}
    func makeUIView(context:Context)->UITextView{
        let view=UITextView()
        view.isEditable=false;view.isSelectable=true;view.font = .preferredFont(forTextStyle:.body)
        view.backgroundColor = .secondarySystemGroupedBackground;view.text=text
        view.delegate=context.coordinator
        let length=(text as NSString).length
        let offset=min(max(0,initialOffset),length)
        view.scrollRangeToVisible(NSRange(location:offset,length:0))
        return view
    }
    func updateUIView(_ uiView:UITextView,context:Context){context.coordinator.selection=$selection}
    final class Coordinator:NSObject,UITextViewDelegate{
        var selection:Binding<NSRange>
        init(selection:Binding<NSRange>){self.selection=selection}
        func textViewDidChangeSelection(_ textView:UITextView){selection.wrappedValue=textView.selectedRange}
    }
}
private struct DictionaryReference:UIViewControllerRepresentable{
    let term:String
    func makeUIViewController(context:Context)->UIReferenceLibraryViewController{UIReferenceLibraryViewController(term:term)}
    func updateUIViewController(_ uiViewController:UIReferenceLibraryViewController,context:Context){}
}
