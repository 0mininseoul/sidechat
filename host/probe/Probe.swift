import Foundation
import AppKit
import ApplicationServices
import ScreenCaptureKit

// Stage-0 structure probe. Never part of the shipped helper.
// Prints roles, AX names, counts, frames and booleans only; titles and values stay in memory.
// Every acting subcommand targets only the self chat ("나와의 채팅") row or a window path the operator passes.

private let kakaoBundle = "com.kakao.KakaoTalkMac"

enum ProbeFailure: Error { case message(String) }

func out(_ object: Any) {
    let data = try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    print(String(decoding: data, as: UTF8.self))
}

func copy(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
}
func string(_ element: AXUIElement, _ attribute: String) -> String? { copy(element, attribute) as? String }
func children(_ element: AXUIElement) -> [AXUIElement] { (copy(element, kAXChildrenAttribute) as? [AXUIElement]) ?? [] }
func frame(_ element: AXUIElement) -> CGRect? {
    guard let p = copy(element, kAXPositionAttribute), let s = copy(element, kAXSizeAttribute) else { return nil }
    var point = CGPoint.zero, size = CGSize.zero
    guard AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
    return CGRect(origin: point, size: size)
}

func node(_ element: AXUIElement, depth: Int, budget: inout Int) -> ProbeNode {
    budget -= 1
    var names: CFArray?
    AXUIElementCopyAttributeNames(element, &names)
    var actions: CFArray?
    AXUIElementCopyActionNames(element, &actions)
    var flags: [String: Bool] = [:]
    for key in [kAXEnabledAttribute, kAXFocusedAttribute, kAXSelectedAttribute, "AXMain"] {
        if let value = copy(element, key) as? Bool { flags[key] = value }
    }
    var settable = DarwinBoolean(false)
    if AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &settable) == .success { flags["AXValueSettable"] = settable.boolValue }
    let kids = depth > 0 && budget > 0 ? children(element).prefix(120).map { node($0, depth: depth - 1, budget: &budget) } : []
    let value = copy(element, kAXValueAttribute)
    return ProbeNode(role: string(element, kAXRoleAttribute) ?? "",
                     subrole: string(element, kAXSubroleAttribute),
                     attributeNames: (names as? [String]) ?? [],
                     actionNames: (actions as? [String]) ?? [],
                     frame: frame(element), flags: flags,
                     title: string(element, kAXTitleAttribute),
                     value: value == nil ? nil : (value as? String ?? "non-string"),
                     description: string(element, kAXDescriptionAttribute),
                     children: Array(kids))
}

func summaryJSON(_ element: AXUIElement, depth: Int = 12) -> Any {
    var budget = 900
    let data = try! JSONEncoder().encode(summarize(node(element, depth: depth, budget: &budget)))
    return try! JSONSerialization.jsonObject(with: data)
}

struct Kakao {
    let app: NSRunningApplication
    let ax: AXUIElement
    init() throws {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: kakaoBundle)
        guard AXIsProcessTrusted() else { throw ProbeFailure.message("AX_NOT_TRUSTED") }
        guard apps.count == 1, let app = apps.first else { throw ProbeFailure.message("KAKAO_NOT_FOUND_OR_AMBIGUOUS") }
        self.app = app
        ax = AXUIElementCreateApplication(app.processIdentifier)
    }
    var windows: [AXUIElement] { (copy(ax, kAXWindowsAttribute) as? [AXUIElement]) ?? [] }
    var listWindow: AXUIElement? { windows.first { ["KakaoTalk", "카카오톡"].contains(string($0, kAXTitleAttribute) ?? "") } }
    // "list" is the chat-list window, "room" the only other KakaoTalk window. AXWindows order follows z-order, so indices drift.
    func window(_ name: String) throws -> AXUIElement {
        let titles = ["KakaoTalk", "카카오톡"]
        let match: [AXUIElement]
        switch name {
        case "list": match = windows.filter { titles.contains(string($0, kAXTitleAttribute) ?? "") }
        case "room": match = windows.filter { !titles.contains(string($0, kAXTitleAttribute) ?? "") }
        default: throw ProbeFailure.message("WINDOW_NAME")
        }
        guard match.count == 1 else { throw ProbeFailure.message("WINDOW_COUNT_\(match.count)") }
        return match[0]
    }
}

