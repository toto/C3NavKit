import C3NavCore
import CoreGraphics

extension CGImage {
    /// This light map tile recolored for the dark map; see ``TilePalette``.
    func recoloredForDarkMap() -> CGImage? {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                  space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ),
              let data = context.data
        else { return nil }
        context.draw(self, in: CGRect(x: 0, y: 0, width: width, height: height))

        let pixels = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        // Tiles have few distinct colors, mostly in long runs.
        var recolored: [UInt32: (UInt8, UInt8, UInt8)] = [:]
        var lastKey: UInt32?
        var last: (UInt8, UInt8, UInt8) = (0, 0, 0)
        for offset in stride(from: 0, to: width * height * 4, by: 4) {
            let alpha = Double(pixels[offset + 3]) / 255
            guard alpha > 0 else { continue }
            let key = UInt32(pixels[offset]) << 24 | UInt32(pixels[offset + 1]) << 16 | UInt32(pixels[offset + 2]) << 8 | UInt32(pixels[offset + 3])
            if key != lastKey {
                lastKey = key
                if let known = recolored[key] {
                    last = known
                } else {
                    // The bitmap is premultiplied; the palette works on plain colors.
                    let color = TilePalette.dark(SRGBColor(
                        red: Double(pixels[offset]) / 255 / alpha,
                        green: Double(pixels[offset + 1]) / 255 / alpha,
                        blue: Double(pixels[offset + 2]) / 255 / alpha
                    ))
                    func byte(_ component: Double) -> UInt8 {
                        UInt8((min(max(component, 0), 1) * alpha * 255).rounded())
                    }
                    last = (byte(color.red), byte(color.green), byte(color.blue))
                    recolored[key] = last
                }
            }
            (pixels[offset], pixels[offset + 1], pixels[offset + 2]) = last
        }
        return context.makeImage()
    }
}
