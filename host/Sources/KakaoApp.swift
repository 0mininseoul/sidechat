import Foundation
import AppKit
import ApplicationServices

// Locating KakaoTalk and its windows. The list window is found by title among all windows: after a room
// window closes, KakaoTalk can be left with no main window at all (spec 12a).
func missingListError(frontmostFullScreen: Bool) -> HostError { frontmostFullScreen ? .fullScreen : .window }

enum KakaoApp {
    static let bundleID = "com.kakao.KakaoTalkMac"
    static let listTitles: Set<String> = ["KakaoTalk", "카카오톡"]

    static func locate() throws -> NSRunningApplication {
        #if SIDECHAT_SYNTHETIC
        // Test builds never look up the real app.
        throw HostError.notRunning
        #else
        guard AXIsProcessTrusted() else { throw HostError.notTrusted }
        let applications = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        guard !applications.isEmpty else { throw HostError.notRunning }
        guard applications.count == 1, let application = applications.first, !application.isTerminated else { throw HostError.appAmbiguous }
        guard !application.isHidden else { throw HostError.window }
        return application
        #endif
    }

    static func element(_ application: NSRunningApplication) -> AXUIElement {
        let app = AXUIElementCreateApplication(application.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 1.0)
        return app
    }

    static func copy(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
    }
    static func string(_ element: AXUIElement, _ attribute: String) -> String? { copy(element, attribute) as? String }
    static func children(_ element: AXUIElement) -> [AXUIElement] { (copy(element, kAXChildrenAttribute) as? [AXUIElement]) ?? [] }
    static func role(_ element: AXUIElement) -> String { string(element, kAXRoleAttribute) ?? "" }
    static func frame(_ element: AXUIElement) -> CGRect? {
        guard let p = copy(element, kAXPositionAttribute), let s = copy(element, kAXSizeAttribute) else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: point, size: size)
    }
    static func windows(_ app: AXUIElement) -> [AXUIElement] { (copy(app, kAXWindowsAttribute) as? [AXUIElement]) ?? [] }
    static func isList(_ window: AXUIElement) -> Bool { listTitles.contains(string(window, kAXTitleAttribute) ?? "") }

    static func listWindow(_ app: AXUIElement) throws -> AXUIElement {
        let lists = windows(app).filter { isList($0) && (copy($0, kAXMinimizedAttribute) as? Bool) != true }
        guard lists.count == 1 else { throw lists.isEmpty ? missingListError(frontmostFullScreen: frontmostIsFullScreen()) : HostError.window }
        return lists[0]
    }

    // Accessibility lists only the windows on the current space, and a full-screen window has a space of its own.
    static func frontmostIsFullScreen() -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication,
              let window = copy(AXUIElementCreateApplication(front.processIdentifier), kAXFocusedWindowAttribute) else { return false }
        return copy(window as! AXUIElement, "AXFullScreen") as? Bool == true
    }
}
