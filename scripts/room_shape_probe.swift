// Development probe (never shipped): for ONE open KakaoTalk room window, named exactly by argv[1], reads the last
// argv[2] rows the way the host does, runs the host's parser, and prints for each row what Sidechat makes of it beside
// its parts' roles, sizes and positions from the window's top-left corner. Text is never printed, only which fields
// carry text and how long it is. Presses nothing, scrolls nothing. Use only on rooms the user allows.
// Build: swiftc -O -parse-as-library -o /tmp/room_shape_probe $(ls host/Sources/*.swift | grep -v /main.swift) host/GeneratedOrigin.swift scripts/room_shape_probe.swift
import AppKit
import ApplicationServices

@main
struct RoomShapeProbe {
    static func main() {
        setvbuf(stdout, nil, _IOLBF, 0)
        let title = CommandLine.arguments[1]
        let count = Int(CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "20") ?? 20
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: KakaoApp.bundleID).first else { print("STOP no KakaoTalk"); return }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        // "--only" takes the one open room window, so its name never has to be typed.
        let listTitles = ["KakaoTalk", "카카오톡"]
        let found = KakaoApp.everyWindow(ax).filter { title == "--only" ? !listTitles.contains(KakaoApp.string($0, kAXTitleAttribute) ?? "") : windowIsRoom(title: KakaoApp.string($0, kAXTitleAttribute), room: title) }
        guard found.count == 1, let window = found.first, let frame = KakaoApp.frame(window),
              let area = KakaoApp.children(window).first(where: { KakaoApp.role($0) == kAXScrollAreaRole && KakaoApp.children($0).contains { KakaoApp.role($0) == kAXTableRole } }),
              let table = KakaoApp.children(area).first(where: { KakaoApp.role($0) == kAXTableRole }) else { print("STOP windows", found.count); return }
        let names = [kAXRoleAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXValueAttribute, kAXDescriptionAttribute, kAXChildrenAttribute] as CFArray
        func describe(_ e: AXUIElement, origin: CGPoint, depth: Int) -> String {
            var values: CFArray?
            AXUIElementCopyMultipleAttributeValues(e, names, AXCopyMultipleAttributeOptions(rawValue: 0), &values)
            let v = (values as? [AnyObject]) ?? []
            func at(_ i: Int) -> AnyObject? { i < v.count && !(v[i] is NSError) ? v[i] : nil }
            let role = ((at(0) as? String) ?? "?").replacingOccurrences(of: "AX", with: "")
            var p = CGPoint.zero, z = CGSize.zero
            if let o = at(1), CFGetTypeID(o) == AXValueGetTypeID() { AXValueGetValue(o as! AXValue, .cgPoint, &p) }
            if let o = at(2), CFGetTypeID(o) == AXValueGetTypeID() { AXValueGetValue(o as! AXValue, .cgSize, &z) }
            var flags: [String] = []
            // Marks only: whether a text looks like a reply label, ends cut short, or is KakaoTalk's own button word.
            func marks(_ t: String) -> String {
                var m: [String] = []
                if t.range(of: "에게 답장\\s*\\z", options: .regularExpression) != nil { m.append("reply-label") }
                if t.hasSuffix("…") || t.hasSuffix("...") { m.append("cut") }
                if ["전체보기", "전체 보기", "더보기", "답장", "원문 보기"].contains(t.trimmingCharacters(in: .whitespacesAndNewlines)) { m.append("word=" + t) }
                return m.isEmpty ? "" : "!" + m.joined(separator: "!")
            }
            if let t = at(3) as? String, !t.isEmpty { flags.append("value=\(t.count)c\(t.components(separatedBy: "\n").count)l" + marks(t)) }
            if let t = at(4) as? String, !t.isEmpty { flags.append("desc=\(t.count)c" + marks(t)) }
            if role == "Button" { var a: CFArray?; AXUIElementCopyActionNames(e, &a); flags.append("actions=" + ((a as? [String]) ?? []).map { $0.replacingOccurrences(of: "AX", with: "") }.joined(separator: "+")) }
            var line = "\(role)[\(Int(z.width))x\(Int(z.height)) @\(Int(p.x - origin.x)),\(Int(p.y - origin.y))]{\(flags.joined(separator: ","))}"
            if let kids = at(5) as? [AXUIElement], !kids.isEmpty, role != "TextArea" { line += depth < 2 ? "(" + kids.prefix(12).map { describe($0, origin: origin, depth: depth + 1) }.joined(separator: " ") + ")" : "(\(kids.count))" }
            return line
        }
        let rows = Array(KakaoApp.children(table).suffix(count))
        var parsed: [RoomRow] = []
        for row in rows {
            guard let cell = KakaoApp.children(row).first else { parsed.append(RoomRow(cells: [])); continue }
            parsed.append(RoomRow(cells: KakaoApp.children(cell).map { part in
                var values: CFArray?
                guard AXUIElementCopyMultipleAttributeValues(part, partAttributes, AXCopyMultipleAttributeOptions(rawValue: 0), &values) == .success,
                      let v = (values as? [AnyObject]).flatMap(decodePart) else { return RoomNode(role: "", frame: .zero, value: nil, hasDescription: false, pressable: false, links: []) }
                var actions: CFArray?
                AXUIElementCopyActionNames(part, &actions)
                return RoomNode(role: v.role, frame: v.frame, value: [kAXStaticTextRole, kAXTextAreaRole].contains(v.role) ? v.value : nil,
                                hasDescription: !(v.description ?? "").isEmpty, pressable: v.role == kAXButtonRole && ((actions as? [String]) ?? []).contains(kAXPressAction), links: [],
                                label: v.role == kAXButtonRole ? v.description : nil)
            }, top: KakaoApp.frame(cell)?.minY))
        }
        let messages = parseRoom(parsed, window: frame)
        print("window", Int(frame.width), "x", Int(frame.height), "rows", rows.count, "messages", messages.count)
        for (index, row) in rows.enumerated() {
            let made = messages.filter { $0.rowIndex == index }.map { "\($0.kind)\($0.mine ? "/mine" : "")\($0.sender != nil ? "/sender" : "")\($0.time != nil ? "/time" : "")\($0.replyNode != nil ? "/reply" : "")\($0.imageNodes.isEmpty ? "" : "/item")" }
            let parts = KakaoApp.children(row).first.map(KakaoApp.children) ?? []
            // Positions from the window's top-left corner, so rows can be compared with each other.
            let origin = frame.origin
            print("\n#\(rows.count - index) -> \(made.isEmpty ? "SKIPPED" : made.joined(separator: " + "))")
            for (i, part) in parts.enumerated() { print("   [\(i)] " + describe(part, origin: origin, depth: 1)) }
        }
    }
}
