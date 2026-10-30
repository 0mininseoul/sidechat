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

private final class CaptureBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Result<(CGImage, CGFloat), HostError>?
    func set(_ value: Result<(CGImage, CGFloat), HostError>) { lock.lock(); stored = value; lock.unlock() }
    func get() -> Result<(CGImage, CGFloat), HostError>? { lock.lock(); defer { lock.unlock() }; return stored }
}

// Captures one window by owner and frame; the window may sit behind other apps. Never writes a file.
func captureWindow(pid: pid_t, frame: CGRect) throws -> (CGImage, CGFloat) {
    try ensureCaptureAllowed()
    let box = CaptureBox()
    let done = DispatchSemaphore(value: 0)
    Task.detached {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            let matches = content.windows.filter { $0.owningApplication?.processID == pid && $0.frame.integral == frame.integral }
            guard matches.count == 1 else { throw HostError.captureFailed }
            let scale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
            let configuration = SCStreamConfiguration()
            configuration.width = Int(frame.width * scale)
            configuration.height = Int(frame.height * scale)
            configuration.showsCursor = false
            let image = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: matches[0]), configuration: configuration)
            box.set(.success((image, scale)))
        } catch {
            box.set(.failure(error as? HostError ?? .captureFailed))
        }
        done.signal()
    }
    guard done.wait(timeout: .now() + 3) == .success, let result = box.get() else { throw HostError.captureFailed }
    return try result.get()
}

// KakaoTalk's date pill shows a small calendar icon that text recognition reads as a stray character;
// only the date itself is kept, and anything that is not a date is not shown.
func dateLabel(_ recognized: String) -> String? {
    guard let range = recognized.range(of: "\\d{4}년 \\d{1,2}월 \\d{1,2}일 [월화수목금토일]요일", options: .regularExpression) else { return nil }
    return String(recognized[range])
}
