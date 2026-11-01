import Foundation
import AppKit
import ApplicationServices

// The only place Sidechat brings KakaoTalk forward: the user pressed "카카오톡에서 보기" / "이모티콘 보기".
// The room window is raised before KakaoTalk is activated, so the item the caller scrolled to is what comes forward.
func bringForward(window: AXUIElement, pid: pid_t) {
    _ = AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
    _ = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
    NSRunningApplication(processIdentifier: pid)?.activate()
}

extension KakaoApp {
    // Only reads, and lives here so nothing else touches this attribute. NSWorkspace only learns the front app from a
    // run loop and the host has none, so KakaoTalk is asked directly (measured 2026-11-01).
    static var isFrontmost: Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).contains { copy(element($0), kAXFrontmostAttribute) as? Bool == true }
    }
}
