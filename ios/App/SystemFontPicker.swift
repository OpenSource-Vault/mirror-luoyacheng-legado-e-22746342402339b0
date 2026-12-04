// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UIKit

struct SystemFontPicker:View{
    @Binding var selected:String?
    @Environment(\.dismiss) private var dismiss
    @State private var query=""
    private var names:[String]{
        UIFont.familyNames.flatMap{UIFont.fontNames(forFamilyName:$0)}.sorted().filter{query.isEmpty || $0.localizedCaseInsensitiveContains(query)}
    }
    var body:some View{
        List{
            Button("使用内置字体"){selected=nil;dismiss()}
            ForEach(names,id:\.self){name in
                Button{selected=name;dismiss()}label:{
                    HStack{
                        VStack(alignment:.leading){Text(name).font(.caption);Text("阅读 · ABC 123").font(.custom(name,size:19))}
                        Spacer()
                        if selected==name{Image(systemName:"checkmark")}
                    }
                }
            }
        }.navigationTitle("系统字体").searchable(text:$query)
    }
}
