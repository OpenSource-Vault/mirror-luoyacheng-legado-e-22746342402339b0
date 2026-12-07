// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import TypographyCore

struct ReaderMenuSettings:View{
    @Binding var value:ReaderInteraction
    var body:some View{
        List{
            Section("显示并排序"){
                ForEach(value.menu,id:\.self){item in Label(item.title,systemImage:item.symbol)}
                    .onMove{from,to in var menu=value.menu;menu.move(fromOffsets:from,toOffset:to);value.menu=menu}
                    .onDelete{indices in var menu=value.menu;menu.remove(atOffsets:indices);value.menu=menu}
            }
            Section("添加隐藏项目"){
                ForEach(ReaderMenuAction.allCases.filter{!value.menu.contains($0)},id:\.self){item in
                    Button{var menu=value.menu;menu.append(item);value.menu=menu}label:{Label(item.title,systemImage:"plus")}
                }
            }
            Button("恢复默认菜单"){value.menu=ReaderMenuAction.allCases}
        }.listStyle(.insetGrouped).navigationTitle("阅读菜单").readerThemedNavigation().toolbar{EditButton()}
    }
}
