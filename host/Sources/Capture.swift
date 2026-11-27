import Foundation
import AppKit
import ScreenCaptureKit
import Vision

// Photos are cut from a capture of the KakaoTalk room window. The AX frame of a photo carries about 1 pt of
// chat background (spec 12a), so the crop starts 1 pt inside; the view masks the rounded corners.
let photoInset: CGFloat = 1

func ensureCaptureAllowed(preflight: () -> Bool = { CGPreflightScreenCaptureAccess() }) throws {
    guard preflight() else { throw HostError.captureDenied }
}

// Runs only when the user asks: macOS is asked to list this helper under Screen Recording (it may show its own
// prompt), then System Settings opens at that list so the user can switch it on.
func openCaptureSettings() {
    #if !SIDECHAT_SYNTHETIC
    _ = CGRequestScreenCaptureAccess()
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") { NSWorkspace.shared.open(url) }
    #endif
}

func crop(capture: CGImage, scale: CGFloat, window: CGRect, element: CGRect, inset: CGFloat) throws -> CGImage {
    let rect = cropRect(element: element, window: window, scale: scale, inset: inset)
    guard !rect.isEmpty, CGRect(x: 0, y: 0, width: capture.width, height: capture.height).contains(rect),
          let part = capture.cropping(to: rect) else { throw HostError.captureFailed }
    return part
}

func photoJPEG(capture: CGImage, scale: CGFloat, window: CGRect, element: CGRect) throws -> (jpeg: Data, width: Int, height: Int) {
    let photo = try crop(capture: capture, scale: scale, window: window, element: element, inset: photoInset)
    guard let jpeg = encodeJPEG(photo, maxBytes: 690_000) else { throw HostError.captureFailed }
    return (jpeg, photo.width, photo.height)
}

// Date dividers expose no text to accessibility, so their label is read from the capture with on-device
// Vision text recognition. Nothing leaves the Mac.
func recognizeText(_ image: CGImage) -> String? {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["ko-KR", "en-US"]
    request.usesLanguageCorrection = false
    try? VNImageRequestHandler(cgImage: image).perform([request])
    let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    let text = lines.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty ? nil : String(text.prefix(100))
}

// After a scroll the window can still show the old position although its frames say the new one (2026-11-18: card
// photos showed KakaoTalk's input bar). Takes again until two shots in a row agree, or the tries run out.
func settledCapture<Shot>(attempts: Int, take: () throws -> Shot, same: (Shot, Shot) -> Bool, wait: () -> Void) rethrows -> Shot {
    var last = try take()
    for _ in 1..<max(1, attempts) {
        wait()
        let next = try take()
        if same(last, next) { return next }
        last = next
    }
    return last
}

// A small grey thumbnail of a shot, to tell whether two shots show the same thing.
func shotSample(_ image: CGImage) -> [UInt8] {
    let side = 24
    var pixels = [UInt8](repeating: 0, count: side * side)
    pixels.withUnsafeMutableBytes { buffer in
        guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
        context.interpolationQuality = .low
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
    }
    return pixels
}

func similarShots(_ a: [UInt8], _ b: [UInt8]) -> Bool {
    a.count == b.count && zip(a, b).allSatisfy { abs(Int($0) - Int($1)) <= 8 }
}

// The lines of a capture from top to bottom, each as read.
func recognizeLines(_ image: CGImage) -> [String] {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["ko-KR", "en-US"]
    request.usesLanguageCorrection = false
    try? VNImageRequestHandler(cgImage: image).perform([request])
    return (request.results ?? []).sorted { $0.boundingBox.midY > $1.boundingBox.midY }
        .compactMap { $0.topCandidates(1).first?.string }.prefix(10).map { String($0.prefix(200)) }
}

struct WindowCandidate {
    let pid: pid_t
    let frame: CGRect
    let onScreen: Bool
    var number: CGWindowID = 0
}

