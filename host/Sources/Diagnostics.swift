import AppKit
import ApplicationServices
import CoreGraphics

// What "진단 복사" asks the host. Versions, true or false and counts only: never a title, a name or a message.
func diagnostics() -> [String: Any] {
    let system = ProcessInfo.processInfo.operatingSystemVersion
    var data: [String: Any] = ["macOS": "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)", "kakaoVersion": NSNull(), "kakaoPane": NSNull(), "kakaoLists": NSNull(), "listShape": NSNull(),
                               "trusted": false, "captureAllowed": false, "publicWindows": 0, "serverWindows": 0]
    #if !SIDECHAT_SYNTHETIC
    data["trusted"] = AXIsProcessTrusted()
    data["captureAllowed"] = CGPreflightScreenCaptureAccess()
    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: KakaoApp.bundleID).first else { return data }
    if let version = app.bundleURL.flatMap({ Bundle(url: $0) })?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String { data["kakaoVersion"] = version }
    // Which of KakaoTalk's panes shows, in KakaoTalk's own words only (spec 7.16); null when the window cannot be read.
    if AXIsProcessTrusted(), let pane = try? ChatTabs.paneNow() { data["kakaoPane"] = pane.rawValue }
    // The chats pane's shape (spec 7.17) and where the list check stops, as fixed words.
    if AXIsProcessTrusted(), let lists = try? ChatTabs.chatListsNow() { data["kakaoLists"] = lists.rawValue }
    if AXIsProcessTrusted(), let shape = KakaoVisibleReader.shapeNow() { data["listShape"] = shape }
    data["publicWindows"] = KakaoApp.copy(KakaoApp.element(app), kAXWindowsAttribute).map { ($0 as? [AnyObject])?.count ?? 0 } ?? 0
    let windows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    data["serverWindows"] = windows.filter { ($0[kCGWindowOwnerPID as String] as? pid_t) == app.processIdentifier && ($0[kCGWindowLayer as String] as? Int) == 0 }.count
    #endif
    return data
}
