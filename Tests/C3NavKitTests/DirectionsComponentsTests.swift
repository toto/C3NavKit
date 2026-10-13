import Foundation
import Testing
@testable import C3NavCore
@testable import C3NavKit

struct DirectionsComponentsTests {
    @Test func knownIcons() {
        let symbols = RouteSymbols.standard
        #expect(symbols.symbolName(forIcon: "stairs-up.svg") == "figure.stairs")
        #expect(RouteSymbols.direction(ofIcon: "stairs-up.svg") == .up)
        #expect(symbols.symbolName(forIcon: "elevator-down.svg") == "arrow.down.square")
        #expect(RouteSymbols.direction(ofIcon: "elevator-down.svg") == .down)
        #expect(symbols.symbolName(forIcon: "done") == "mappin.and.ellipse")
        #expect(symbols.symbolName(forIcon: RouteInstruction.startIcon) == "figure.walk")
    }

    @Test func unknownIconsGetTheFallback() {
        #expect(RouteSymbols.standard.symbolName(forIcon: "something_new") == "arrow.up")
        #expect(RouteSymbols.direction(ofIcon: "something_new") == nil)
    }

    @Test func iconsCanBeOverridden() {
        var symbols = RouteSymbols.standard
        symbols.symbols["more_vert"] = "arrow.forward"
        #expect(symbols.symbolName(forIcon: "more_vert") == "arrow.forward")
    }

    @Test func durations() {
        let english = Locale(identifier: "en_GB")
        #expect(RouteFormat.duration(.seconds(161), locale: english) == "3 min")
        #expect(RouteFormat.duration(.seconds(20), locale: english) == "1 min")
        #expect(RouteFormat.duration(.zero, locale: english) == "0 min")
    }

    @Test func distances() {
        #expect(RouteFormat.distance(131.1, locale: Locale(identifier: "en_GB")) == "131 m")
        #expect(RouteFormat.distance(131.1, locale: Locale(identifier: "de_DE")) == "131 m")
    }
}
