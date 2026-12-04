import XCTest
import Foundation
import TypographyCore

final class ReaderInteractionTests:XCTestCase{
    func testMenuAndFontPreferenceRoundTrip()throws{
        var prefs=ReadingPreferences()
        var controls=prefs.controls
        controls.menu=[.search,.bookmark,.search]
        prefs.controls=controls
        prefs.systemFontName="HelveticaNeue"
        let value=ReadingPreferences.decode(try JSONEncoder().encode(prefs))
        XCTAssertEqual(value.controls.menu,[.search,.bookmark])
        XCTAssertEqual(value.resolvedFontName,"HelveticaNeue")
        prefs.systemFontName=String(repeating:"x",count:129)
        XCTAssertNil(prefs.validated.systemFontName)
    }
    func testLegacyPreferencesAndZones()throws{
        var old=ReadingPreferences()
        old.fontSize=25
        let decoded=ReadingPreferences.decode(try JSONEncoder().encode(old))
        XCTAssertEqual(decoded.fontSize,25)
        XCTAssertEqual(decoded.controls.interval,15)
        var value=ReaderInteraction()
        XCTAssertEqual(value.action(x:1,y:1,width:90,height:90),.previousPage)
        XCTAssertEqual(value.action(x:45,y:45,width:90,height:90),.settings)
        XCTAssertEqual(value.action(x:90,y:90,width:90,height:90),.nextPage)
        XCTAssertEqual(value.action(x:-1,y:1,width:90,height:90),.none)
        value.interval=300;value.zones=[]
        XCTAssertEqual(value.validated.interval,120)
        XCTAssertEqual(value.validated.zones.count,9)
    }
}
