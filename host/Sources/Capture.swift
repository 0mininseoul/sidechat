import Foundation
import AppKit
import ScreenCaptureKit

// Photos are cut from a capture of the KakaoTalk room window. The AX frame of a photo carries about 1 pt of
// chat background (spec 12a), so the crop starts 1 pt inside; the view masks the rounded corners.
let photoInset: CGFloat = 1

func ensureCaptureAllowed(preflight: () -> Bool = { CGPreflightScreenCaptureAccess() }) throws {
    guard preflight() else { throw HostError.captureDenied }
}

func photoJPEG(capture: CGImage, scale: CGFloat, window: CGRect, element: CGRect) throws -> (jpeg: Data, width: Int, height: Int) {
    let rect = cropRect(element: element, window: window, scale: scale, inset: photoInset)
    guard !rect.isEmpty, CGRect(x: 0, y: 0, width: capture.width, height: capture.height).contains(rect),
          let photo = capture.cropping(to: rect), let jpeg = encodeJPEG(photo, maxBytes: 690_000) else { throw HostError.captureFailed }
    return (jpeg, photo.width, photo.height)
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
