// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import BookSearchCore

struct ReaderPill:View{
    let title:String
    let selected:Bool
    var body:some View{
        Text(title).font(.subheadline.weight(selected ? .semibold:.regular))
            .padding(.horizontal,14).frame(minHeight:44)
            .foregroundStyle(selected ? Color.accentColor:Color.primary)
            .background(selected ? Color.accentColor.opacity(0.14):Color(uiColor:.secondarySystemGroupedBackground),in:Capsule())
    }
}
struct ReaderMetric:View{
    let title:String
    let value:Int
    let icon:String
    var body:some View{
        VStack(alignment:.leading,spacing:5){
            Image(systemName:icon).foregroundStyle(Color.accentColor)
            Text(value,format:.number).font(.title2.weight(.semibold)).monospacedDigit()
            Text(title).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth:.infinity,alignment:.leading)
        .accessibilityElement(children:.combine)
    }
}
struct DiscoveryBookTile:View{
    let hit:SearchHit
    let grid:Bool
    var body:some View{
        if grid{
            VStack(alignment:.leading,spacing:8){
                cover.frame(maxWidth:.infinity).aspectRatio(0.8,contentMode:.fit)
                metadata
            }.frame(maxWidth:.infinity,alignment:.leading)
        }else{
            HStack(alignment:.top,spacing:12){
                cover.frame(width:55,height:76)
                metadata
                Spacer(minLength:0)
            }
        }
    }
    private var cover:some View{
        ZStack{
            RoundedRectangle(cornerRadius:8).fill(Color.accentColor.opacity(0.1))
            Image(systemName:"book.closed").font(.title2).foregroundStyle(Color.accentColor)
        }.accessibilityHidden(true)
    }
    private var metadata:some View{
        VStack(alignment:.leading,spacing:4){
            Text(hit.name).font(.headline).lineLimit(grid ? 2:3)
            if !hit.author.isEmpty{Text(hit.author).font(.caption).foregroundStyle(.secondary).lineLimit(2)}
            if !hit.kind.isEmpty{Text(hit.kind).font(.caption2).foregroundStyle(.secondary).lineLimit(1)}
            if !grid,!hit.intro.isEmpty{Text(hit.intro).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)}
        }
    }
}
