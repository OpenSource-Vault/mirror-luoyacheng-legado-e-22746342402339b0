// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import SigmaCore
import SourceCore
import StorageCore
import BookSearchCore
import ContentCore

@MainActor struct OriginalReaderSession:View{
    @State private var book:LibraryRecord
    @State private var chapters:[ChapterRecord]
    @State private var source:SourceDocument?
    @State private var index:Int
    @State private var resume:Bool
    @State private var generation=UUID()
    let transport:AnonymousSearchTransport
    let cache:ChapterCache
    let repository:SourceRepository
    let initialPermission:SearchPermission?
    init(book:LibraryRecord,chapters:[ChapterRecord],initialIndex:Int,source:SourceDocument?,transport:AnonymousSearchTransport,cache:ChapterCache,repository:SourceRepository,resume:Bool,initialPermission:SearchPermission?=nil){
        _book=State(initialValue:book);_chapters=State(initialValue:chapters);_source=State(initialValue:source);_index=State(initialValue:initialIndex);_resume=State(initialValue:resume)
        self.transport=transport;self.cache=cache;self.repository=repository;self.initialPermission=initialPermission
    }
    var body:some View{
        ChapterReaderView(book:book,chapters:chapters,initialIndex:index,source:source,transport:transport,cache:cache,repository:repository,resume:resume,initialPermission:initialPermission,onSwitched:{new,items,newSource in
            book=new;chapters=items;source=newSource;index=new.chapterIndex;resume=true;generation=UUID()
        },onRechapter:{new,items in book=new;chapters=items;index=new.chapterIndex;resume=true;generation=UUID()}).id(generation)
    }
}
