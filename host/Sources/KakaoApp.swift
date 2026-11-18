import Foundation
import AppKit
import ApplicationServices

// Locating KakaoTalk and its windows. The list window is found by title among all windows: after a room
// window closes, KakaoTalk can be left with no main window at all (spec 12a).
func missingListError(frontmostFullScreen: Bool) -> HostError { frontmostFullScreen ? .fullScreen : .window }

// The front app owns the topmost normal window. NSWorkspace would need a run loop, which the host does not have.
func frontWindowOwner(_ windows: [[String: Any]]) -> pid_t? {
    windows.first { ($0[kCGWindowLayer as String] as? Int) == 0 }?[kCGWindowOwnerPID as String] as? pid_t
}

// The app lookup comes back empty for a moment while another app launches (measured 2026-10-31), so the last answer
// stands as long as that process lives.
func liveApplications<App>(found: [App], remembered: App?, isAlive: (App) -> Bool) -> [App] {
    if found.isEmpty, let remembered, isAlive(remembered) { return [remembered] }
    return found
}

// The token _AXUIElementCreateWithRemoteToken takes: process id, zero, the mark "coco", then the element's number.
func remoteToken(pid: pid_t, element: UInt64) -> Data {
    var token = Data(count: 20)
    withUnsafeBytes(of: pid) { token.replaceSubrange(0..<4, with: $0) }
    withUnsafeBytes(of: UInt32(0x636f636f)) { token.replaceSubrange(8..<12, with: $0) }
    withUnsafeBytes(of: element) { token.replaceSubrange(12..<20, with: $0) }
    return token
}

// Accessibility lists only the windows on the current Space. While the list window is among them nothing else is needed.
// Otherwise the scan adds the rest, but it misses a window no accessibility client has been handed yet, as a room that
// has just opened: that one is KakaoTalk's main window (measured 2026-10-31).
func allWindows<Window>(listed: [Window], current: [Window], isList: (Window) -> Bool, same: (Window, Window) -> Bool,
                        otherSpaces: () -> [Window]) -> [Window] {
    if listed.contains(where: isList) { return listed }
    var windows = listed
    for found in current + otherSpaces() where !windows.contains(where: { same($0, found) }) { windows.append(found) }
    return windows
}

// The remembered list window saves a long sync from scanning on every page.
func findList<Window>(listed: [Window], remembered: Window?, scan: () -> [Window], isUsableList: (Window) -> Bool) -> Window? {
    let here = listed.filter(isUsableList)
    if !here.isEmpty { return here.count == 1 ? here[0] : nil }
    if let remembered, isUsableList(remembered) { return remembered }
    let found = scan().filter(isUsableList)
    return found.count == 1 ? found[0] : nil
}

enum KakaoApp {
    static let bundleID = "com.kakao.KakaoTalkMac"
    static let listTitles: Set<String> = ["KakaoTalk", "카카오톡"]
    // KakaoTalk's element numbers stayed under 140 after a full read of 1,976 rooms; the whole range takes about 0.1 s.
    private static let elementNumbers: Range<UInt64> = 0..<2000
    private typealias CreateFromToken = @convention(c) (CFData) -> Unmanaged<AXUIElement>?
    // A private HIServices call, the only way to reach a window on another Space. It is looked up at run time so that a
    // macOS without it only loses those windows instead of the host failing to launch.
    private static let createFromToken: CreateFromToken? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementCreateWithRemoteToken")
        .map { unsafeBitCast($0, to: CreateFromToken.self) }
    private static let rememberedLock = NSLock()
    private nonisolated(unsafe) static var rememberedList: AXUIElement?
    private nonisolated(unsafe) static var rememberedApplication: NSRunningApplication?

    static func locate() throws -> NSRunningApplication {
        #if SIDECHAT_SYNTHETIC
        // Test builds never look up the real app.
        throw HostError.notRunning
        #else
        guard AXIsProcessTrusted() else { throw HostError.notTrusted }
        rememberedLock.lock()
        defer { rememberedLock.unlock() }
        let applications = liveApplications(found: NSRunningApplication.runningApplications(withBundleIdentifier: bundleID), remembered: rememberedApplication) {
            kill($0.processIdentifier, 0) == 0
        }
        guard !applications.isEmpty else { throw HostError.notRunning }
        guard applications.count == 1, let application = applications.first, !application.isTerminated else { throw HostError.appAmbiguous }
        rememberedApplication = application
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
    private static func listedWindows(_ app: AXUIElement) -> [AXUIElement] { (copy(app, kAXWindowsAttribute) as? [AXUIElement]) ?? [] }
    static func isList(_ window: AXUIElement) -> Bool { listTitles.contains(string(window, kAXTitleAttribute) ?? "") }

    private static func windowsOnOtherSpaces(_ app: AXUIElement) -> [AXUIElement] {
        var pid: pid_t = 0
        guard let createFromToken, AXUIElementGetPid(app, &pid) == .success else { return [] }
        return elementNumbers.compactMap { number in
            guard let element = createFromToken(remoteToken(pid: pid, element: number) as CFData)?.takeRetainedValue(),
                  role(element) == kAXWindowRole else { return nil }
            return element
        }
    }

    // Every window on every desktop, for telling which window a key press opened.
    static func everyWindow(_ app: AXUIElement) -> [AXUIElement] {
        var windows = listedWindows(app)
        let current = [kAXMainWindowAttribute, kAXFocusedWindowAttribute].compactMap { copy(app, $0).map { $0 as! AXUIElement } }
        for found in current + windowsOnOtherSpaces(app) where !windows.contains(where: { CFEqual($0, found) }) { windows.append(found) }
        return windows
    }

    static func windows(_ app: AXUIElement) -> [AXUIElement] {
        let current = [kAXMainWindowAttribute, kAXFocusedWindowAttribute].compactMap { copy(app, $0).map { $0 as! AXUIElement } }
        return allWindows(listed: listedWindows(app), current: current, isList: isList, same: { CFEqual($0, $1) }) { windowsOnOtherSpaces(app) }
    }

    static func listWindow(_ app: AXUIElement) throws -> AXUIElement {
        rememberedLock.lock()
        defer { rememberedLock.unlock() }
        let list = findList(listed: listedWindows(app), remembered: rememberedList, scan: { windowsOnOtherSpaces(app) }) {
            isList($0) && (copy($0, kAXMinimizedAttribute) as? Bool) != true
        }
        guard let list else { throw missingListError(frontmostFullScreen: frontmostIsFullScreen()) }
        rememberedList = list
        return list
    }

    // Whether a window has gone for good. Unlike the window list this holds on every Space, and a busy KakaoTalk does not count.
    static func isGone(_ window: AXUIElement) -> Bool {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(window, kAXRoleAttribute as CFString, &value) == .invalidUIElement
    }

    // A full-screen window has a Space of its own, without KakaoTalk's windows on it.
    static func frontmostIsFullScreen() -> Bool {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        guard let front = frontWindowOwner(windows),
              let window = copy(AXUIElementCreateApplication(front), kAXFocusedWindowAttribute) else { return false }
        return copy(window as! AXUIElement, "AXFullScreen") as? Bool == true
    }
}

// Runs only when the user presses the panel's button: this system request is what puts the helper in the settings list.
func requestAccessibility() {
    #if !SIDECHAT_SYNTHETIC
    _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    #endif
}
