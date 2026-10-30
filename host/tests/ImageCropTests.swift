import Foundation
import CoreGraphics
import ImageIO

enum ImageCropTests {
    static func context(_ width: Int, _ height: Int) -> CGContext {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    }
    // Pixels in top-left order, drawn once.
    static func pixels(_ image: CGImage) -> (Int, Int) -> (Int, Int, Int) {
        let ctx = context(image.width, image.height)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let width = image.width, height = image.height
        return { x, y in
            let p = ctx.data!.assumingMemoryBound(to: UInt8.self) // the closure keeps ctx alive
            let o = (height - 1 - y) * width * 4 + x * 4 // CGContext rows run bottom-up
            return (Int(p[o]), Int(p[o + 1]), Int(p[o + 2]))
        }
    }

    static func run() throws {
        let window = CGRect(x: 100, y: 100, width: 100, height: 100)
        ParserTests.check(cropRect(element: CGRect(x: 110, y: 120, width: 50, height: 40), window: CGRect(x: 100, y: 100, width: 400, height: 300), scale: 2, inset: 0)
                          == CGRect(x: 20, y: 40, width: 100, height: 80), "scaleTwoMapsPoints")

        // 200x200 px window (scale 2): background #B2C7D9, a red photo at px (40,40,100,80) with 12 px rounded corners.
        // The AX element is 1 pt larger on every side, as if it included a frame.
        let ctx = context(200, 200)
        ctx.setFillColor(CGColor(red: 0xB2 / 255.0, green: 0xC7 / 255.0, blue: 0xD9 / 255.0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        ctx.addPath(CGPath(roundedRect: CGRect(x: 40, y: 200 - 40 - 80, width: 100, height: 80), cornerWidth: 12, cornerHeight: 12, transform: nil))
        ctx.fillPath()
        let shot = ctx.makeImage()!
        let rect = cropRect(element: CGRect(x: 119, y: 119, width: 52, height: 42), window: window, scale: 2, inset: 1)
        ParserTests.check(rect == CGRect(x: 40, y: 40, width: 100, height: 80), "inset removes the element frame")
        let photo = shot.cropping(to: rect)!
        var background = 0
        let rgb = pixels(photo)
        let radius = 12
        for y in 0..<photo.height { for x in 0..<photo.width {
            let inCorner = (x < radius || x >= photo.width - radius) && (y < radius || y >= photo.height - radius)
            if inCorner { continue }
            let (r, g, b) = rgb(x, y)
            if abs(r - 0xB2) + abs(g - 0xC7) + abs(b - 0xD9) < 24 { background += 1 }
        } }
        ParserTests.check(background == 0, "cropExcludesBackground")

        let big = context(4000, 3000)
        let bytes = big.data!.assumingMemoryBound(to: UInt32.self)
        var seed: UInt32 = 0x2545F491
        for i in 0..<(4000 * 3000) { seed = seed &* 1664525 &+ 1013904223; bytes[i] = seed | 0xFF000000 }
        let noise = big.makeImage()!
        let jpeg = encodeJPEG(noise, maxBytes: 690_000)
        ParserTests.check(jpeg != nil && jpeg!.count <= 690_000, "encodeRespectsLimit")
        if let jpeg, let source = CGImageSourceCreateWithData(jpeg as CFData, nil) {
            ParserTests.check(CGImageSourceGetCount(source) == 1, "encoded JPEG decodes")
        }
        ParserTests.check(encodeJPEG(noise, maxBytes: 10) == nil, "impossible limit returns nil")
    }
}
