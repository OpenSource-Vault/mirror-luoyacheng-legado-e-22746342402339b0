// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UIKit
import UniformTypeIdentifiers

@MainActor struct SystemFontPicker:View{
    @Binding var selected:String?
    @Environment(\.dismiss) private var dismiss
    @State private var query=""
    @State private var picking=false
    @State private var imported:[String]=[]
    @State private var message=""
    @State private var deleting:String?
    @State private var confirmDelete=false
    private var names:[String]{
        Array(Set(UIFont.familyNames.flatMap{UIFont.fontNames(forFamilyName:$0)}+imported)).sorted().filter{query.isEmpty || $0.localizedCaseInsensitiveContains(query)}
    }
    var body:some View{
        List{
            Button("使用内置字体"){selected=nil;dismiss()}
            Section("自定义字体文件"){
                Button("导入 TTF / OTF"){picking=true}
                Text("最多16个文件，每个12 MiB，仅本应用使用。字体文件不包含于书籍备份。").font(.caption)
                if !message.isEmpty{Text(message).font(.caption)}
                ForEach(imported,id:\.self){name in
                    Button(name){selected=name;dismiss()}
                        .swipeActions{Button("删除",role:.destructive){deleting=name;confirmDelete=true}}
                }
            }
            ForEach(names,id:\.self){name in
                Button{selected=name;dismiss()}label:{
                    HStack{
                        VStack(alignment:.leading){Text(name).font(.caption);Text("阅读 · ABC 123").font(.custom(name,size:19))}
                        Spacer()
                        if selected==name{Image(systemName:"checkmark")}
                    }
                }
            }
        }.navigationTitle("系统与自定义字体").readerThemedNavigation().searchable(text:$query)
            .task{ReaderFontLibrary.shared.restore();imported=ReaderFontLibrary.shared.names}
            .fileImporter(isPresented:$picking,allowedContentTypes:[UTType(filenameExtension:"ttf") ?? .data,UTType(filenameExtension:"otf") ?? .data]){result in
                do{let name=try ReaderFontLibrary.shared.importFile(result.get());imported=ReaderFontLibrary.shared.names;selected=name;message="字体已导入"}
                catch{message="字体导入失败：格式、重复名称、容量或系统注册限制"}
            }
            .confirmationDialog("移除此字体文件？",isPresented:$confirmDelete,titleVisibility:.visible){
                Button("删除",role:.destructive){
                    if let deleting{
                        do{try ReaderFontLibrary.shared.remove(deleting);if selected==deleting{selected=nil};imported=ReaderFontLibrary.shared.names}
                        catch{message="字体仍在使用或无法删除"}
                    }
                }
            }
    }
}
