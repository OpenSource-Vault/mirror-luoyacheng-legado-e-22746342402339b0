// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UIKit
import SourceCore
import StorageCore
import BookSearchCore
import WebLoginCore

enum DiscoverSubscriptionMode:String,CaseIterable,Identifiable {
    case discover,subscriptions
    var id:String{rawValue}
    var title:String{self == .discover ? "发现":"订阅"}
    var symbol:String{self == .discover ? "safari":"newspaper"}
}

/// The two modes keep independent filters and completed category/icon caches.
/// In-flight requests belong to the visible destination and stop when it leaves.
@MainActor final class ExploreBrowseState:ObservableObject {
    @Published var keyword=""
    @Published var sourceGroup:String?
    private var cached:[String:(source:SourceDocument,categories:[ExploreCategory])]=[:]

    func categories(for source:SourceDocument)->[ExploreCategory]?{
        guard let value=cached[source.id],value.source==source else{return nil}
        return value.categories
    }
    func save(_ categories:[ExploreCategory],for source:SourceDocument){
        if cached.count>=32,cached[source.id]==nil{cached.removeAll()}
        cached[source.id]=(source,categories)
    }
    func invalidate(_ id:String){cached.removeValue(forKey:id)}
    func reconcile(_ sources:[SourceDocument]){
        cached=cached.filter{entry in sources.contains(entry.value.source)}
    }
}

@MainActor final class SubscriptionBrowseState:ObservableObject {
    @Published var keyword=""
    @Published var sourceGroup:String?
    @Published var icons:[String:UIImage]=[:]
}

/// Used inside the main tab's NavigationStack, never inside another stack here.
@MainActor struct DiscoverSubscriptionHub:View {
    @Binding var records:[SourceDocument]
    let transport:AnonymousSearchTransport
    let repository:SourceRepository
    let loginRegistry:LoginRegistry
    var initialMode:DiscoverSubscriptionMode
    var showDiscovery:Bool
    var showSubscriptions:Bool
    @AppStorage("reader.discoveryHub.mode") private var modeRaw="discover"
    @StateObject private var discoveryState=ExploreBrowseState()
    @StateObject private var subscriptionState=SubscriptionBrowseState()

    init(records:Binding<[SourceDocument]>,transport:AnonymousSearchTransport,repository:SourceRepository,
         loginRegistry:LoginRegistry,initialMode:DiscoverSubscriptionMode = .discover,
         showDiscovery:Bool=true,showSubscriptions:Bool=true){
        _records=records;self.transport=transport;self.repository=repository;self.loginRegistry=loginRegistry
        self.initialMode=initialMode;self.showDiscovery=showDiscovery;self.showSubscriptions=showSubscriptions
        _modeRaw=AppStorage(wrappedValue:initialMode.rawValue,"reader.discoveryHub.mode")
    }
    private var mode:DiscoverSubscriptionMode{
        get{DiscoverSubscriptionMode(rawValue:modeRaw) ?? .discover}
        nonmutating set{modeRaw=newValue.rawValue}
    }
    private var modes:[DiscoverSubscriptionMode]{
        DiscoverSubscriptionMode.allCases.filter{$0 == .discover ? showDiscovery:showSubscriptions}
    }
    var body:some View{
        Group{
            if modes.isEmpty{
                ContentUnavailableView("发现与订阅已隐藏",systemImage:"safari")
            }else if mode == .discover{
                ExploreView(records:$records,transport:transport,repository:repository,loginRegistry:loginRegistry,
                            browseState:discoveryState,showsNavigationTitle:modes.count==1)
            }else{
                OriginalRSSHomeView(sources:$records,repository:repository,transport:transport,loginRegistry:loginRegistry,
                                    browseState:subscriptionState,showsNavigationTitle:modes.count==1)
            }
        }
        .navigationTitle(modes.count==1 ? mode.title:"")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar{
            if modes.count>1{ToolbarItem(placement:.topBarLeading){
                ReaderAnchoredMenu(title:mode.title,symbol:"chevron.down",showTitle:true,width:220){
                    ForEach(modes){item in
                        ReaderMenuButton(title:item.title,symbol:item.symbol,selected:mode==item){mode=item}
                    }
                }.font(.headline).accessibilityIdentifier("discoverSubscription.mode")
            }}
        }
        .onChange(of:showDiscovery){_,_ in normalizeMode()}
        .onChange(of:showSubscriptions){_,_ in normalizeMode()}
        .onChange(of:modeRaw){_,_ in normalizeMode()}
        .onChange(of:initialMode){_,value in if modes.contains(value){mode=value}}
        .onAppear{normalizeMode()}
    }
    private func normalizeMode(){if !modes.contains(mode),let first=modes.first{mode=first}}
}

/// Inline filters keep the mode picker and management actions visible while
/// searching. The native navigation-bar search presentation hides both.
@MainActor struct SourceFilterField:UIViewRepresentable{
    @Binding var text:String
    let prompt:String
    func makeCoordinator()->Coordinator{Coordinator(text:$text)}
    func makeUIView(context:Context)->UISearchBar{
        let bar=UISearchBar()
        bar.searchBarStyle = .minimal
        bar.autocapitalizationType = .none
        bar.autocorrectionType = .no
        bar.delegate=context.coordinator
        return bar
    }
    func updateUIView(_ bar:UISearchBar,context:Context){
        context.coordinator.text=$text
        bar.placeholder=prompt
        if bar.searchTextField.markedTextRange==nil,bar.text != text{bar.text=text}
    }
    static func dismantleUIView(_ bar:UISearchBar,coordinator:Coordinator){
        bar.delegate=nil
        bar.resignFirstResponder()
    }
    @MainActor final class Coordinator:NSObject,UISearchBarDelegate{
        var text:Binding<String>
        init(text:Binding<String>){self.text=text}
        func searchBar(_ searchBar:UISearchBar,textDidChange searchText:String){
            if searchBar.searchTextField.markedTextRange==nil{text.wrappedValue=searchText}
        }
        func searchBarSearchButtonClicked(_ searchBar:UISearchBar){
            text.wrappedValue=searchBar.text ?? ""
            searchBar.resignFirstResponder()
        }
    }
}
