// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import TypographyCore

struct ReaderMenuSettings:View{
    @Binding var value:ReaderInteraction
    private var available:[ReaderMenuAction]{[.search,.autoPage,.bookmark,.cleanup,.reviews]}
    private var visible:[ReaderMenuAction]{value.menu.filter{available.contains($0)}}
    var body:some View{
        List{
            Section("显示并排序"){
                ForEach(visible,id:\.self){item in Label(item.title,systemImage:item.symbol)}
                    .onMove{from,to in var menu=visible;menu.move(fromOffsets:from,toOffset:to);value.menu=menu+value.menu.filter{!available.contains($0)}}
                    .onDelete{indices in let removed=Set(indices.map{visible[$0]});value.menu=value.menu.filter{!removed.contains($0)}}
            }
            Section("添加隐藏项目"){
                ForEach(available.filter{!value.menu.contains($0)},id:\.self){item in
                    Button{var menu=value.menu;menu.append(item);value.menu=menu}label:{Label(item.title,systemImage:"plus")}
                }
            }
            Button("恢复默认菜单"){value.menu=available}
        }.listStyle(.insetGrouped).navigationTitle("阅读菜单").readerThemedNavigation().toolbar{EditButton()}
    }
}
