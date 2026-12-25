// SPDX-License-Identifier: GPL-3.0-only
import XCTest
import UIKit

/// Generated local fixtures exercise actual navigation and SQLite state. These
/// tests never press a network-refresh confirmation or load a remote article.
final class DiscoverSubscriptionNavigationTests:XCTestCase {
    @MainActor private func capture(_ name:String){
        let screenshot=XCTAttachment(screenshot:XCUIScreen.main.screenshot())
        screenshot.name=name;screenshot.lifetime = .keepAlways;add(screenshot)
    }
    @MainActor private func application()->XCUIApplication{
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN"]
        app.launchEnvironment["READER_UI_TEST_LIBRARY"]=UUID().uuidString
        app.launchEnvironment["READER_UI_TEST_DISCOVERY"]="1"
        return app
    }
    @MainActor private func requireID(_ id:String,in app:XCUIApplication)->XCUIElement{
        let item=app.descendants(matching:.any).matching(identifier:id).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout:15),"Missing \(id)\n\(app.debugDescription)")
        return item
    }
    @MainActor private func requireText(_ text:String,in app:XCUIApplication)->XCUIElement{
        let item=app.staticTexts.matching(NSPredicate(format:"label == %@",text)).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout:15),"Missing \(text)\n\(app.debugDescription)")
        return item
    }
    @MainActor private func chooseMenuItem(_ title:String,in app:XCUIApplication){
        let popover=app.popovers.firstMatch
        let query=popover.waitForExistence(timeout:2) ? popover.buttons:app.buttons
        let item=query.matching(NSPredicate(format:"label == %@",title)).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout:10),app.debugDescription)
        item.tap()
    }
    @MainActor private func mode(_ title:String,in app:XCUIApplication){
        // Native navigation glass exposes both the hosting container (Other)
        // and its Button with this identifier. Only the button is actionable.
        let button=app.buttons.matching(identifier:"discoverSubscription.mode").firstMatch
        XCTAssertTrue(button.waitForExistence(timeout:15),app.debugDescription)
        XCTAssertTrue(button.isEnabled && button.isHittable,app.debugDescription)
        button.tap()
        let popup=app.popovers.firstMatch
        XCTAssertTrue(popup.waitForExistence(timeout:10),app.debugDescription)
        chooseMenuItem(title,in:app)
        let changed=XCTNSPredicateExpectation(predicate:NSPredicate(format:"label == %@",title),object:button)
        XCTAssertEqual(XCTWaiter.wait(for:[changed],timeout:10),.completed,app.debugDescription)
    }
    @MainActor private func openHub(_ app:XCUIApplication){
        app.launch()
        let tab=app.tabBars.buttons["发现"]
        XCTAssertTrue(tab.waitForExistence(timeout:15),app.debugDescription)
        tab.tap()
        _=requireID("discoverSubscription.mode",in:app)
    }
    @MainActor private func back(_ app:XCUIApplication){
        let button=app.navigationBars.buttons.firstMatch
        XCTAssertTrue(button.waitForExistence(timeout:10),app.debugDescription)
        button.tap()
    }

    @MainActor func testModesKeepIndependentSourceFilters(){
        continueAfterFailure=false
        let app=application()
        defer{app.terminate()}
        openHub(app)
        let coast="discover.source.book:https://discovery.example.test/coast"
        let mountain="discover.source.book:https://discovery.example.test/mountain"
        _=requireID(coast,in:app)
        _=requireID(mountain,in:app)
        let search=app.searchFields.firstMatch
        search.tap();search.typeText("海岸\n")
        _=requireID(coast,in:app)
        XCTAssertFalse(app.descendants(matching:.any).matching(identifier:mountain).firstMatch.exists)
        capture("discovery-filter")
        mode("订阅",in:app)
        _=requireID("feeds.source.rss:https://feeds.example.test/coast",in:app)
        _=requireID("feeds.source.rss:https://feeds.example.test/mountain",in:app)
        let feedSearch=app.searchFields.firstMatch
        feedSearch.tap();feedSearch.typeText("山间\n")
        _=requireID("feeds.source.rss:https://feeds.example.test/mountain",in:app)
        mode("发现",in:app)
        _=requireID(coast,in:app)
        XCTAssertEqual(app.searchFields.firstMatch.value as? String,"海岸")
        XCTAssertFalse(app.descendants(matching:.any).matching(identifier:mountain).firstMatch.exists)
        mode("订阅",in:app)
        _=requireID("feeds.source.rss:https://feeds.example.test/mountain",in:app)
        XCTAssertEqual(app.searchFields.firstMatch.value as? String,"山间")
    }

    @MainActor func testDiscoveryOpensCategoryPageAndReturnsRepeatedly(){
        continueAfterFailure=false
        let app=application()
        defer{app.terminate()}
        openHub(app)
        for _ in 0..<2{
            requireID("discover.source.book:https://discovery.example.test/coast",in:app).tap()
            _=requireText("最新",in:app)
            _=requireText("完结",in:app)
            let tab=app.tabBars.buttons["发现"]
            XCTAssertFalse(tab.exists && tab.isHittable)
            back(app)
            _=requireID("discoverSubscription.mode",in:app)
        }
        requireID("discover.source.book:https://discovery.example.test/mountain",in:app).tap()
        _=requireText("短篇",in:app)
        _=requireText("长篇",in:app)
        XCTAssertFalse(app.staticTexts["最新"].exists)
        back(app)
        _=requireID("discoverSubscription.mode",in:app)
    }

    @MainActor func testSavedFeedArticleOpensWithoutPromptAndReturnsToCategory(){
        continueAfterFailure=false
        let app=application()
        defer{app.terminate()}
        openHub(app)
        _=requireID("discover.source.book:https://discovery.example.test/coast",in:app)
        mode("订阅",in:app)
        requireID("feeds.source.rss:https://feeds.example.test/coast",in:app).tap()
        _=requireText("海风与灯塔",in:app)
        XCTAssertEqual(app.alerts.count,0)
        requireText("海风与灯塔",in:app).tap()
        let body=requireID("feeds.article.body",in:app)
        XCTAssertTrue(body.label.contains("已经保存在本机的文章摘要"))
        _=requireID("feeds.article.loadFull",in:app)
        let favorite=app.buttons["收藏文章"]
        XCTAssertTrue(favorite.waitForExistence(timeout:10));favorite.tap()
        XCTAssertTrue(app.buttons["取消收藏"].waitForExistence(timeout:10))
        back(app)
        requireID("feeds.categories",in:app).tap()
        capture("rss-categories")
        chooseMenuItem("往期",in:app)
        capture("rss-archive")
        requireText("山路与晨光",in:app).tap()
        _=requireID("feeds.article.body",in:app)
        back(app)
        _=requireText("山路与晨光",in:app)
        back(app)
        _=requireID("discoverSubscription.mode",in:app)
        let favorites=app.buttons["订阅收藏"]
        XCTAssertTrue(favorites.waitForExistence(timeout:10));favorites.tap()
        _=requireText("海风与灯塔",in:app)
    }
}
