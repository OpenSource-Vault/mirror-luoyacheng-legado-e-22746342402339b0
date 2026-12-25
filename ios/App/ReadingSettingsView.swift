// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import TypographyCore
import ContentCore

/// The app and the reader share the same pages and controls. An embedded entry
/// participates in its parent's stack instead of presenting another sheet.
@MainActor struct ReadingSettingsView:View{
    @Binding var preferences:ReadingPreferences
    @Binding var conversion:ChineseConversion
    var embedded=false
    init(preferences:Binding<ReadingPreferences>,conversion:Binding<ChineseConversion> = .constant(.original),embedded:Bool=false){
        _preferences=preferences;_conversion=conversion;self.embedded=embedded
    }
    @Environment(\.dismiss) private var dismiss
    @AppStorage("reader.cleanup.v1") private var cleanupData=Data()
    @AppStorage("reader.ccssne.replaceEnabled") private var replaceEnabled=true
    @AppStorage("reader.ccssne.removeDuplicateTitle") private var removeDuplicateTitle=false
    @State private var cleanup=CleanupPreferences()
    @AppStorage("reader.brightness") private var brightness:Double=1
    @State private var initialized=false
    var body:some View{
        Group{
            if embedded{root}else{NavigationStack{root}}
        }
        .task{
            if !initialized{initialized=true;if let decoded=try? JSONDecoder().decode(CleanupPreferences.self,from:cleanupData){cleanup=decoded}}
        }
        .onChange(of:cleanup){_,value in if initialized,let data=try? JSONEncoder().encode(value){cleanupData=data}}
    }
    private var root:some View{
        screen(.root).navigationDestination(for:ReaderLayoutRoute.self){screen($0)}
    }
    private func screen(_ route:ReaderLayoutRoute)->some View{
        ReaderLayoutSettingsContent(route:route,preferences:$preferences,conversion:$conversion,
                                    cleanup:$cleanup,replaceEnabled:$replaceEnabled,removeDuplicateTitle:$removeDuplicateTitle,
                                    brightness:$brightness,onClose:embedded ? nil:{preferences=preferences.validated;dismiss()})
    }
}
