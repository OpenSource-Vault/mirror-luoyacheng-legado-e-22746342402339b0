// SPDX-License-Identifier: GPL-3.0-only
import XCTest

/// Drive the same controls as a reader. URL scheme calls can return success
/// while a system confirmation dialog still obscures the entire interface.
final class ReaderNavigationTests: XCTestCase {
    @MainActor private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor private func application() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN"]
        return app
    }

    @MainActor func testTabsAndSearchReturn() {
        continueAfterFailure = false
        let app = application()
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        defer { app.terminate() }
        func control(_ title:String) -> XCUIElement {
            app.descendants(matching:.any).matching(NSPredicate(format:"label == %@",title)).firstMatch
        }
        func require(_ title:String) {
            let element = app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS %@",title)).firstMatch
            XCTAssertTrue(element.waitForExistence(timeout:15), "Missing \(title)\n\(app.debugDescription)")
        }
        require("导入书源文件")
        require("导入本地书籍")
        for (tab, expected, name) in [("发现","发现源分组","discover"),("订阅","订阅分组","feeds"),
                                       ("我的","书源管理","profile"),("书架","搜索书源","shelf")] {
            let item = control(tab)
            XCTAssertTrue(item.waitForExistence(timeout:10),app.debugDescription)
            item.tap()
            require(expected)
            capture(name)
        }
        control("搜索书源").tap()
        require("个已选书源")
        capture("search")
        XCTAssertFalse(control("发现").exists && control("发现").isHittable)
        app.navigationBars.buttons.firstMatch.tap()
        require("导入本地书籍")
        capture("back")
    }

    @MainActor func testBatchSurvivesNavigationAndProcessRestart() {
        continueAfterFailure = false
        let app = application()
        app.launchEnvironment["READER_UI_TEST_LIBRARY"] = UUID().uuidString
        app.launchEnvironment["READER_UI_TEST_BATCH"] = "hold"
        XCUIDevice.shared.orientation = .portrait
        defer { app.terminate() }
        func matching(_ label:String) -> XCUIElement {
            app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS %@",label)).firstMatch
        }
        func require(_ label:String) -> XCUIElement {
            let item = matching(label)
            XCTAssertTrue(item.waitForExistence(timeout:20),"Missing \(label)\n\(app.debugDescription)")
            return item
        }
        func openQueue() {
            XCTAssertTrue(app.wait(for:.runningForeground,timeout:20))
            let book = app.buttons.matching(NSPredicate(format:"label CONTAINS %@", "海上的灯塔")).firstMatch
            XCTAssertTrue(book.waitForExistence(timeout:20),app.debugDescription)
            require("更多").tap()
            require("缓存/导出").tap()
        }
        app.launch()
        openQueue()
        let resume = "继续全部未完成的批量下载（2 本）"
        require(resume).tap()
        _ = require("已保存 1/2 章")
        _ = require("暂停批量下载")
        app.navigationBars.buttons.firstMatch.tap()
        openQueue()
        _ = require("暂停批量下载")
        _ = require("已保存 1/2 章")
        capture("batch-return")
        app.terminate()
        app.launchEnvironment["READER_UI_TEST_BATCH"] = "finish"
        app.launch()
        openQueue()
        _ = require(resume)
        _ = require("已保存 1 / 2 章")
        capture("batch-reopened")
        require(resume).tap()
        _ = require("本次完成 2 本")
        XCTAssertFalse(matching(resume).exists)
        capture("batch-finished")
    }

    @MainActor func testOfflinePagingAndRestoration() {
        continueAfterFailure = false
        let app = application()
        app.launchEnvironment["READER_UI_TEST_LIBRARY"] = UUID().uuidString
        XCUIDevice.shared.orientation = .portrait
        defer {
            XCUIDevice.shared.orientation = .portrait
            app.terminate()
        }
        let page = app.descendants(matching:.any).matching(identifier:"reader.page").firstMatch
        func openBook() {
            app.launch()
            let book = app.buttons.matching(NSPredicate(format:"label CONTAINS %@", "海边的信")).firstMatch
            XCTAssertTrue(book.waitForExistence(timeout:20),app.debugDescription)
            book.tap()
            XCTAssertTrue(page.waitForExistence(timeout:20),app.debugDescription)
            XCTAssertFalse(page.label.isEmpty)
        }
        openBook()
        capture("page")
        let frame = page.frame
        let first = page.label
        let center = app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5))
        center.tap()
        let back = app.buttons.matching(identifier:"返回").firstMatch
        XCTAssertTrue(back.waitForExistence(timeout:10),app.debugDescription)
        capture("toolbar")
        XCTAssertEqual(page.label,first)
        XCTAssertEqual(page.frame,frame)
        center.tap()
        let hidden = XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == false"),object:back)
        XCTAssertEqual(XCTWaiter.wait(for:[hidden],timeout:10),.completed)
        XCTAssertEqual(page.label,first)
        XCTAssertEqual(page.frame,frame)
        app.coordinate(withNormalizedOffset:CGVector(dx:0.85,dy:0.5)).tap()
        let moved = app.descendants(matching:.any).matching(NSPredicate(format:"identifier == %@ AND label != %@", "reader.page",first)).firstMatch
        XCTAssertTrue(moved.waitForExistence(timeout:10))
        let second = moved.label
        XCTAssertFalse(second.isEmpty)
        capture("second-page")
        app.terminate()
        openBook()
        XCTAssertEqual(page.label,second)
        capture("reopened")
        // After termination the first accessibility snapshot can precede an
        // interactive window. Exercise the restored scene before rotating it.
        XCTAssertTrue(app.wait(for:.runningForeground,timeout:20))
        XCTAssertGreaterThan(app.frame.height,app.frame.width)
        let reopenedFrame = page.frame
        let reopenedCenter = app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5))
        reopenedCenter.tap()
        XCTAssertTrue(back.waitForExistence(timeout:10),app.debugDescription)
        XCTAssertEqual(page.frame,reopenedFrame)
        XCTAssertEqual(page.label,second)
        reopenedCenter.tap()
        let dismissed = XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == false"),object:back)
        XCTAssertEqual(XCTWaiter.wait(for:[dismissed],timeout:10),.completed)
        XCTAssertEqual(page.label,second)
        XCTAssertEqual(page.frame,reopenedFrame)
        XCUIDevice.shared.orientation = .landscapeLeft
        for _ in 0..<20 {
            if app.frame.width > app.frame.height { break }
            Thread.sleep(forTimeInterval:0.5)
        }
        XCTAssertGreaterThan(app.frame.width,app.frame.height)
        XCTAssertTrue(page.waitForExistence(timeout:10))
        XCTAssertFalse(page.label.isEmpty)
        capture("landscape")
        XCUIDevice.shared.orientation = .portrait
        for _ in 0..<20 {
            if app.frame.height > app.frame.width { break }
            Thread.sleep(forTimeInterval:0.5)
        }
        XCTAssertGreaterThan(app.frame.height,app.frame.width)
        let restored = XCTNSPredicateExpectation(predicate:NSPredicate(format:"label == %@",second),object:page)
        XCTAssertEqual(XCTWaiter.wait(for:[restored],timeout:10),.completed)
        XCTAssertEqual(page.label,second)
        capture("portrait")
        app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap()
        XCTAssertTrue(back.waitForExistence(timeout:10))
        back.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format:"label CONTAINS %@", "海边的信")).firstMatch.waitForExistence(timeout:10))
    }
}