func element(at path: String, in root: AXUIElement) throws -> AXUIElement {
    var current = root
    for part in path.split(separator: ".") where !part.isEmpty {
        guard let index = Int(part), case let kids = children(current), kids.indices.contains(index) else { throw ProbeFailure.message("PATH") }
        current = kids[index]
    }
    return current
}

// The self-chat row with zero unread messages, found through the shipped parser so no title is read here.
// A read row has no badge, which the structural parser reports as nil (the same as 99+), so a nil count is
// accepted only when the operator passes --confirmed-read after checking the self chat in KakaoTalk.
let operatorConfirmedRead = CommandLine.arguments.contains("--confirmed-read")
func selfRow(_ kakao: Kakao) throws -> AXUIElement {
    if let list = kakao.listWindow { _ = AXUIElementSetAttributeValue(list, kAXMainAttribute as CFString, kCFBooleanTrue) }
    let chats = try KakaoVisibleReader().snapshot(sessionID: "probe").chats
    guard let index = chats.firstIndex(where: { $0.isSelf && ($0.unreadCount == 0 || ($0.unreadCount == nil && operatorConfirmedRead)) }) else {
        throw ProbeFailure.message("NO_READ_SELF_CHAT")
    }
    guard let window = kakao.listWindow else { throw ProbeFailure.message("NO_LIST_WINDOW") }
    var tables: [[AXUIElement]] = []
    // Stop at list containers: their rows are read through AXVisibleRows, never by walking every cell.
    func walk(_ e: AXUIElement, _ depth: Int) {
        guard depth < 6 else { return }
        let role = string(e, kAXRoleAttribute) ?? ""
        if ["AXTable", "AXOutline", "AXList"].contains(role) {
            if let rows = copy(e, "AXVisibleRows") as? [AXUIElement], rows.count == chats.count { tables.append(rows) }
            return
        }
        guard ["AXWindow", "AXGroup", "AXSplitGroup", "AXScrollArea", "AXTabGroup"].contains(role) else { return }
        children(e).forEach { walk($0, depth + 1) }
    }
    walk(window, 0)
    guard tables.count == 1 else { throw ProbeFailure.message("TABLE_AMBIGUOUS_\(tables.count)") }
    return tables[0][index]
}

struct FocusState {
    let frontmost: String?
    let kakaoActive: Bool
    let kakaoAboveFront: Bool
    let windowCount: Int
    init(_ kakao: Kakao) {
        let front = NSWorkspace.shared.frontmostApplication
        frontmost = front?.bundleIdentifier
        kakaoActive = kakao.app.isActive
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        let layer0 = list.filter { ($0[kCGWindowLayer as String] as? Int) == 0 }
        let kakaoIndex = layer0.firstIndex { ($0[kCGWindowOwnerPID as String] as? pid_t) == kakao.app.processIdentifier }
        let frontIndex = layer0.firstIndex { ($0[kCGWindowOwnerPID as String] as? pid_t) == front?.processIdentifier }
        kakaoAboveFront = front?.processIdentifier != kakao.app.processIdentifier && kakaoIndex != nil && frontIndex != nil && kakaoIndex! < frontIndex!
        windowCount = kakao.windows.count
    }
}

func report(before: FocusState, after: FocusState, extra: [String: Any] = [:]) {
    out(extra.merging([
        "frontmostUnchanged": before.frontmost == after.frontmost,
        "kakaoActivated": !before.kakaoActive && after.kakaoActive,
        "kakaoWindowAboveFront": after.kakaoAboveFront,
        "kakaoWindowDelta": after.windowCount - before.windowCount,
    ]) { a, _ in a })
}

func pressReturn(to pid: pid_t) {
    for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: 36, keyDown: down)?.postToPid(pid) }
}

func capture(_ kakao: Kakao, window: AXUIElement) async throws -> (CGImage, CGFloat, CGRect) {
    guard let axFrame = frame(window) else { throw ProbeFailure.message("NO_FRAME") }
    let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
    let candidates = content.windows.filter { $0.owningApplication?.processID == kakao.app.processIdentifier && $0.frame.integral == axFrame.integral }
    guard candidates.count == 1, let target = candidates.first else { throw ProbeFailure.message("SC_WINDOW_MATCH_\(candidates.count)") }
    let scale = NSScreen.screens.first { $0.frame.intersects(axFrame) }?.backingScaleFactor ?? 2
    let config = SCStreamConfiguration()
    config.width = Int(axFrame.width * scale)
    config.height = Int(axFrame.height * scale)
    config.showsCursor = false
    let image = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: target), configuration: config)
    return (image, scale, axFrame)
}

