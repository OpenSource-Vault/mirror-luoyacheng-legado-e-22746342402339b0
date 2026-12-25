// SPDX-License-Identifier: GPL-3.0-only
import XCTest
import UIKit
import CryptoKit

/// Drive the same controls as a reader. URL scheme calls can return success
/// while a system confirmation dialog still obscures the entire interface.
final class ReaderNavigationTests: XCTestCase {
    @MainActor private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // Only used with the light, generated samples. Accessibility can expose a
    // link before WebKit paints it, or all text while the overlay clips lines.
    @MainActor private func visibleTextBands(_ element:XCUIElement)->Int {
        guard let image=element.screenshot().image.cgImage,image.width>0 else{return 0}
        let width=480,height=max(1,image.height*width/image.width)
        guard let context=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,
                                    bytesPerRow:width,space:CGColorSpaceCreateDeviceGray(),
                                    bitmapInfo:CGImageAlphaInfo.none.rawValue),
              let pixels=context.data?.assumingMemoryBound(to:UInt8.self) else{return 0}
        defer { withExtendedLifetime(context) {} }
        context.draw(image,in:CGRect(x:0,y:0,width:CGFloat(width),height:CGFloat(height)))
        var bands=0,lastRow = -10
        for y in 0..<height {
            var ink=0
            for x in 10..<(width-10) where pixels[y*width+x]<145 {ink+=1}
            if ink<10 {continue}
            if y-lastRow>4 {bands+=1}
            lastRow=y
        }
        return bands
    }

    @MainActor private func requirePaint(_ element:XCUIElement,minimumBands:Int){
        let limit=Date().addingTimeInterval(12)
        var bands=visibleTextBands(element)
        while bands<minimumBands && Date()<limit {
            Thread.sleep(forTimeInterval:0.25)
            bands=visibleTextBands(element)
        }
        XCTAssertGreaterThanOrEqual(bands,minimumBands,"Missing visible rows in generated sample")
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
        for (tab, expected, name) in [("发现","发现源分组","discover"),("统计","阅读统计","statistics"),
                                       ("搜索","搜索","search-root"),("设置","书源管理","settings"),("书架","搜索书源","shelf")] {
            let item = app.tabBars.buttons.matching(NSPredicate(format:"label == %@",tab)).firstMatch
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

    @MainActor private func element(_ title:String,in app:XCUIApplication) -> XCUIElement {
        app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS %@",title)).firstMatch
    }

    @MainActor @discardableResult private func require(_ title:String,in app:XCUIApplication) -> XCUIElement {
        let item=element(title,in:app)
        XCTAssertTrue(item.waitForExistence(timeout:20),"Missing \(title)\n\(app.debugDescription)")
        return item
    }

    @MainActor private func closeReadingSettings(in app:XCUIApplication){
        let close=app.buttons.matching(identifier:"reader.layout.close").firstMatch
        XCTAssertTrue(close.waitForExistence(timeout:10),app.debugDescription)
        XCTAssertTrue(close.isHittable,app.debugDescription)
        close.tap()
        let gone=XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == false"),object:close)
        XCTAssertEqual(XCTWaiter.wait(for:[gone],timeout:10),.completed,app.debugDescription)
    }

    @MainActor private func openQueue(_ app:XCUIApplication) {
        app.launch()
        XCTAssertTrue(app.wait(for:.runningForeground,timeout:20))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format:"label CONTAINS %@", "海上的灯塔")).firstMatch.waitForExistence(timeout:20))
        require("更多",in:app).tap()
        require("缓存/导出",in:app).tap()
    }

    @MainActor func testStopSlowSourceThenResubmitAndReturnFromDetail() {
        continueAfterFailure=false
        let app=application()
        app.launchEnvironment["READER_UI_TEST_LIBRARY"]=UUID().uuidString
        app.launchEnvironment["READER_UI_TEST_SEARCH"]="1"
        XCUIDevice.shared.orientation = .portrait
        defer{app.terminate()}
        app.launch()
        let tab=app.tabBars.buttons.matching(NSPredicate(format:"label == %@","搜索")).firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout:15));tab.tap()
        require("2 个已选书源",in:app)
        let field=app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout:10),app.debugDescription)
        field.tap();field.typeText("1\n")
        require("已完成的旧书",in:app)
        let stop=app.buttons.matching(identifier:"reader.search.stop").firstMatch
        XCTAssertTrue(stop.waitForExistence(timeout:10),app.debugDescription)
        stop.tap()
        require("搜索已停止",in:app)
        require("已完成的旧书",in:app)
        capture("search-stopped")
        field.tap();field.typeText("2\n")
        func checkResults(){
            require("搜索结束 · 2 条结果",in:app)
            require("山谷新集",in:app)
            require("海岸新集",in:app)
            XCTAssertFalse(stop.exists)
            XCTAssertFalse(element("迟到的旧书",in:app).exists)
            XCTAssertFalse(element("已完成的旧书",in:app).exists)
        }
        checkResults()
        require("海岸新集",in:app).tap()
        require("2 章",in:app)
        capture("search-resubmitted-detail")
        app.navigationBars.buttons.firstMatch.tap()
        checkResults()
        capture("search-resubmitted-return")
    }

    @MainActor private func reveal(_ item:XCUIElement,in app:XCUIApplication){
        for _ in 0..<4 {
            if item.waitForExistence(timeout:2) && item.isHittable{return}
            app.swipeUp()
        }
        XCTAssertTrue(item.exists && item.isHittable,app.debugDescription)
    }

    @MainActor func testThemeModeAndSixDetailPages(){
        continueAfterFailure=false
        let app=application()
        app.launchEnvironment["READER_UI_TEST_LIBRARY"]=UUID().uuidString
        XCUIDevice.shared.orientation = .portrait
        defer{app.terminate()}
        let mode=app.buttons.matching(identifier:"theme.mode.dark").firstMatch
        func open(){
            app.launch()
            let settings=app.tabBars.buttons["设置"]
            XCTAssertTrue(settings.waitForExistence(timeout:15));settings.tap()
            let theme=element("主题设置",in:app)
            reveal(theme,in:app);theme.tap()
            XCTAssertTrue(mode.waitForExistence(timeout:15))
        }
        open()
        for (title,content) in [("应用图标","默认图标"),("界面字号","阅读，让文字更清晰"),("默认封面","未提供封面时使用"),
                                ("主题列表","默认主题"),("白天主题","白天外观预览"),("夜间主题","夜间外观预览")] {
            let row=element(title,in:app)
            reveal(row,in:app);row.tap()
            require(content,in:app)
            if title=="白天主题" || title=="夜间主题"{capture(title=="白天主题" ? "theme-day":"theme-night")}
            app.navigationBars.buttons.firstMatch.tap()
            XCTAssertTrue(mode.waitForExistence(timeout:10))
        }
        if !mode.isHittable {app.swipeDown()}
        mode.tap()
        XCTAssertTrue(mode.isSelected)
        capture("theme-mode-dark")
        app.terminate();open()
        XCTAssertTrue(mode.isSelected)
        capture("theme-mode-reopened")
        app.buttons.matching(identifier:"theme.mode.system").firstMatch.tap()
    }

    @MainActor func testNightPaperRoundTripAndPagePreview(){
        continueAfterFailure=false
        let app=application()
        app.launchEnvironment["READER_UI_TEST_LIBRARY"]=UUID().uuidString
        XCUIDevice.shared.orientation = .portrait
        defer{app.terminate()}
        let paper=app.buttons.matching(identifier:"reader.paper.green").firstMatch
        let page=app.descendants(matching:.any).matching(identifier:"reader.page").firstMatch
        func open(){
            app.launch();require("海边的信",in:app).tap()
            XCTAssertTrue(page.waitForExistence(timeout:20))
            page.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap()
            require("界面",in:app).tap()
            require("阅读背景",in:app)
        }
        func toggleNight(){
            let night=app.switches.matching(identifier:"reader.layout.night").firstMatch
            reveal(night,in:app)
            night.coordinate(withNormalizedOffset:CGVector(dx:0.92,dy:0.5)).tap()
        }
        open()
        require("阅读背景",in:app).tap()
        reveal(paper,in:app);paper.tap()
        XCTAssertTrue(paper.isSelected)
        capture("reader-paper-green")
        let preview=app.descendants(matching:.any).matching(identifier:"reader.layout.preview").firstMatch
        if !preview.isHittable {app.swipeDown()}
        XCTAssertTrue(preview.waitForExistence(timeout:10));preview.tap()
        XCTAssertTrue(app.navigationBars["整页预览"].waitForExistence(timeout:10),app.debugDescription)
        capture("reader-full-preview")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(paper.waitForExistence(timeout:10))
        app.navigationBars.buttons.firstMatch.tap()
        toggleNight()
        closeReadingSettings(in:app)
        XCTAssertTrue(page.waitForExistence(timeout:10))
        app.terminate();open()
        require("阅读背景",in:app).tap()
        let dark=app.buttons.matching(identifier:"reader.paper.dark").firstMatch
        reveal(dark,in:app);XCTAssertTrue(dark.isSelected)
        app.navigationBars.buttons.firstMatch.tap()
        toggleNight()
        require("阅读背景",in:app).tap()
        reveal(paper,in:app);XCTAssertTrue(paper.isSelected)
    }

    @MainActor func testSelectedRulesAndSpeechEnginesKeepToolbarActions(){
        continueAfterFailure=false
        let app=application()
        app.launchEnvironment["READER_UI_TEST_LIBRARY"]=UUID().uuidString
        app.launchEnvironment["READER_UI_TEST_RULES"]="1"
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        defer{app.terminate()}
        let settings=app.tabBars.buttons["设置"]
        XCTAssertTrue(settings.waitForExistence(timeout:15));settings.tap()
        for (page,menu) in [("TXT 目录规则","规则管理"),("字典规则","字典管理")]{
            require(page,in:app).tap()
            let all=app.buttons["全选"]
            XCTAssertTrue(all.waitForExistence(timeout:10),app.debugDescription);all.tap()
            let toolbar=app.buttons[menu]
            XCTAssertTrue(toolbar.waitForExistence(timeout:10));toolbar.tap()
            let export=app.buttons["导出选中"]
            XCTAssertTrue(export.waitForExistence(timeout:10),app.debugDescription)
            XCTAssertTrue(export.isEnabled)
            capture(page=="字典规则" ? "dictionary-multi":"toc-multi")
            app.buttons["帮助"].tap()
            let ok=app.alerts.buttons["确定"]
            XCTAssertTrue(ok.waitForExistence(timeout:10));ok.tap()
            XCTAssertTrue(app.buttons["取消全选"].waitForExistence(timeout:10))
            app.navigationBars.buttons.firstMatch.tap()
        }
        require("TTS 管理",in:app).tap()
        require("海风测试语音",in:app).tap()
        app.buttons["引擎管理"].tap()
        let edit=app.buttons["编辑选中引擎"]
        XCTAssertTrue(edit.waitForExistence(timeout:10));XCTAssertTrue(edit.isEnabled)
        XCTAssertTrue(app.buttons["导出选中"].isEnabled)
        capture("speech-menu")
        edit.tap()
        XCTAssertTrue(app.navigationBars["编辑引擎"].waitForExistence(timeout:10))
        XCTAssertTrue(app.textFields.matching(NSPredicate(format:"value == %@","海风测试语音")).firstMatch.exists)
        app.navigationBars.buttons.firstMatch.tap()
        require("松林测试语音",in:app).tap()
        require("已选择 2 个引擎",in:app)

        // The app uses a fresh UserDefaults suite for this generated fixture.
        // Cancel the batch first, then delete only the second row.
        let batch=app.buttons.matching(identifier:"speech.deleteSelection").firstMatch
        XCTAssertTrue(batch.waitForExistence(timeout:10))
        batch.tap()
        let popup=app.popovers.firstMatch
        func confirm(_ message:String,action:String){
            XCTAssertTrue(popup.waitForExistence(timeout:10),app.debugDescription)
            XCTAssertTrue(popup.staticTexts.matching(NSPredicate(format:"label == %@",message)).firstMatch.waitForExistence(timeout:10),app.debugDescription)
            let button=popup.buttons.matching(NSPredicate(format:"label == %@",action)).firstMatch
            XCTAssertTrue(button.waitForExistence(timeout:10))
            button.tap()
            let closed=XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == false"),object:popup)
            XCTAssertEqual(XCTWaiter.wait(for:[closed],timeout:10),.completed)
        }
        confirm("删除所选 2 个引擎？",action:"取消")
        require("已选择 2 个引擎",in:app)
        let second=app.buttons.matching(identifier:"speech.deletePreset").element(boundBy:1)
        XCTAssertTrue(second.waitForExistence(timeout:10))
        second.tap()
        confirm("删除“松林测试语音”？",action:"删除")
        require("已选择 1 个引擎",in:app)
        require("海风测试语音",in:app)
        XCTAssertFalse(element("松林测试语音",in:app).exists)
        capture("speech-delete-one")
    }

    @MainActor func testShelfHistoryResumesAndReturnsToTheRecord() {
        continueAfterFailure=false
        let app=application()
        app.launchEnvironment["READER_UI_TEST_LIBRARY"]=UUID().uuidString
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        defer{app.terminate()}
        let page=app.descendants(matching:.any).matching(identifier:"reader.page").firstMatch
        let close=app.buttons.matching(identifier:"reader.close").firstMatch
        func closeBook(){
            app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap()
            XCTAssertTrue(close.waitForExistence(timeout:10),app.debugDescription)
            close.tap()
            let gone=XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == false"),object:page)
            XCTAssertEqual(XCTWaiter.wait(for:[gone],timeout:10),.completed)
        }
        require("海边的信",in:app).tap()
        XCTAssertTrue(page.waitForExistence(timeout:20))
        let first=page.label
        app.coordinate(withNormalizedOffset:CGVector(dx:0.85,dy:0.5)).tap()
        let moved=XCTNSPredicateExpectation(predicate:NSPredicate(format:"label != %@",first),object:page)
        XCTAssertEqual(XCTWaiter.wait(for:[moved],timeout:10),.completed)
        let expected=page.label
        XCTAssertFalse(expected.isEmpty)
        closeBook()
        require("更多",in:app).tap()
        require("阅读历史",in:app).tap()
        let resume=app.buttons.matching(identifier:"reader.history.resume").firstMatch
        XCTAssertTrue(resume.waitForExistence(timeout:15),app.debugDescription)
        XCTAssertTrue(resume.label.contains("海边的信"))
        resume.tap()
        XCTAssertTrue(page.waitForExistence(timeout:20),app.debugDescription)
        XCTAssertEqual(page.label,expected)
        // Start on page two and drag the UIKit thumb, then return to history
        // and resume again. The slider and the persisted page must agree.
        app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap()
        let slider=app.sliders["reader.progress"]
        XCTAssertTrue(slider.waitForExistence(timeout:10),app.debugDescription)
        XCTAssertTrue(slider.isEnabled && slider.isHittable)
        slider.adjust(toNormalizedSliderPosition:0.6)
        let jumped=XCTNSPredicateExpectation(predicate:NSPredicate(format:"label != %@",expected),object:page)
        XCTAssertEqual(XCTWaiter.wait(for:[jumped],timeout:10),.completed,app.debugDescription)
        let jumpedPage=page.label
        XCTAssertFalse(jumpedPage.isEmpty)
        capture("history-slider")
        XCTAssertTrue(close.isHittable)
        close.tap()
        let dismissed=XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == false"),object:page)
        XCTAssertEqual(XCTWaiter.wait(for:[dismissed],timeout:10),.completed)
        XCTAssertTrue(resume.waitForExistence(timeout:10))
        XCTAssertTrue(resume.isHittable)
        resume.tap()
        XCTAssertTrue(page.waitForExistence(timeout:20))
        XCTAssertEqual(page.label,jumpedPage)
        closeBook()
        XCTAssertTrue(resume.waitForExistence(timeout:10))
        XCTAssertTrue(resume.isHittable)
        capture("history-return")
    }

    @MainActor func testGroupDownloadsEachCurrentChapterWithoutTouchingAnotherQueue() {
        continueAfterFailure=false
        let app=application()
        app.launchEnvironment["READER_UI_TEST_LIBRARY"]=UUID().uuidString
        app.launchEnvironment["READER_UI_TEST_BATCH"]="group"
        XCUIDevice.shared.orientation = .portrait
        defer { app.terminate() }
        openQueue(app)
        let other="继续全部未完成的批量下载（1 本）"
        require(other,in:app)
        let groups=app.descendants(matching:.any).matching(identifier:"batch.groups").firstMatch
        XCTAssertTrue(groups.waitForExistence(timeout:10),app.debugDescription)
        groups.tap()
        require("海岸",in:app).tap()
        require("已选 0 / 2 本",in:app)
        XCTAssertFalse(element(other,in:app).exists)
        XCTAssertFalse(element("山里的车站",in:app).exists)
        app.descendants(matching:.any).matching(identifier:"batch.selectAll").firstMatch.tap()
        require("已选 2 / 2 本",in:app)
        capture("batch-group")
        app.descendants(matching:.any).matching(identifier:"batch.downloadMenu").firstMatch.tap()
        require("从当前章节下载",in:app).tap()
        require("开始下载",in:app).tap()
        require("本次完成 2 本",in:app)
        require("已保存 3 / 4 章",in:app)
        require("已保存 2 / 4 章",in:app)
        capture("batch-current")
        require("显示全部书籍",in:app).tap()
        require(other,in:app)
        require("山里的车站",in:app)
        require("已保存 0 / 4 章",in:app)
        capture("batch-unaffected")
    }

    @MainActor func testExhaustedQuotaExplainsHoldAndKeepsProgress() {
        continueAfterFailure=false
        let app=application()
        app.launchEnvironment["READER_UI_TEST_LIBRARY"]=UUID().uuidString
        app.launchEnvironment["READER_UI_TEST_BATCH"]="quota"
        XCUIDevice.shared.orientation = .portrait
        defer { app.terminate() }
        openQueue(app)
        let resume="继续全部未完成的批量下载（2 本）"
        require(resume,in:app).tap()
        require("书源请求次数已达上限",in:app)
        require("后可点继续下载",in:app)
        require("2 本因书源限制暂停，进度已保留",in:app)
        require("已保存 1 / 2 章",in:app)
        let button=app.descendants(matching:.any).matching(identifier:"batch.resume").firstMatch
        XCTAssertTrue(button.waitForExistence(timeout:10))
        XCTAssertFalse(button.isEnabled)
        capture("quota-paused")
        app.navigationBars.buttons.firstMatch.tap()
        require("更多",in:app).tap()
        require("缓存/导出",in:app).tap()
        require("书源请求次数已达上限",in:app)
        XCTAssertFalse(button.isEnabled)
        app.terminate()
        app.launchEnvironment["READER_UI_TEST_BATCH"]="finish"
        openQueue(app)
        let again=require(resume,in:app)
        XCTAssertTrue(again.isEnabled)
        require("已保存 1 / 2 章",in:app)
        XCTAssertFalse(element("书源请求次数已达上限",in:app).exists)
        capture("quota-reopened")
        again.tap()
        require("本次完成 2 本",in:app)
        capture("quota-finished")
    }

    @MainActor func testCreatePauseResumeAndCancelBatchKeepsDownloadedChapter() {
        continueAfterFailure = false
        let app = application()
        app.launchEnvironment["READER_UI_TEST_LIBRARY"] = UUID().uuidString
        app.launchEnvironment["READER_UI_TEST_BATCH"] = "create"
        XCUIDevice.shared.orientation = .portrait
        defer { app.terminate() }
        func control(_ label:String) -> XCUIElement {
            app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS %@",label)).firstMatch
        }
        func require(_ label:String) -> XCUIElement {
            let element = control(label)
            XCTAssertTrue(element.waitForExistence(timeout:20),app.debugDescription)
            return element
        }
        func openQueue() {
            app.launch()
            XCTAssertTrue(app.wait(for:.runningForeground,timeout:20))
            let book = app.buttons.matching(NSPredicate(format:"label CONTAINS %@", "海上的灯塔")).firstMatch
            XCTAssertTrue(book.waitForExistence(timeout:20),app.debugDescription)
            require("更多").tap()
            require("缓存/导出").tap()
        }
        let resume = "继续全部未完成的批量下载（2 本）"
        let paused = "批量下载已暂停，已保存章节会自动跳过"
        let saved = "已保存 1 / 2 章"
        openQueue()
        let selectAll = app.descendants(matching:.any).matching(identifier:"batch.selectAll").firstMatch
        XCTAssertTrue(selectAll.waitForExistence(timeout:20),app.debugDescription)
        XCTAssertFalse(control(resume).exists)
        selectAll.tap()
        let download = app.descendants(matching:.any).matching(identifier:"batch.downloadMenu").firstMatch
        XCTAssertTrue(download.waitForExistence(timeout:10) && download.isEnabled,app.debugDescription)
        download.tap()
        require("下载整本").tap()
        require("开始下载").tap()
        _ = require("本次已保存 1 / 2 章")
        capture("batch-created")
        require("暂停批量下载").tap()
        _ = require(paused)
        _ = require(saved)
        capture("batch-paused")
        require(resume).tap()
        _ = require("本次已保存 1 / 2 章")
        require("暂停批量下载").tap()
        _ = require(paused)
        require("取消批量任务").tap()
        require("取消任务并保留下载").tap()
        _ = require("已取消所列批量任务，保留已下载章节")
        let cleared = XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == false"),object:control(resume))
        XCTAssertEqual(XCTWaiter.wait(for:[cleared],timeout:10),.completed)
        _ = require(saved)
        capture("batch-cancelled")
        app.terminate()
        openQueue()
        _ = require(saved)
        XCTAssertFalse(control(resume).exists)
        XCTAssertFalse(control("取消批量任务").exists)
        XCTAssertFalse(control("批量任务详情").exists)
        capture("batch-cancelled-reopened")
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

    private struct Viewport {
        let chapter:Int
        let y:Double
        let font:Double
        let line:Range<Int>
    }

    @MainActor func testScrollReflowRotationAndAdjacentChapterReturn() throws {
        continueAfterFailure=false
        let app=application()
        app.launchEnvironment["READER_UI_TEST_LIBRARY"]=UUID().uuidString
        app.launchEnvironment["READER_UI_TEST_SCROLL"]="reflow"
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait;app.terminate() }

        func viewport(_ chapter:Int) throws -> Viewport {
            let prefix="reader.reflow.\(chapter)."
            let text=app.descendants(matching:.any).matching(NSPredicate(format:"identifier BEGINSWITH %@",prefix)).firstMatch
            XCTAssertTrue(text.waitForExistence(timeout:20),app.debugDescription)
            let numbers=text.identifier.dropFirst(prefix.count).split(separator:".").compactMap { Int($0) }
            guard numbers.count==4,numbers[2]<numbers[3] else {
                throw NSError(domain:"Bad TextKit viewport \(text.identifier)",code:1)
            }
            return Viewport(chapter:chapter,y:Double(numbers[0])/100,font:Double(numbers[1])/100,line:numbers[2]..<numbers[3])
        }
        func launchBook() {
            app.launch()
            XCTAssertTrue(app.wait(for:.runningForeground,timeout:20))
            let book=app.buttons.matching(NSPredicate(format:"label CONTAINS %@", "海边的信")).firstMatch
            XCTAssertTrue(book.waitForExistence(timeout:20),app.debugDescription)
            book.tap()
        }
        func drag(_ end:CGFloat) {
            let start=app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.75))
            let destination=app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:end))
            start.press(forDuration:0.08,thenDragTo:destination,withVelocity:.slow,thenHoldForDuration:0.3)
        }
        func menuAction(_ label:String) {
            app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap()
            let control=app.buttons.matching(NSPredicate(format:"label == %@",label)).firstMatch
            XCTAssertTrue(control.waitForExistence(timeout:10) && control.isEnabled,app.debugDescription)
            XCTAssertTrue(control.isHittable,app.debugDescription)
            if label=="下一章"{
                XCTAssertEqual(control.identifier,"reader.nextChapter")
                XCTAssertGreaterThanOrEqual(control.frame.height,44)
                XCTAssertGreaterThanOrEqual(control.frame.width,44)
            }
            control.tap()
        }
        func rotate(_ orientation:UIDeviceOrientation) {
            XCUIDevice.shared.orientation=orientation
            for _ in 0..<24 {
                if (orientation == .portrait ? app.frame.height>app.frame.width : app.frame.width>app.frame.height) { break }
                Thread.sleep(forTimeInterval:0.5)
            }
            if orientation == .portrait { XCTAssertGreaterThan(app.frame.height,app.frame.width) }
            else { XCTAssertGreaterThan(app.frame.width,app.frame.height) }
        }
        func compare(_ expected:Viewport) throws {
            let actual=try viewport(expected.chapter)
            XCTAssertEqual(actual.font,expected.font,accuracy:0.01)
            XCTAssertEqual(actual.y,expected.y,accuracy:0.5)
            XCTAssertEqual(actual.line,expected.line)
        }

        launchBook()
        XCTAssertEqual(try viewport(1).y,0,accuracy:0.5)
        drag(0.29)
        let original=try viewport(1)
        XCTAssertGreaterThan(original.y,100)
        XCTAssertGreaterThan(original.line.lowerBound,0)
        capture("reflow-start")
        menuAction("界面")
        require("字体与排版",in:app).tap()
        let plus=app.buttons.matching(NSPredicate(format:"label == %@", "增加字号")).firstMatch
        XCTAssertTrue(plus.waitForExistence(timeout:15),app.debugDescription)
        plus.tap()
        plus.tap()
        capture("reflow-size")
        XCTAssertFalse(app.buttons.matching(identifier:"reader.layout.close").firstMatch.exists)
        app.navigationBars.buttons.firstMatch.tap()
        require("其他设置",in:app)
        closeReadingSettings(in:app)
        let adjusted=try viewport(1)
        XCTAssertEqual(adjusted.font,original.font+1,accuracy:0.01)
        XCTAssertTrue(adjusted.line.contains(original.line.lowerBound),"\(original) -> \(adjusted)")
        capture("reflow-adjusted")
        rotate(.landscapeLeft)
        let wide=try viewport(1)
        XCTAssertTrue(wide.line.contains(original.line.lowerBound),"\(original) -> \(wide)")
        capture("reflow-landscape")
        rotate(.portrait)
        try compare(adjusted)
        capture("reflow-portrait")
        menuAction("下一章")
        XCTAssertEqual(try viewport(2).y,0,accuracy:0.5)
        drag(0.43)
        let second=try viewport(2)
        XCTAssertGreaterThan(second.y,100)
        capture("reflow-next")
        app.terminate()
        launchBook()
        try compare(second)
        capture("reflow-reopened")
        menuAction("上一章")
        try compare(adjusted)
        capture("reflow-return")
        menuAction("下一章")
        try compare(second)
    }

    @MainActor func testScrollingRestoresPartialLineAndToolbarDoesNotMoveText() throws {
        continueAfterFailure = false
        let app = application()
        app.launchEnvironment["READER_UI_TEST_LIBRARY"] = UUID().uuidString
        app.launchEnvironment["READER_UI_TEST_SCROLL"] = "1"
        XCUIDevice.shared.orientation = .portrait
        defer { app.terminate() }
        // Read the laid-out UITextView's actual offset, independently of SQLite.
        func viewport() -> XCUIElement {
            app.descendants(matching:.any).matching(NSPredicate(format:"identifier BEGINSWITH %@", "reader.scroll.")).firstMatch
        }
        func measuredY() throws -> Double {
            let element = viewport()
            XCTAssertTrue(element.waitForExistence(timeout:10),app.debugDescription)
            return try XCTUnwrap(Double(element.identifier.dropFirst("reader.scroll.".count))) / 100
        }
        func openBook() {
            app.launch()
            XCTAssertTrue(app.wait(for:.runningForeground,timeout:20))
            let book = app.buttons.matching(NSPredicate(format:"label CONTAINS %@", "海边的信")).firstMatch
            XCTAssertTrue(book.waitForExistence(timeout:20),app.debugDescription)
            book.tap()
            XCTAssertTrue(viewport().waitForExistence(timeout:20),app.debugDescription)
        }
        openBook()
        XCTAssertEqual(try measuredY(),0,accuracy:0.5)
        let start = app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.75))
        let end = app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.29))
        start.press(forDuration:0.08,thenDragTo:end,withVelocity:.slow,thenHoldForDuration:0.3)
        let y = try measuredY()
        XCTAssertGreaterThan(y,100)
        let frame = viewport().frame
        capture("scroll-moved")
        let center = app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5))
        center.tap()
        let back = app.buttons.matching(identifier:"reader.close").firstMatch
        XCTAssertTrue(back.waitForExistence(timeout:10),app.debugDescription)
        XCTAssertEqual(try measuredY(),y,accuracy:0.5)
        XCTAssertEqual(viewport().frame,frame)
        capture("scroll-toolbar")
        center.tap()
        let hidden = XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == false"),object:back)
        XCTAssertEqual(XCTWaiter.wait(for:[hidden],timeout:10),.completed)
        XCTAssertEqual(try measuredY(),y,accuracy:0.5)
        app.terminate()
        openBook()
        XCTAssertEqual(try measuredY(),y,accuracy:0.5)
        XCTAssertEqual(viewport().frame,frame)
        capture("scroll-reopened")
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
        let back = app.buttons.matching(identifier:"reader.close").firstMatch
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
    @MainActor func testScrollCopyAndSettingsBackKeepReaderPosition() throws {
        continueAfterFailure=false
        let app=application()
        app.launchEnvironment["READER_UI_TEST_LIBRARY"]=UUID().uuidString
        app.launchEnvironment["READER_UI_TEST_SCROLL"]="reflow"
        XCUIDevice.shared.orientation = .portrait
        defer{app.terminate()}
        app.launch()
        require("海边的信",in:app).tap()
        let text=app.descendants(matching:.any).matching(NSPredicate(format:"identifier BEGINSWITH %@","reader.reflow.1.")).firstMatch
        XCTAssertTrue(text.waitForExistence(timeout:20),app.debugDescription)
        let start=app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.74))
        start.press(forDuration:0.08,thenDragTo:app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.4)),withVelocity:.slow,thenHoldForDuration:0.4)
        let before=text.identifier
        let frame=text.frame
        text.coordinate(withNormalizedOffset:CGVector(dx:0.4,dy:0.4)).press(forDuration:0.8)
        let copy=app.buttons.matching(identifier:"reader.selection.copy").firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout:10),app.debugDescription)
        XCTAssertTrue(copy.isEnabled,app.debugDescription)
        copy.tap()
        XCTAssertTrue(copy.exists)
        XCTAssertTrue(text.exists,"Copy must retain the continuous UITextView")
        XCTAssertEqual(text.frame,frame)
        XCTAssertEqual(text.identifier,before,"Copy must not change the first visible line")
        copy.tap()
        app.buttons.matching(identifier:"reader.selection.done").firstMatch.tap()
        app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap()
        require("界面",in:app).tap()
        require("字体与排版",in:app).tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format:"label == %@","增加字号")).firstMatch.waitForExistence(timeout:10))
        app.navigationBars.buttons.firstMatch.tap()
        require("阅读与翻页",in:app)
        require("其他设置",in:app)
        capture("reading-settings-root")
        XCTAssertTrue(text.exists,"Back from typography must retain the reading screen")
        closeReadingSettings(in:app)
        XCTAssertEqual(text.identifier,before)
        capture("selection-copy-and-settings-back")
        app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap()
        require("目录",in:app).tap()
        let bottom=app.buttons.matching(identifier:"reader.directory.bottom").firstMatch
        XCTAssertTrue(bottom.waitForExistence(timeout:10));bottom.tap()
        app.buttons.matching(identifier:"reader.directory.top").firstMatch.tap()
        require("清晨的码头",in:app)
        require("完成",in:app).tap()
        XCTAssertEqual(text.identifier,before)
    }

    @MainActor func testPagedLongDragCopiesExactSecondPageText() throws {
        try verifyLongDrag(scroll:false)
    }

    @MainActor func testContinuousLongDragCopiesExactText() throws {
        try verifyLongDrag(scroll:true)
    }

    @MainActor private func verifyLongDrag(scroll:Bool) throws {
        continueAfterFailure=false
        let app=application()
        app.launchEnvironment["READER_UI_TEST_LIBRARY"]=UUID().uuidString
        app.launchEnvironment["READER_UI_TEST_SELECTION"]="1"
        if scroll {app.launchEnvironment["READER_UI_TEST_SCROLL"]="reflow"}
        XCUIDevice.shared.orientation = .portrait
        defer{app.terminate()}
        app.launch();require("海边的信",in:app).tap()
        let id=scroll ? "reader.reflow.1.":"reader.page"
        let page=app.descendants(matching:.any).matching(NSPredicate(format:"identifier BEGINSWITH %@",id)).firstMatch
        XCTAssertTrue(page.waitForExistence(timeout:20))
        if !scroll {
            let first=page.label
            page.coordinate(withNormalizedOffset:CGVector(dx:0.85,dy:0.5)).tap()
            let moved=XCTNSPredicateExpectation(predicate:NSPredicate(format:"label != %@",first),object:page)
            XCTAssertEqual(XCTWaiter.wait(for:[moved],timeout:10),.completed)
        }
        let before=scroll ? page.identifier:page.label
        let viewport=page.frame
        let start=page.coordinate(withNormalizedOffset:CGVector(dx:0.28,dy:0.15))
        let end=page.coordinate(withNormalizedOffset:CGVector(dx:0.71,dy:0.72))
        start.press(forDuration:0.8,thenDragTo:end,withVelocity:.slow,thenHoldForDuration:0.35)
        let copy=app.buttons.matching(identifier:"reader.selection.copy").firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout:10),app.debugDescription)
        XCTAssertTrue(copy.isEnabled)
        copy.tap()
        let parts=try XCTUnwrap(copy.value as? String).components(separatedBy:".")
        XCTAssertEqual(parts.count,4)
        let base=try XCTUnwrap(Int(parts[0]))
        let local=try XCTUnwrap(Int(parts[1]))
        let length=try XCTUnwrap(Int(parts[2]))
        if scroll {XCTAssertEqual(base,0)} else {XCTAssertGreaterThan(base,0)}
        XCTAssertGreaterThan(length,60,"A word alone cannot pass this drag test")
        let chapter=(1...120).map { "第\($0)段，山风吹过竹林，灯塔旁的帆船已归港。📚在这里等你，沿着石阶慢慢走。" }.joined(separator:"\n")
        let range=try XCTUnwrap(Range(NSRange(location:base+local,length:length),in:chapter))
        let expected=String(chapter[range])
        XCTAssertTrue(expected.contains("\n") && expected.contains("📚"))
        let checksum=SHA256.hash(data:Data(expected.utf8)).map{String(format:"%02x",$0)}.joined()
        XCTAssertEqual(parts[3],checksum,"Pasteboard differs from the original selected UTF-8 bytes")
        if !scroll {
            let surface=app.textViews.matching(identifier:"reader.selection").firstMatch
            XCTAssertTrue(surface.waitForExistence(timeout:10))
            XCTAssertEqual(surface.frame.minX,viewport.minX,accuracy:1)
            XCTAssertEqual(surface.frame.width,viewport.width,accuracy:1)
            requirePaint(surface,minimumBands:7)
        }
        capture(scroll ? "scroll-drag-copy":"paged-drag-copy")
        app.buttons.matching(identifier:"reader.selection.done").firstMatch.tap()
        XCTAssertTrue(page.waitForExistence(timeout:10))
        XCTAssertEqual(scroll ? page.identifier:page.label,before)
    }

    @MainActor func testEPUBFootnoteBackKeepsReflowPosition(){
        continueAfterFailure=false
        let app=application()
        app.launchEnvironment["READER_UI_TEST_LIBRARY"]=UUID().uuidString
        app.launchEnvironment["READER_UI_TEST_EPUB"]="1"
        XCUIDevice.shared.orientation = .portrait
        defer{app.terminate()}
        app.launch();require("潮汐手记",in:app).tap()
        let page=app.descendants(matching:.any).matching(identifier:"reader.page").firstMatch
        XCTAssertTrue(page.waitForExistence(timeout:20))
        let before=page.label
        XCTAssertTrue(before.contains("日期 ｜ 潮位"))
        page.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap()
        require("更多",in:app).tap()
        require("原版排版",in:app).tap()
        let link=app.webViews.links.matching(NSPredicate(format:"label CONTAINS %@","潮位注释")).firstMatch
        XCTAssertTrue(link.waitForExistence(timeout:30),app.debugDescription)
        let web=app.webViews.firstMatch
        requirePaint(web,minimumBands:5)
        capture("epub-table-and-ruby")
        link.tap()
        require("潮位以港口基准面",in:app)
        require("2 / 2",in:app)
        requirePaint(web,minimumBands:2)
        capture("epub-footnote")
        let back=app.buttons.matching(identifier:"epub.back").firstMatch
        XCTAssertTrue(back.isEnabled);back.tap()
        XCTAssertTrue(link.waitForExistence(timeout:20))
        require("1 / 2",in:app)
        requirePaint(web,minimumBands:5)
        capture("epub-return")
        app.buttons.matching(identifier:"epub.done").firstMatch.tap()
        XCTAssertTrue(page.waitForExistence(timeout:15))
        XCTAssertEqual(page.label,before)
    }

    @MainActor func testPagedCopyKeepsBookAndPage() {
        continueAfterFailure=false
        let app=application()
        app.launchEnvironment["READER_UI_TEST_LIBRARY"]=UUID().uuidString
        defer{app.terminate()}
        app.launch();require("海边的信",in:app).tap()
        let page=app.descendants(matching:.any).matching(identifier:"reader.page").firstMatch
        XCTAssertTrue(page.waitForExistence(timeout:20))
        let before=page.label
        page.coordinate(withNormalizedOffset:CGVector(dx:0.35,dy:0.25)).press(forDuration:0.8)
        let copy=app.buttons.matching(identifier:"reader.selection.copy").firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout:10));XCTAssertTrue(copy.isEnabled)
        copy.tap()
        XCTAssertTrue(app.textViews.matching(identifier:"reader.selection").firstMatch.exists)
        app.buttons.matching(identifier:"reader.selection.done").firstMatch.tap()
        XCTAssertTrue(page.waitForExistence(timeout:10));XCTAssertEqual(page.label,before)
        capture("paged-copy-keeps-page")
        app.coordinate(withNormalizedOffset:CGVector(dx:0.85,dy:0.5)).tap()
        let moved=XCTNSPredicateExpectation(predicate:NSPredicate(format:"label != %@",before),object:page)
        XCTAssertEqual(XCTWaiter.wait(for:[moved],timeout:10),.completed)
    }

    @MainActor func testLinearRippleInBothDirections(){verifyEffect("linearRipple")}
    @MainActor func testShatterInBothDirections(){verifyEffect("shatter")}
    @MainActor func testFadeInBothDirections(){verifyEffect("fade")}

    @MainActor private func verifyEffect(_ effect:String) {
        continueAfterFailure=false
        let app=application()
        app.launchEnvironment["READER_UI_TEST_LIBRARY"]=UUID().uuidString
        app.launchEnvironment["READER_UI_TEST_EFFECT"]=effect
        XCUIDevice.shared.orientation = .portrait
        defer{app.terminate()}
        app.launch();require("海边的信",in:app).tap()
        let page=app.descendants(matching:.any).matching(identifier:"reader.page").firstMatch
        func waitForPage(_ key:String,_ value:String) {
            let check=XCTNSPredicateExpectation(predicate:NSPredicate(format:"%K == %@",key,value),object:page)
            XCTAssertEqual(XCTWaiter.wait(for:[check],timeout:15),.completed,app.debugDescription)
        }
        XCTAssertTrue(page.waitForExistence(timeout:15))
        let prologue=page.label
        XCTAssertTrue(prologue.contains("港口序章"))
        page.coordinate(withNormalizedOffset:CGVector(dx:0.85,dy:0.5)).tap()
        let chapter=app.descendants(matching:.any).matching(NSPredicate(format:"identifier == %@ AND label BEGINSWITH %@","reader.page","午后第 1 封信")).firstMatch
        XCTAssertTrue(chapter.waitForExistence(timeout:15),app.debugDescription)
        let first=chapter.label
        page.swipeLeft()
        waitForPage("value",effect+".forward")
        XCTAssertFalse(page.label.isEmpty)
        XCTAssertNotEqual(page.label,first)
        capture(effect+"-forward")
        page.swipeRight()
        waitForPage("value",effect+".backward")
        XCTAssertEqual(page.label,first)
        capture(effect+"-backward")
        page.coordinate(withNormalizedOffset:CGVector(dx:0.15,dy:0.5)).tap()
        waitForPage("label",prologue)
    }

    @MainActor func testCircularRippleAndRapidTurnsRestoreCommittedPage() {
        continueAfterFailure=false
        let app=application()
        app.launchEnvironment["READER_UI_TEST_LIBRARY"]=UUID().uuidString
        XCUIDevice.shared.orientation = .portrait
        defer{app.terminate()}
        func open(){app.launch();require("海边的信",in:app).tap()}
        open()
        app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap()
        require("界面",in:app).tap()
        require("阅读与翻页",in:app).tap()
        let ripple=app.buttons.matching(NSPredicate(format:"label CONTAINS %@","水波纹 · 圆")).firstMatch
        for _ in 0..<5{if ripple.exists && ripple.isHittable{break};app.swipeUp()}
        XCTAssertTrue(ripple.exists && ripple.isHittable,app.debugDescription);ripple.tap()
        XCTAssertFalse(app.buttons.matching(identifier:"reader.layout.close").firstMatch.exists)
        app.navigationBars.buttons.firstMatch.tap()
        require("其他设置",in:app)
        closeReadingSettings(in:app)
        let page=app.descendants(matching:.any).matching(identifier:"reader.page").firstMatch
        XCTAssertTrue(page.waitForExistence(timeout:10))
        let first=page.label
        let next=app.coordinate(withNormalizedOffset:CGVector(dx:0.85,dy:0.5))
        next.tap();next.tap()
        let changed=XCTNSPredicateExpectation(predicate:NSPredicate(format:"label != %@",first),object:page)
        XCTAssertEqual(XCTWaiter.wait(for:[changed],timeout:10),.completed)
        let committed=page.label
        XCTAssertFalse(committed.isEmpty)
        capture("circular-ripple-next-page")
        app.terminate();open()
        XCTAssertTrue(page.waitForExistence(timeout:20))
        XCTAssertEqual(page.label,committed)
    }

}
