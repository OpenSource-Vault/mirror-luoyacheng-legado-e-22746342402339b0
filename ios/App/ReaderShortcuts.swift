// SPDX-License-Identifier: GPL-3.0-only
import AppIntents
import Foundation
import SourceCore

struct OpenReaderShelfIntent:AppIntent{
    static var title:LocalizedStringResource="打开阅读书架"
    static var description=IntentDescription("打开阅读 App 的书架，不读取或发送书籍内容。")
    static var openAppWhenRun=true
    @MainActor func perform()async throws->some IntentResult{
        UserDefaults.standard.set(UUID().uuidString,forKey:"reader.openShelfIntent.v1")
        return .result()
    }
}
struct ReaderShortcuts:AppShortcutsProvider{
    static var appShortcuts:[AppShortcut]{
        AppShortcut(intent:OpenReaderShelfIntent(),phrases:["打开\(.applicationName)书架"],shortTitle:"打开书架",systemImageName:"books.vertical")
    }
}
