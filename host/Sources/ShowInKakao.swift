import Foundation
import AppKit
import ApplicationServices

// The only place Sidechat brings KakaoTalk forward: the user pressed "카카오톡에서 보기" / "이모티콘 보기".
// The item is scrolled into view in its room window, which is raised before KakaoTalk is activated.
func showInKakao(window: AXUIElement, element: AXUIElement, pid: pid_t) {
    _ = AXUIElementPerformAction(element, "AXScrollToVisible" as CFString)
    _ = AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
    _ = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
    NSRunningApplication(processIdentifier: pid)?.activate()
}