// Numbers only: how many border pixels at each inset still look like the background just outside the element.
func edgeMetrics(_ image: CGImage, scale: CGFloat, window: CGRect, element: CGRect) -> [String: Any] {
    guard let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return ["pixels": false] }
    let bpr = image.bytesPerRow, bpp = image.bitsPerPixel / 8
    func pixel(_ x: Int, _ y: Int) -> (Int, Int, Int)? {
        guard x >= 0, y >= 0, x < image.width, y < image.height else { return nil }
        let o = y * bpr + x * bpp
        return (Int(bytes[o]), Int(bytes[o + 1]), Int(bytes[o + 2]))
    }
    let r = CGRect(x: (element.minX - window.minX) * scale, y: (element.minY - window.minY) * scale, width: element.width * scale, height: element.height * scale).integral
    guard let bg = pixel(Int(r.minX) - Int(3 * scale), Int(r.midY)) else { return ["background": false] }
    func near(_ p: (Int, Int, Int)) -> Bool { abs(p.0 - bg.0) + abs(p.1 - bg.1) + abs(p.2 - bg.2) < 24 }
    var insets: [Double] = []
    for k in 0...8 {
        let box = r.insetBy(dx: CGFloat(k) * scale, dy: CGFloat(k) * scale)
        var hits = 0, total = 0
        for x in stride(from: Int(box.minX), to: Int(box.maxX), by: 2) {
            for y in [Int(box.minY), Int(box.maxY) - 1] { if let p = pixel(x, y) { total += 1; if near(p) { hits += 1 } } }
        }
        insets.append(total == 0 ? -1 : Double(hits) / Double(total))
    }
    var corners: [Int] = []
    for radius in 0...30 {
        let d = Int(CGFloat(radius) * scale * 0.2929)
        if let p = pixel(Int(r.minX) + d, Int(r.minY) + d), near(p) { corners.append(radius) }
    }
    return ["imageSize": [image.width, image.height], "edgeBackgroundFractionByInset": insets,
            "cornerBackgroundAtRadii": corners, "elementPixelSize": [Int(r.width), Int(r.height)]]
}

