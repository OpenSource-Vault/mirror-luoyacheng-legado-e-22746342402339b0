// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import SigmaCore
import SourceCore
import StorageCore

@MainActor struct BookGroupingView:View {
    let book:LibraryRecord
    let chapters:[ChapterRecord]
    let source:SourceDocument?
    let repository:SourceRepository
    let onSaved:(LibraryRecord)->Void
    @AppStorage("reader.ccssne.shelf.groups") private var groupData=Data()
    @State private var groups:[String]=[]
    @State private var originalGroups:[String]=[]
    @State private var selection=Set<String>()
    @State private var newName=""
    @State private var creating=false
    @State private var saving=false
    @State private var error:String?
    @State private var existing=false
    @State private var loaded=false
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        List {
            Section {
                Button{selection=[]}label:{ReaderChoiceRow(title:"未分组",symbol:"tray",selected:selection.isEmpty)}
                ForEach(groups,id:\.self){name in
                    Button{if selection.contains(name){selection.remove(name)}else{selection.insert(name)}}label:{ReaderChoiceRow(title:name,symbol:"folder",selected:selection.contains(name))}
                }
            }
            Section{Button("新建分组",systemImage:"folder.badge.plus"){newName="";creating=true}.disabled(!loaded)}
            if let error{Text(error).foregroundStyle(.red)}
        }.buttonStyle(.plain).navigationTitle("书籍分组").readerThemedNavigation()
        .toolbar{ToolbarItem(placement:.confirmationAction){Button(existing ? "保存":"保存并加入书架"){save()}.disabled(saving || !loaded)}}
        .alert("新建分组",isPresented:$creating){
            TextField("分组名称",text:$newName)
            Button("添加"){
                let name=newName.trimmingCharacters(in:.whitespacesAndNewlines)
                do{
                    let valid=try ShelfQuery.validatedGroups([name])
                    guard let group=valid.first else{return}
                    if !groups.contains(group){groups.append(group)}
                    selection.insert(group);error=nil
                }catch{self.error="分组名称无效，请使用较短的名称。"}
            }
            Button("取消",role:.cancel){}
        }
        .task{
            do{
                let shelf=try await repository.libraryBooks()
                let current=shelf.first{$0.id==book.id};existing=current != nil
                if let current,current.origin != book.origin{throw ReadingStateError.conflict}
                originalGroups=(current ?? book).shelfGroups
                selection=Set(originalGroups)
                let stored=(try? JSONDecoder().decode([String].self,from:groupData)) ?? []
                groups=Array(Set(stored+shelf.flatMap(\.shelfGroups)+Array(selection))).sorted()
                loaded=true
            }catch{self.error="无法读取分组，请返回重试。"}
        }
    }
    private func save(){
        guard loaded,!saving else{return};saving=true
        Task{@MainActor in
            defer{saving=false}
            do{
                let chosen=Array(selection).sorted()
                if existing{
                    try await repository.changeShelfGroups(ids:[book.id],groups:chosen,change:.replace,
                                                           expectedGroups:[book.id:originalGroups])
                }else{
                    let grouped=try ShelfQuery.updatingGroups(book,groups:chosen,change:.replace)
                    try await repository.addBook(grouped,chapters:chapters,expectedSource:source)
                }
                if let current=try await repository.libraryBook(id:book.id){
                    groupData=try JSONEncoder().encode(groups.sorted());onSaved(current);dismiss()
                }
            }catch{self.error="分组保存失败，书架可能已更新。请返回后重新选择。"}
        }
    }
}
