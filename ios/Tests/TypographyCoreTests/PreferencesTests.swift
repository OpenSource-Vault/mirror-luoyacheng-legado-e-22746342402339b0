import XCTest
import Foundation
import CoreGraphics
import TypographyCore
final class PreferencesTests:XCTestCase{
    func testNightModeRestoresPaperAcrossRelaunchWithoutUndoingTypography()throws{
        var value=ReadingPreferences.whiteIndented
        value.theme = .custom
        value.originalStyleName="松林"
        value.backgroundAsset=try XCTUnwrap(OriginalReaderStyle.backgrounds.first).asset
        value.backgroundAlpha=0.55
        let day=value
        value.setNightMode(true)
        value.setNightMode(true)
        XCTAssertEqual(value.theme,.dark)
        XCTAssertNil(value.backgroundAsset)
        value.fontSize=25
        value.layout.letterSpacing=1.2
        var restored=ReadingPreferences.decode(try JSONEncoder().encode(value))
        restored.setNightMode(false)
        XCTAssertEqual(restored.originalStyleName,day.originalStyleName)
        XCTAssertEqual(restored.theme,.custom)
        XCTAssertEqual(restored.backgroundAsset,day.backgroundAsset)
        XCTAssertEqual(restored.backgroundOpacity,0.55)
        XCTAssertEqual(restored.fontSize,25)
        XCTAssertEqual(restored.layout.letterSpacing,1.2)
        var legacy=ReadingPreferences()
        legacy.theme = .dark
        legacy.setNightMode(false)
        XCTAssertEqual(legacy.theme,.paper)
        legacy.selectPaper(.green)
        legacy.selectPaper(.dark)
        legacy.setNightMode(false)
        XCTAssertEqual(legacy.theme,.green)
    }
    func testDefaultChineseNovelLayout()throws{
        let value=ReadingPreferences.decode(Data())
        XCTAssertEqual(value.layout.indent,2)
        XCTAssertEqual(value.layout.letterSpacing,0.2)
        XCTAssertEqual(value.fontSize,21.9)
        XCTAssertEqual(value.paragraphSpacing,25)
        XCTAssertEqual(value.layout.left,27)
        XCTAssertEqual(value.layout.animation,.slide)
        var saved=value;saved.layout.indent=0
        XCTAssertEqual(ReadingPreferences.decode(try JSONEncoder().encode(saved)).layout.indent,0)
    }
    func testValidationAndPersistence()throws{
        var value=ReadingPreferences()
        value.fontSize=100;value.lineSpacing = -1;value.margin=100
        value.theme = .custom;value.customBackground="invalid";value.customForeground="#123456"
        let valid=ReadingPreferences.decode(try JSONEncoder().encode(value))
        XCTAssertEqual(valid.fontSize,40);XCTAssertEqual(valid.lineSpacing,0);XCTAssertEqual(valid.margin,40)
        XCTAssertEqual(valid.customBackground,"F7F2E5");XCTAssertNotNil(ReadingPreferences.rgb(valid.customForeground))
        XCTAssertEqual(ReadingPreferences.decode(Data("bad".utf8)),ReadingPreferences())
    }
    func testOriginalLayoutPersistenceAndPagination()throws{
        var value=ReadingPreferences();value.margin=22
        XCTAssertEqual(value.layout.left,22)
        var layout=value.layout;layout.letterSpacing=4;layout.indent=2;layout.left=19;layout.header=[.book,.time,.page];layout.animation = .slide
        value.layout=layout
        let decoded=ReadingPreferences.decode(try JSONEncoder().encode(value))
        XCTAssertEqual(decoded.layout,layout)
        let raw=String(repeating:"中文阅读。这里是段落。\n",count:150),size=CGSize(width:250,height:350)
        let normal=try Paginator.pages(Paginator.attributed(raw),size:size)
        let spaced=try Paginator.pages(Paginator.attributed(raw,letterSpacing:4,indent:2,justify:true),size:size)
        XCTAssertGreaterThan(spaced.count,normal.count)
        XCTAssertEqual(spaced.map(\.length).reduce(0,+),(raw as NSString).length)
    }
    func testSimulationPreferenceRoundtrip()throws{
        var value=ReadingPreferences();value.layout.animation = .simulation
        XCTAssertEqual(ReadingPreferences.decode(try JSONEncoder().encode(value)).layout.animation,.simulation)
        XCTAssertEqual(Set(OriginalPageAnimation.allCases.map(\.rawValue)),Set(["simulation","cover","slide","scroll","none","circularRipple","linearRipple","shatter","fade"]))
    }
    func testExtendedAnimationRoundtripKeepsLayoutAndControls()throws{
        for mode in [OriginalPageAnimation.circularRipple,.linearRipple,.shatter,.fade]{
            var value=ReadingPreferences.whiteIndented
            value.layout.animation=mode;value.layout.left=23;value.controls.animationSeconds=0.35
            let data=try JSONEncoder().encode(value)
            let decoded=ReadingPreferences.decode(data)
            XCTAssertEqual(decoded.layout.animation,mode)
            XCTAssertEqual(decoded.layout.left,23)
            XCTAssertEqual(decoded.controls.animationSeconds,0.35,accuracy:0.001)
            value.layout.footer=[.chapterProgress,.progress,.page]
            let style=try OriginalStyleExchange.Style.capture(value,name:"effect")
            XCTAssertEqual(style.pageAnim,1)
            XCTAssertEqual(style.tipFooterLeft,6)
            let encoded=try OriginalStyleExchange.encode([style])
            let restored=try XCTUnwrap(OriginalStyleExchange.decode(encoded).first).applying(to:ReadingPreferences(),shareLayout:false)
            XCTAssertEqual(restored.layout.animation,mode)
            XCTAssertEqual(restored.layout.footer,value.layout.footer)
        }
        for raw in ["simulation","cover","slide","scroll","none"]{
            let data=Data(("\""+raw+"\"").utf8)
            XCTAssertEqual(try JSONDecoder().decode(OriginalPageAnimation.self,from:data).rawValue,raw)
        }
    }
    func testOriginalStyleExchangeRoundTrip()throws{
        let raw=Data(##"[{"name":"样式","bgStr":"#ffc0edc6","bgStrNight":"#000000","textColor":"#0b0b0b","textColorNight":"#ADADAD","textSize":24,"paragraphIndent":"　　","paddingLeft":22,"pageAnim":2,"tipHeaderLeft":7}]"##.utf8)
        let style=try XCTUnwrap(OriginalStyleExchange.decode(raw).first)
        let prefs=try style.applying(to:ReadingPreferences(),shareLayout:false)
        XCTAssertEqual(prefs.customBackground,"C0EDC6");XCTAssertEqual(prefs.fontSize,24)
        XCTAssertEqual(prefs.layout.left,22);XCTAssertEqual(prefs.layout.animation,.simulation);XCTAssertEqual(prefs.layout.header[0],.book)
        let captured=try OriginalStyleExchange.Style.capture(prefs,name:"另存")
        XCTAssertEqual(try OriginalStyleExchange.decode(OriginalStyleExchange.encode([captured])),[captured])
        XCTAssertEqual(try captured.applying(to:ReadingPreferences(),shareLayout:true).fontSize,20)
        XCTAssertThrowsError(try OriginalStyleExchange.decode(Data(#"{"name":"外部","bgType":2,"bgStr":"/tmp/image.jpg"}"#.utf8)))
    }
    func testOriginalAppThemeExchangeAndAllTipCodes()throws{
        let values=OriginalAppTheme.defaults
        let bytes=try OriginalAppThemeExchange.encode(values)
        XCTAssertEqual(try OriginalAppThemeExchange.decode(bytes),values)
        XCTAssertTrue(String(decoding:bytes,as:UTF8.self).contains("themeName"))
        XCTAssertThrowsError(try OriginalAppThemeExchange.validate(.init(name:"bad",night:false,primary:"INVALID",accent:"000000",background:"000000",bottom:"000000")))
        XCTAssertEqual(OriginalTipContent.allCases.count,13)
        let androidTips:[OriginalTipContent]=[.none,.chapter,.time,.battery,.pageNumber,.progress,.page,.book,.timeBattery,.timeBatteryPercentage,.batteryPercentage,.progressInteger]
        XCTAssertEqual(androidTips.count,12)
        for (code,tip) in androidTips.enumerated(){
            var prefs=ReadingPreferences();prefs.layout.header=[tip,.none,.none]
            XCTAssertEqual(try OriginalStyleExchange.Style.capture(prefs,name:"legacy").tipHeaderLeft,code)
        }
        for tip in OriginalTipContent.allCases{
            var prefs=ReadingPreferences();prefs.layout.header=[tip,.none,.none]
            let item=try OriginalStyleExchange.Style.capture(prefs,name:"tip")
            let restored=try item.applying(to:ReadingPreferences(),shareLayout:false)
            XCTAssertEqual(restored.layout.header[0],tip)
        }
    }
    func testOriginalThemeMetadataAndBoundedImageExchange()throws{
        let json=Data(##"{"themeName":"原版","isNightTheme":true,"primaryColor":"#000000","accentColor":"#FFFFFF","backgroundColor":"#212121","bottomBackground":"#303030","transparentNavBar":true,"backgroundImgPath":"https://example.com/bg.jpg","backgroundImgBlur":18}"##.utf8)
        let value=try XCTUnwrap(OriginalAppThemeExchange.decode(json).first)
        XCTAssertEqual(value.transparentNavBar,true)
        XCTAssertEqual(value.backgroundImgPath,"https://example.com/bg.jpg")
        XCTAssertEqual(value.backgroundImgBlur,18)
        XCTAssertEqual(try OriginalAppThemeExchange.decode(OriginalAppThemeExchange.encode([value])),[value])
        XCTAssertEqual(value.renamed("新主题").backgroundImgPath,value.backgroundImgPath)
        XCTAssertThrowsError(try OriginalAppThemeExchange.validate(.init(name:"bad",night:false,primary:"000000",accent:"FFFFFF",background:"000000",bottom:"000000",backgroundJPEG:Data([0xff,0xd8,0xff]))))
    }
    func testFontSizeRepagination()throws{
        let raw=String(repeating:"中文阅读测试。新的段落。\n",count:200)
        let size=CGSize(width:250,height:350)
        let small=try Paginator.pages(Paginator.attributed(raw,fontSize:16),size:size)
        let large=try Paginator.pages(Paginator.attributed(raw,fontSize:28),size:size)
        XCTAssertGreaterThan(large.count,small.count)
        let anchor=small[1].location
        XCTAssertTrue(NSLocationInRange(anchor,large[Paginator.pageIndex(for:anchor,in:large)].range))
    }
}
