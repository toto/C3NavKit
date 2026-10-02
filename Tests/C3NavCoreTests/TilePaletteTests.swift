import Testing
@testable import C3NavCore

struct TilePaletteTests {
    private func dark(_ hex: String) throws -> SRGBColor {
        TilePalette.dark(try #require(SRGBColor(hex: hex)))
    }

    @Test func areasKeepApartOnTheDarkMap() throws {
        let outdoors = try dark("#dcdcdc").hsl.lightness
        let building = try dark("#aaaaaa").hsl.lightness
        let floor = try dark("#eeeeee").hsl.lightness
        let obstacle = try dark("#b7b7b7").hsl.lightness
        let outline = try dark("#666666").hsl.lightness

        #expect(outdoors < 0.1)
        #expect(floor - outdoors > 0.05)
        #expect(building - floor > 0.05)
        #expect(obstacle - building > 0.05)
        #expect(outline > obstacle)
    }

    @Test(arguments: ["#A0F998", "#FAF0C7", "#99CEFF", "#FFB0AF", "#D3ABE3", "#ffddba"])
    func groupColorsKeepTheirHueAsMidTones(hex: String) throws {
        let light = try #require(SRGBColor(hex: hex))
        let dark = TilePalette.dark(light)
        #expect(abs(dark.hsl.hue - light.hsl.hue) < 0.01)
        #expect((0.25...0.45).contains(dark.hsl.lightness))
        #expect(dark.hsl.saturation > 0.25)
    }

    @Test(arguments: ["#000000", "#ffffff", "#ff0000", "#00ffff", "#dcdcdc", "#123456"])
    func staysInRange(hex: String) throws {
        let color = try dark(hex)
        for component in [color.red, color.green, color.blue] {
            #expect((0...1).contains(component))
        }
    }

    @Test(arguments: ["#A0F998", "#336699", "#808080", "#ff00ff", "#fefefe"])
    func hslRoundTrips(hex: String) throws {
        let color = try #require(SRGBColor(hex: hex))
        let (hue, saturation, lightness) = color.hsl
        let back = SRGBColor(hue: hue, saturation: saturation, lightness: lightness)
        #expect(abs(back.red - color.red) < 1e-9)
        #expect(abs(back.green - color.green) < 1e-9)
        #expect(abs(back.blue - color.blue) < 1e-9)
    }
}