@main
struct Probe {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.first == "request-access" {
            // Shows macOS's own permission prompts for the app running the probe; nothing is granted here.
            let ax = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
            let screen = CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess()
            out(["accessibilityTrusted": ax, "screenCaptureAllowed": screen])
            return
        }
        do {
            let kakao = try Kakao()
            switch args.first {
            case "windows":
                out(["count": kakao.windows.count, "listWindowFound": kakao.listWindow != nil,
                     "frames": kakao.windows.map { w in frame(w).map { [Int($0.minX), Int($0.minY), Int($0.width), Int($0.height)] } ?? [] },
                     "isList": kakao.windows.map { ["KakaoTalk", "카카오톡"].contains(string($0, kAXTitleAttribute) ?? "") },
                     "subroles": kakao.windows.map { probeName(string($0, kAXSubroleAttribute) ?? "") }])
            case "tree":
                guard args.count == 2, case let index = args[1] else { throw ProbeFailure.message("USAGE tree <window>") }
                out(summaryJSON(try kakao.window(index)))
            case "list-meta":
                // Counts and flags only: which rows are the self chat and their unread counts.
                let chats = try KakaoVisibleReader().snapshot(sessionID: "probe").chats
                out(["rows": chats.count, "rowsMeta": chats.map { ["isSelf": $0.isSelf, "unread": $0.unreadCount.map { $0 as Any } ?? NSNull()] }])
            case "self-row":
                out(summaryJSON(try selfRow(kakao), depth: 6))
            case "open":
                guard args.count >= 2 else { throw ProbeFailure.message("USAGE open press|confirm|return|<AXAction> [--confirmed-read]") }
                let row = try selfRow(kakao)
                let before = FocusState(kakao)
                var result = AXError.success
                switch args[1] {
                case "confirm":
                    _ = AXUIElementSetAttributeValue(row, kAXSelectedAttribute as CFString, kCFBooleanTrue)
                    result = AXUIElementPerformAction(row, kAXConfirmAction as CFString)
                case "return":
                    result = AXUIElementSetAttributeValue(row, kAXSelectedAttribute as CFString, kCFBooleanTrue)
                    pressReturn(to: kakao.app.processIdentifier)
                case "press": result = AXUIElementPerformAction(row, kAXPressAction as CFString)
                default: result = AXUIElementPerformAction(row, args[1] as CFString)
                }
                try await Task.sleep(nanoseconds: 1_500_000_000)
                report(before: before, after: FocusState(kakao), extra: ["axResult": result.rawValue])
            case "act":
                guard args.count == 4, case let index = args[1] else { throw ProbeFailure.message("USAGE act <window> <path> <AXAction>") }
                let target = try element(at: args[2], in: try kakao.window(index))
                let before = FocusState(kakao)
                let result = AXUIElementPerformAction(target, args[3] as CFString)
                try await Task.sleep(nanoseconds: 1_000_000_000)
                report(before: before, after: FocusState(kakao), extra: ["axResult": result.rawValue])
            case "scroll":
                guard args.count == 4, case let index = args[1], let to = Double(args[3]) else { throw ProbeFailure.message("USAGE scroll <window> <scrollbar-path> <0..1>") }
                let bar = try element(at: args[2], in: try kakao.window(index))
                let before = FocusState(kakao)
                let start = copy(bar, kAXValueAttribute) as? Double
                let result = AXUIElementSetAttributeValue(bar, kAXValueAttribute as CFString, to as CFNumber)
                try await Task.sleep(nanoseconds: 700_000_000)
                report(before: before, after: FocusState(kakao),
                       extra: ["axResult": result.rawValue, "valueBefore": start ?? -1, "valueAfter": copy(bar, kAXValueAttribute) as? Double ?? -1])
            case "input-check":
                guard args.count == 3, case let index = args[1] else { throw ProbeFailure.message("USAGE input-check <window> <input-path>") }
                let input = try element(at: args[2], in: try kakao.window(index))
                let before = FocusState(kakao)
                let original = copy(input, kAXValueAttribute) as? String
                let marker = "sidechat-probe"
                let set = AXUIElementSetAttributeValue(input, kAXValueAttribute as CFString, marker as CFString)
                let readBack = (copy(input, kAXValueAttribute) as? String) == marker
                let restore = AXUIElementSetAttributeValue(input, kAXValueAttribute as CFString, (original ?? "") as CFString)
                let restored = (copy(input, kAXValueAttribute) as? String ?? "") == (original ?? "")
                report(before: before, after: FocusState(kakao), extra: ["hadDraft": !(original ?? "").isEmpty, "setResult": set.rawValue,
                                                                          "readBack": readBack, "restoreResult": restore.rawValue, "restored": restored])
            case "capture":
                guard args.count >= 2, case let index = args[1] else { throw ProbeFailure.message("USAGE capture <window> [element-path]") }
                let window = try kakao.window(index)
                let before = FocusState(kakao)
                let (image, scale, windowFrame) = try await capture(kakao, window: window)
                var extra: [String: Any] = ["captured": true, "scale": scale, "imageSize": [image.width, image.height]]
                if args.count == 3, let elementFrame = frame(try element(at: args[2], in: window)) {
                    extra.merge(edgeMetrics(image, scale: scale, window: windowFrame, element: elementFrame)) { a, _ in a }
                }
                report(before: before, after: FocusState(kakao), extra: extra)
            case "paste-check":
                // Pasting may send a photo into the self chat if KakaoTalk skips its confirmation; run only with explicit consent.
                guard args.count == 2, args[1] == "--allow-self-chat-risk" else { throw ProbeFailure.message("USAGE paste-check --allow-self-chat-risk") }
                try pasteCheck(kakao)
            case "close":
                guard args.count == 2, case let index = args[1] else { throw ProbeFailure.message("USAGE close <window>") }
                let window = try kakao.window(index)
                guard let button = copy(window, kAXCloseButtonAttribute) else { throw ProbeFailure.message("NO_CLOSE_BUTTON") }
                let before = FocusState(kakao)
                let result = AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString)
                try await Task.sleep(nanoseconds: 700_000_000)
                report(before: before, after: FocusState(kakao), extra: ["axResult": result.rawValue])
            case "attr-scan":
                // For the first date-divider rows: attribute names that hold a value, and parameterized attributes. Names only.
                let window = try kakao.window("room")
                guard let area = children(window).first, let table = children(area).first(where: { string($0, kAXRoleAttribute) == kAXTableRole }) else { throw ProbeFailure.message("NO_ROOM_TABLE") }
                var report: [[String: Any]] = []
                for row in children(table) {
                    guard report.count < 3, let cell = children(row).first, case let parts = children(cell), parts.count == 1,
                          string(parts[0], kAXRoleAttribute) == kAXButtonRole, (frame(parts[0])?.height ?? 99) <= 40 else { continue }
                    for element in [row, cell, parts[0]] {
                        var names: CFArray?
                        AXUIElementCopyAttributeNames(element, &names)
                        var filled: [String] = []
                        for name in (names as? [String]) ?? [] {
                            guard let value = copy(element, name) else { continue }
                            if let text = value as? String, !text.isEmpty { filled.append(probeName(name) + ":string") }
                            else if CFGetTypeID(value) == AXUIElementGetTypeID() { filled.append(probeName(name) + ":element") }
                        }
                        var parameterized: CFArray?
                        AXUIElementCopyParameterizedAttributeNames(element, &parameterized)
                        report.append(["role": probeName(string(element, kAXRoleAttribute) ?? ""), "filled": filled,
                                       "parameterized": ((parameterized as? [String]) ?? []).map(probeName)])
                    }
                }
                out(["rows": report])
            case "classify":
                // Per row: element role, side, size and a value CATEGORY (time / count / time-with-count / url-text / text / empty).
                // Values themselves never leave memory.
                let window = try kakao.window("room")
                guard let wf = frame(window), let area = children(window).first, let table = children(area).first(where: { string($0, kAXRoleAttribute) == kAXTableRole }) else { throw ProbeFailure.message("NO_ROOM_TABLE") }
                func category(_ e: AXUIElement) -> String {
                    guard let value = copy(e, kAXValueAttribute) as? String, !value.isEmpty else { return "empty" }
                    let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    if v.range(of: "\\A(오전|오후) \\d{1,2}:\\d{2}\\z", options: .regularExpression) != nil { return "time" }
                    if v.range(of: "\\A\\d{1,3}\\z", options: .regularExpression) != nil { return "count" }
                    if v.range(of: "\\A\\d{1,3}\\s*(오전|오후) \\d{1,2}:\\d{2}\\z", options: .regularExpression) != nil { return "count+time" }
                    if v.range(of: "https?://", options: .regularExpression) != nil { return "url-text" }
                    return "text"
                }
                var rowsOut: [[String]] = []
                for row in children(table).suffix(Int(args.count > 1 ? args[1] : "30") ?? 30) {
                    guard let cell = children(row).first else { continue }
                    rowsOut.append(children(cell).map { c in
                        let f = frame(c) ?? .zero
                        let side = f.minX - wf.minX < wf.width * 0.45 ? "L" : "R"
                        let role = (string(c, kAXRoleAttribute) ?? "").replacingOccurrences(of: "AX", with: "")
                        let kids = children(c).map { (string($0, kAXRoleAttribute) ?? "").replacingOccurrences(of: "AX", with: "") }
                        return "\(role):\(side):\(Int(f.width))x\(Int(f.height)):\(role == "StaticText" || role == "TextArea" ? category(c) : "-")\(kids.isEmpty ? "" : "[" + kids.joined(separator: ",") + "]")"
                    })
                }
                out(["rows": rowsOut])
            case "open-title":
                // Opens one room the operator named. Refuses while any room window is open (a Return would reach
                // its input) and when the row shows an unread count. The title is matched in memory, never printed.
                guard args.count == 2 else { throw ProbeFailure.message("USAGE open-title <exact title>") }
                guard kakao.windows.count == 1, let list = kakao.listWindow else { throw ProbeFailure.message("ROOM_WINDOW_OPEN") }
                _ = AXUIElementSetAttributeValue(list, kAXMainAttribute as CFString, kCFBooleanTrue)
                let chats = try KakaoVisibleReader().snapshot(sessionID: "probe").chats
                let matches = chats.indices.filter { chats[$0].title == args[1] }
                guard matches.count == 1, let index = matches.first else { throw ProbeFailure.message("TITLE_MATCHES_\(matches.count)") }
                guard (chats[index].unreadCount ?? 0) == 0 else { throw ProbeFailure.message("HAS_UNREAD") }
                var rowsFound: [[AXUIElement]] = []
                func walk(_ e: AXUIElement, _ depth: Int) {
                    guard depth < 6 else { return }
                    let role = string(e, kAXRoleAttribute) ?? ""
                    if role == kAXTableRole, let rows = copy(e, "AXVisibleRows") as? [AXUIElement], rows.count == chats.count { rowsFound.append(rows); return }
                    guard [kAXWindowRole, kAXGroupRole, kAXScrollAreaRole].contains(role) else { return }
                    children(e).forEach { walk($0, depth + 1) }
                }
                walk(list, 0)
                guard rowsFound.count == 1 else { throw ProbeFailure.message("TABLE_AMBIGUOUS") }
                let before = FocusState(kakao)
                let selected = AXUIElementSetAttributeValue(rowsFound[0][index], kAXSelectedAttribute as CFString, kCFBooleanTrue)
                pressReturn(to: kakao.app.processIdentifier)
                try await Task.sleep(nanoseconds: 1_500_000_000)
                report(before: before, after: FocusState(kakao), extra: ["axResult": selected.rawValue, "rowUnreadWasNil": chats[index].unreadCount == nil])
            case "reveal-self":
                // Finds the self-chat row by its layout (a small badge image right after the profile button)
                // among all loaded list rows, then scrolls it into view. No text is read or printed.
                guard let list = kakao.listWindow else { throw ProbeFailure.message("NO_LIST_WINDOW") }
                _ = AXUIElementSetAttributeValue(list, kAXMainAttribute as CFString, kCFBooleanTrue)
                guard let area = children(list).first(where: { string($0, kAXRoleAttribute) == kAXScrollAreaRole && children($0).contains { string($0, kAXRoleAttribute) == kAXTableRole } }),
                      let table = children(area).first(where: { string($0, kAXRoleAttribute) == kAXTableRole }) else { throw ProbeFailure.message("NO_LIST_TABLE") }
                let rows = children(table)
                var candidates: [Int] = []
                for (index, row) in rows.enumerated() {
                    guard let cell = children(row).first else { continue }
                    let parts = children(cell)
                    guard parts.count >= 3, string(parts[0], kAXRoleAttribute) == kAXButtonRole, string(parts[1], kAXRoleAttribute) == kAXImageRole,
                          let profile = frame(parts[0]), let badge = frame(parts[1]) else { continue }
                    if (13...21).contains(badge.width), badge.minX - profile.maxX < 14, badge.minX > profile.maxX { candidates.append(index) }
                }
                guard candidates.count == 1 else { out(["candidates": candidates.count, "rows": rows.count]); return }
                let before = FocusState(kakao)
                let result = AXUIElementPerformAction(rows[candidates[0]], "AXScrollToVisible" as CFString)
                try await Task.sleep(nanoseconds: 600_000_000)
                _ = AXUIElementSetAttributeValue(list, kAXMainAttribute as CFString, kCFBooleanTrue)
                let chats = (try? KakaoVisibleReader().snapshot(sessionID: "probe").chats) ?? []
                report(before: before, after: FocusState(kakao), extra: ["rows": rows.count, "scrollResult": result.rawValue,
                       "selfVisibleIndex": chats.firstIndex(where: { $0.isSelf }) ?? -1, "listReadable": !chats.isEmpty])
            case "find-self":
                // Scrolls only the chat list (no row is opened) until the self chat row is visible.
                guard let list = kakao.listWindow else { throw ProbeFailure.message("NO_LIST_WINDOW") }
                guard let area = children(list).first(where: { string($0, kAXRoleAttribute) == kAXScrollAreaRole && children($0).contains { string($0, kAXRoleAttribute) == kAXTableRole } }),
                      let bar = copy(area, kAXVerticalScrollBarAttribute) else { throw ProbeFailure.message("NO_LIST_SCROLL") }
                let before = FocusState(kakao)
                _ = AXUIElementSetAttributeValue(bar as! AXUIElement, kAXValueAttribute as CFString, 0.0 as CFNumber)
                var found = -1, pages = 0
                var seen = Set<Int>()
                var unreadable = 0
                var barValues: [Double] = []
                for page in 0..<20 {
                    try await Task.sleep(nanoseconds: 400_000_000)
                    _ = AXUIElementSetAttributeValue(list, kAXMainAttribute as CFString, kCFBooleanTrue)
                    guard let chats = try? KakaoVisibleReader().snapshot(sessionID: "probe").chats else {
                        unreadable += 1
                        _ = AXUIElementSetAttributeValue(bar as! AXUIElement, kAXValueAttribute as CFString, (Double(page + 1) * 0.05) as CFNumber)
                        continue
                    }
                    seen.insert(chats.map(\.title).joined(separator: "\u{1}").hashValue)
                    barValues.append((copy(bar as! AXUIElement, kAXValueAttribute) as? Double) ?? -1)
                    if let index = chats.firstIndex(where: { $0.isSelf }) { found = index; pages = page; break }
                    _ = AXUIElementSetAttributeValue(bar as! AXUIElement, kAXValueAttribute as CFString, (Double(page + 1) * 0.05) as CFNumber)
                }
                report(before: before, after: FocusState(kakao), extra: ["selfRowIndex": found, "pagesScrolled": pages, "distinctViews": seen.count, "unreadablePages": unreadable, "scrollValues": barValues.map { ($0 * 100).rounded() / 100 }])
            case "make-main":
                guard args.count == 2 else { throw ProbeFailure.message("USAGE make-main list|room") }
                let window = try kakao.window(args[1])
                let before = FocusState(kakao)
                let result = AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
                try await Task.sleep(nanoseconds: 700_000_000)
                report(before: before, after: FocusState(kakao), extra: ["axResult": result.rawValue,
                                                                          "isMain": (copy(window, kAXMainAttribute) as? Bool) ?? false])
            case "front":
                out(["frontmostIsKakao": NSWorkspace.shared.frontmostApplication?.bundleIdentifier == kakaoBundle])
            default:
                throw ProbeFailure.message("USAGE windows|tree|self-row|open|act|scroll|input-check|capture|paste-check|close|front")
            }
        } catch ProbeFailure.message(let code) {
            out(["error": code]); exit(1)
        } catch let error as HostError {
            out(["error": error.code]); exit(1)
        } catch {
            out(["error": "UNEXPECTED"]); exit(1)
        }
    }

    static func pasteCheck(_ kakao: Kakao) throws {
        let board = NSPasteboard.general
        let saved: [[(NSPasteboard.PasteboardType, Data)]] = (board.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        }
        defer {
            board.clearContents()
            board.writeObjects(saved.map { pairs in
                let item = NSPasteboardItem()
                pairs.forEach { item.setData($0.1, forType: $0.0) }
                return item
            })
        }
        let size = 64
        let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
        board.clearContents()
        board.setData(png, forType: .png)
        guard let menuBar = copy(kakao.ax, kAXMenuBarAttribute) else { throw ProbeFailure.message("NO_MENU_BAR") }
        var paste: AXUIElement?
        func find(_ e: AXUIElement, _ depth: Int) {
            guard paste == nil, depth < 4 else { return }
            if (string(e, kAXMenuItemCmdCharAttribute) ?? "") == "V", (copy(e, kAXMenuItemCmdModifiersAttribute) as? Int) == 0 { paste = e; return }
            children(e).forEach { find($0, depth + 1) }
        }
        find(menuBar as! AXUIElement, 0)
        guard let item = paste else { throw ProbeFailure.message("NO_PASTE_ITEM") }
        let before = FocusState(kakao)
        let beforeWindows = kakao.windows
        let result = AXUIElementPerformAction(item, kAXPressAction as CFString)
        Thread.sleep(forTimeInterval: 1.2)
        let added = kakao.windows.filter { w in !beforeWindows.contains { CFEqual($0, w) } }
        var cancelled = false
        if let dialog = added.first {
            out(["dialog": summaryJSON(dialog, depth: 8)])
            func cancel(_ e: AXUIElement, _ depth: Int) {
                guard !cancelled, depth < 8 else { return }
                if string(e, kAXRoleAttribute) == kAXButtonRole, ["취소", "Cancel"].contains(string(e, kAXTitleAttribute) ?? "") {
                    cancelled = AXUIElementPerformAction(e, kAXPressAction as CFString) == .success; return
                }
                children(e).forEach { cancel($0, depth + 1) }
            }
            cancel(dialog, 0)
        }
        report(before: before, after: FocusState(kakao), extra: ["axResult": result.rawValue, "dialogWindows": added.count, "cancelled": cancelled])
    }
}
