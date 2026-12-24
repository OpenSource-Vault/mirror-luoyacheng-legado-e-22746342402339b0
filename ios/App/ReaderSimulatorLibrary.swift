// SPDX-License-Identifier: GPL-3.0-only
#if DEBUG && targetEnvironment(simulator)
import Foundation
import SigmaCore
import StorageCore

/// Isolated, generated test data. No source or network route is registered.
/// A relaunch with the same suite UUID must read the existing position.
enum ReaderSimulatorLibrary {
    static func make(_ id: UUID) -> SourceRepository {
        let root = URL.cachesDirectory.appendingPathComponent("ReaderUITests",isDirectory:true)
        let store = SQLiteSourceStore(file:root.appendingPathComponent(id.uuidString + ".sqlite"))
        do {
            let origin = "https://offline.example.test"
            let book = LibraryRecord(fields:["bookUrl":.string(origin+"/book"),"origin":.string(origin),
                                             "name":.string("海边的信"),"author":.string("测试书库")])
            if try store.book(id:book.id) == nil {
                let chapter = ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string(origin+"/1"),
                                                     "index":.integer(0),"title":.string("清晨的码头")])
                let body = (1...120).map { n in
                    "第 \(n) 封信。潮水退去的时候，石阶上留着一排小小的贝壳。渡船还没到，远处的灯塔在薄雾里亮了一下。"
                }.joined(separator:"\n\n")
                try store.addBookWithChapters(book,chapters:[chapter])
                let job = OfflineJob(bookID:book.id,origin:origin,urls:[chapter.url])
                try store.setOfflineJob(job)
                try store.saveOffline(OfflineChapter(title:chapter.title,text:body),chapter:chapter,job:job)
                try store.cancelOfflineJob(job)
            }
        } catch {
            assertionFailure("Could not prepare the isolated simulator library")
        }
        return SourceRepository(store:store)
    }
}
#endif
