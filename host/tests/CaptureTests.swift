import Foundation
import CoreGraphics

enum CaptureTests {
    static func run() throws {
        // 200x200 px capture of a 100x100 pt window (scale 2), photo drawn 1 pt inside its AX frame.
        let ctx = ImageCropTests.context(200, 200)
        ctx.setFillColor(CGColor(red: 0xB2 / 255.0, green: 0xC7 / 255.0, blue: 0xD9 / 255.0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
        ctx.setFillColor(CGColor(red: 0.9, green: 0.2, blue: 0.1, alpha: 1))
        ctx.fill(CGRect(x: 40, y: 80, width: 100, height: 80))
        let shot = ctx.makeImage()!
        let window = CGRect(x: 100, y: 100, width: 100, height: 100)
        let photo = try photoJPEG(capture: shot, scale: 2, window: window, element: CGRect(x: 119, y: 119, width: 52, height: 42))
        ParserTests.check(photo.width == 100 && photo.height == 80 && photo.jpeg.count <= 690_000, "photo cropped 1 pt inside its frame")
        do { _ = try photoJPEG(capture: shot, scale: 2, window: window, element: CGRect(x: 400, y: 400, width: 50, height: 50)); ParserTests.check(false, "element outside the capture fails") }
        catch let error as HostError { ParserTests.check(error.code == "CAPTURE_FAILED", "element outside the capture fails") }
        do { try ensureCaptureAllowed(preflight: { false }); ParserTests.check(false, "missing permission is reported") }
        catch let error as HostError { ParserTests.check(error.code == "CAPTURE_DENIED", "missing permission is reported") }
        ParserTests.check((try? ensureCaptureAllowed(preflight: { true })) != nil, "granted permission passes")
    }
}