// The capture source for a room window: the window with its number, else the same owner and frame. KakaoTalk keeps a
// closed room window around, ordered out, at the frame the reopened window takes (measured 2026-10-30), so when two
// match by frame the one on screen wins.
func matchingWindow(_ windows: [WindowCandidate], pid: pid_t, frame: CGRect, number: CGWindowID? = nil) -> Int? {
    if let number, number != 0 {
        let exact = windows.indices.filter { windows[$0].pid == pid && windows[$0].number == number }
        if exact.count == 1 { return exact[0] }
    }
    let matches = windows.indices.filter { windows[$0].pid == pid && windows[$0].frame.integral == frame.integral }
    if matches.count == 1 { return matches[0] }
    let visible = matches.filter { windows[$0].onScreen }
    return visible.count == 1 ? visible[0] : nil
}

private final class CaptureBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Result<(CGImage, CGFloat), HostError>?
    func set(_ value: Result<(CGImage, CGFloat), HostError>) { lock.lock(); stored = value; lock.unlock() }
    func get() -> Result<(CGImage, CGFloat), HostError>? { lock.lock(); defer { lock.unlock() }; return stored }
}

private typealias GetWindowNumber = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
// A private HIServices call that gives an accessibility window its window number. Looked up at run time, so a macOS
// without it only falls back to matching by frame.
private let getWindowNumber: GetWindowNumber? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow")
    .map { unsafeBitCast($0, to: GetWindowNumber.self) }

func windowNumber(_ window: AXUIElement) -> CGWindowID? {
    var number: CGWindowID = 0
    guard let getWindowNumber, getWindowNumber(window, &number) == .success, number != 0 else { return nil }
    return number
}

// Captures one window by its number, or by owner and frame; the window may sit behind other apps. Never writes a file.
func captureWindow(pid: pid_t, frame: CGRect, number: CGWindowID? = nil) throws -> (CGImage, CGFloat) {
    try ensureCaptureAllowed()
    let box = CaptureBox()
    let done = DispatchSemaphore(value: 0)
    Task.detached {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            let candidates = content.windows.map { WindowCandidate(pid: $0.owningApplication?.processID ?? 0, frame: $0.frame, onScreen: $0.isOnScreen, number: $0.windowID) }
            guard let index = matchingWindow(candidates, pid: pid, frame: frame, number: number) else { throw HostError.captureNoWindow }
            let window = content.windows[index]
            let filter = SCContentFilter(desktopIndependentWindow: window)
            // The window's own scale: a window on a 1x display drawn into a 2x picture lands in the wrong place.
            let scale: CGFloat
            if #available(macOS 14.0, *), filter.pointPixelScale > 0 { scale = CGFloat(filter.pointPixelScale) }
            else { scale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2 }
            let configuration = SCStreamConfiguration()
            configuration.width = Int(frame.width * scale)
            configuration.height = Int(frame.height * scale)
            configuration.showsCursor = false
            // A window with a child (a channel room's menu panel) is otherwise captured together with it, scaled down
            // to fit, so every frame lands in the wrong place (2026-11-27: 0.54×, 176 pt to the right).
            if #available(macOS 14.2, *) { configuration.includeChildWindows = false }
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
            box.set(.success((image, scale)))
        } catch {
            box.set(.failure(error as? HostError ?? .captureFailed))
        }
        done.signal()
    }
    guard done.wait(timeout: .now() + 3) == .success, let result = box.get() else { throw HostError.captureTimeout }
    return try result.get()
}

// A window that is not drawn on any screen now (another Space, a display showing something else) captures as empty:
// almost every pixel clear (2026-11-27: a channel card came out white). Such a picture is never sent as a photo.
func looksEmpty(_ image: CGImage) -> Bool {
    let width = image.width, height = image.height
    guard width > 0, height > 0 else { return true }
    var data = [UInt8](repeating: 0, count: width * height * 4)
    guard let context = CGContext(data: &data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return true }
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    var clear = 0, total = 0
    for index in stride(from: 3, to: data.count, by: 4 * 5) { total += 1; if data[index] < 8 { clear += 1 } }
    return clear * 100 >= total * 98
}

// KakaoTalk's date pill shows a small calendar icon that text recognition reads as a stray character;
// only the date itself is kept, and anything that is not a date is not shown.
func dateLabel(_ recognized: String) -> String? {
    guard let range = recognized.range(of: "\\d{4}년 \\d{1,2}월 \\d{1,2}일 [월화수목금토일]요일", options: .regularExpression) else { return nil }
    return String(recognized[range])
}
