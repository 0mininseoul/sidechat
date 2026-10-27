// Development-only read-only diagnostic. Never prints names, messages, raw IDs,
// window titles or arbitrary accessibility strings. No actions or AX writes.
import Foundation
import AppKit
import ApplicationServices

func attr(_ node: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(node, key as CFString, &value) == .success else { return nil }
    return value
}
func text(_ node: AXUIElement, _ key: String) -> String { attr(node, key) as? String ?? "" }
func nodes(_ node: AXUIElement, _ key: String) -> [AXUIElement]? {
    guard let values = attr(node, key) as? [AnyObject], values.count <= 250 else { return nil }
    guard values.allSatisfy({ CFGetTypeID($0) == AXUIElementGetTypeID() }) else { return nil }
    return values.map { $0 as! AXUIElement }
}
func safeRole(_ node: AXUIElement) -> String {
    let role = text(node, kAXRoleAttribute)
    return role.range(of: "\\AAX[A-Za-z]+\\z", options: .regularExpression) == nil ? "OTHER_ROLE" : role
}
func kind(_ value: CFTypeRef?) -> String {
    guard let value else { return "absent" }
    if let s = value as? String {
        if s.isEmpty { return "empty" }
        let known: [String:String] = ["검색":"search", "Search":"search", "채팅":"chats", "Chats":"chats",
            "채팅 (⌘2)":"chat-help", "채팅방 이름, 참여자 검색":"chat-search-hint", "badge me":"self-badge",
            "chatlist icon notioff":"mute-icon", "chatlist icon lock":"lock-icon", "프로필":"profile-button",
            "badge warehouse room":"openchat-badge", "Last Message Icon":"last-message-icon", "어제":"time-only", "오늘":"time-only"]
        if let name = known[s] { return name }
        if s.range(of: "\\A[0-9]+\\z", options: .regularExpression) != nil { return "digits" }
        if s.range(of: "\\A(?:오전|오후) [0-9]{1,2}:[0-9]{2}\\z", options: .regularExpression) != nil { return "time-only" }
        if s.range(of: "(?:오전|오후) [0-9]{1,2}:[0-9]{2}\\z", options: .regularExpression) != nil { return "text-with-time-suffix" }
        return "redacted-text"
    }
    if let _ = value as? NSNumber { return "scalar" }
    return "other-type"
}
func summary(_ node: AXUIElement) -> [String:Any] {
    let identifier = text(node, kAXIdentifierAttribute)
    let knownIDs = ["friends", "chatrooms", "more", "chatList", "chatsList", "chat_list", "ChatListTable"]
    var result: [String:Any] = ["role":safeRole(node), "id":knownIDs.contains(identifier) ? identifier : (identifier.isEmpty ? "empty" : "redacted"),
        "title":kind(attr(node,kAXTitleAttribute)), "description":kind(attr(node,kAXDescriptionAttribute)),
        "help":kind(attr(node,kAXHelpAttribute)), "value":kind(attr(node,kAXValueAttribute)),
        "placeholder":kind(attr(node,"AXPlaceholderValue"))]
    if let selected = attr(node,kAXSelectedAttribute) as? Bool { result["selected"] = selected }
    return result
}

var result: [String:Any] = ["trusted":AXIsProcessTrusted()]
if AXIsProcessTrusted() {
    let apps = NSRunningApplication.runningApplications(withBundleIdentifier:"com.kakao.KakaoTalkMac")
    result["appCount"] = apps.count
    if apps.count == 1, let app = apps.first, !app.isHidden {
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        let knownWindows = (nodes(axApp,kAXWindowsAttribute) ?? []).filter { ["카카오톡","KakaoTalk"].contains(text($0,kAXTitleAttribute)) }
        result["knownMainListWindows"] = knownWindows.map { ["role":safeRole($0), "minimized":(attr($0,kAXMinimizedAttribute) as? Bool) as Any? ?? NSNull()] }
        if let raw = attr(axApp,kAXMainWindowAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID() {
            let window = raw as! AXUIElement
            result["currentMainKnownTitle"] = ["카카오톡","KakaoTalk"].contains(text(window,kAXTitleAttribute))
            result["currentMainMinimized"] = (attr(window,kAXMinimizedAttribute) as? Bool) as Any? ?? NSNull()
            if ["카카오톡","KakaoTalk"].contains(text(window,kAXTitleAttribute)), attr(window,kAXMinimizedAttribute) as? Bool == false {
                var tables: [AXUIElement] = []
                var controls: [[String:Any]] = []
                var count = 0
                func walk(_ node: AXUIElement, depth: Int, path: String) {
                    count += 1
                    guard count <= 100, depth <= 5 else { return }
                    var item = summary(node)
                    item["path"] = path
                    controls.append(item)
                    let role = safeRole(node)
                    if ["AXTable","AXOutline","AXList"].contains(role) { tables.append(node); return }
                    if ["AXRow","AXCell","AXTextArea","AXStaticText"].contains(role) { return }
                    for (index,child) in (nodes(node,kAXChildrenAttribute) ?? []).prefix(40).enumerated() {
                        walk(child,depth:depth+1,path:path+"/\(index)")
                    }
                }
                walk(window,depth:0,path:"window")
                result["controls"] = controls
                result["tableOrListCount"] = tables.count
                let chatTables = tables.filter { safeRole($0) == "AXTable" }
                result["tableCount"] = chatTables.count
                if chatTables.count == 1, let table = chatTables.first {
                    let rows = nodes(table,"AXVisibleRows")
                    result["visibleRowsSupported"] = rows != nil
                    result["visibleRowCount"] = rows?.count as Any? ?? NSNull()
                    var shapes: [[String:Any]] = []
                    func shape(_ node: AXUIElement, depth: Int, path: String, count: inout Int) {
                        count += 1
                        guard depth <= 5, count <= 50 else { return }
                        var item = summary(node)
                        item["path"] = path
                        shapes.append(item)
                        for (index,child) in (nodes(node,kAXChildrenAttribute) ?? []).prefix(20).enumerated() {
                            shape(child,depth:depth+1,path:path+"/\(index)",count:&count)
                        }
                    }
                    for (index,row) in (rows ?? []).prefix(20).enumerated() {
                        var count = 0
                        shape(row,depth:0,path:"visible-row-\(index)",count:&count)
                    }
                    result["rowShapes"] = shapes
                }
            } else { result["window"] = "unsupported-or-minimized" }
        } else { result["window"] = "absent" }
    } else { result["window"] = "hidden-or-app-unavailable" }
}
let output = try JSONSerialization.data(withJSONObject: result, options:[.prettyPrinted,.sortedKeys])
FileHandle.standardOutput.write(output)
