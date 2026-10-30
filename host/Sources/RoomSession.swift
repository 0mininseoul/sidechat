import Foundation
import AppKit
import ApplicationServices

// Opens, reads and closes KakaoTalk room windows without bringing KakaoTalk forward (spec 7.3–7.7, 12a).
// Every automatic action runs inside FocusGuard; nothing here activates KakaoTalk or raises a window.
final class RoomSession {
    private var registry = RoomRegistry<AXUIElement>()
    private var elementIDs: [String: [(element: AXUIElement, id: String)]] = [:]
    private var idCounter = 0
    private let guardian = FocusGuard(frontmost: { NSWorkspace.shared.frontmostApplication?.processIdentifier })

    private func app() throws -> (NSRunningApplication, AXUIElement) {
        let application = try KakaoApp.locate()
        return (application, KakaoApp.element(application))
    }

    private func isAlive(_ window: AXUIElement, in app: AXUIElement) -> Bool {
        KakaoApp.windows(app).contains { CFEqual($0, window) }
    }

    private func input(of window: AXUIElement) -> AXUIElement? {
        let areas = KakaoApp.children(window).filter { KakaoApp.role($0) == kAXScrollAreaRole }
        let inputs = areas.compactMap { area in KakaoApp.children(area).first { KakaoApp.role($0) == kAXTextAreaRole } }
        return inputs.max { (KakaoApp.frame($0)?.minY ?? 0) < (KakaoApp.frame($1)?.minY ?? 0) }
    }

    private func messageTable(of window: AXUIElement) -> (area: AXUIElement, table: AXUIElement)? {
        for area in KakaoApp.children(window) where KakaoApp.role(area) == kAXScrollAreaRole {
            if let table = KakaoApp.children(area).first(where: { KakaoApp.role($0) == kAXTableRole }) { return (area, table) }
        }
        return nil
    }

    func open(chatId: String, title: String, sessionID: String) throws -> [String: Any] {
        let (application, app) = try app()
        let list = try KakaoApp.listWindow(app)
        let before = KakaoApp.windows(app)
        let sameTitle = before.filter { !KakaoApp.isList($0) && KakaoApp.string($0, kAXTitleAttribute) == title }
        guard sameTitle.count <= 1 else { throw HostError.roomAmbiguous }
        let window: AXUIElement
        if let existing = sameTitle.first {
            window = existing
        } else {
            _ = AXUIElementSetAttributeValue(list, kAXMainAttribute as CFString, kCFBooleanTrue)
            let (snapshot, rows) = try KakaoVisibleReader().snapshotWithRows(sessionID: sessionID)
            let index = try resolveOpenTarget(snapshot.chats, chatId: chatId, title: title)
            guard let rowIndex = Int(chatId.split(separator: "-").last ?? ""), rows.indices.contains(rowIndex), rowIndex == index || snapshot.chats[index].id == chatId else { throw HostError.roomChanged }
            window = try guardian.run {
                guard AXUIElementSetAttributeValue(rows[rowIndex], kAXSelectedAttribute as CFString, kCFBooleanTrue) == .success else { throw HostError.roomUnavailable }
                // Return opens the selected row only while KakaoTalk's focus is in the list, never on an input.
                let focused = KakaoApp.copy(app, kAXFocusedUIElementAttribute).map { $0 as! AXUIElement }
                let focusedWindow = focused.flatMap { KakaoApp.copy($0, kAXWindowAttribute) }.map { $0 as! AXUIElement }
                guard safeToPressReturn(focusedRole: focused.map(KakaoApp.role), inListWindow: focusedWindow.map { CFEqual($0, list) } ?? false) else { throw HostError.inputFocused }
                for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: 36, keyDown: down)?.postToPid(application.processIdentifier) }
                for _ in 0..<20 {
                    Thread.sleep(forTimeInterval: 0.1)
                    let added = KakaoApp.windows(app).filter { candidate in !before.contains { CFEqual($0, candidate) } && !KakaoApp.isList(candidate) }
                    if added.count == 1 { return added[0] }
                    if added.count > 1 { throw HostError.roomAmbiguous }
                }
                throw HostError.roomUnavailable
            }
        }
        _ = waitUntilSteady(attempts: 10, interval: 0.1) { messageTable(of: window).map { KakaoApp.children($0.table).count } ?? 0 }
        let token = registry.add(window)
        let draft = input(of: window).flatMap { KakaoApp.string($0, kAXValueAttribute) } ?? ""
        return ["roomToken": token, "title": title, "members": NSNull(),
                "draft": String(String.UnicodeScalarView(draft.unicodeScalars.prefix(10_000)))]
    }

    private func id(for element: AXUIElement, token: String) -> String {
        if let known = elementIDs[token]?.first(where: { CFEqual($0.element, element) }) { return known.id }
        idCounter += 1
        let id = "item-\(idCounter)"
        elementIDs[token, default: []].append((element, id))
        return id
    }

    func element(token: String, id: String) throws -> (window: AXUIElement, element: AXUIElement) {
        let entry = try registry.entry(token)
        guard let element = elementIDs[token]?.first(where: { $0.id == id })?.element else { throw HostError.imageUnavailable }
        return (entry.window, element)
    }

    private var dateTexts: [String: String] = [:]

    // Captures one element of a room window (photo or date pill). A loaded element outside the viewport is not
    // drawn, so the scroll bar centres it first (AXScrollToVisible does not move KakaoTalk's table) and returns after.
    private func capturedElement(token: String, id: String, inset: CGFloat) throws -> CGImage {
        let (application, app) = try app()
        let (window, element) = try element(token: token, id: id)
        guard isAlive(window, in: app) else { forget(token); throw HostError.roomUnavailable }
        guard (KakaoApp.copy(window, kAXMinimizedAttribute) as? Bool) != true, let windowFrame = KakaoApp.frame(window),
              let (area, table) = messageTable(of: window), let viewport = KakaoApp.frame(area) else { throw HostError.captureFailed }
        var scrolled = false
        // Up to three corrections from the element's current place (see nextScrollValue).
        for _ in 0..<3 {
            guard let frame = KakaoApp.frame(element), !viewport.contains(frame), let tableFrame = KakaoApp.frame(table),
                  let bar = KakaoApp.copy(area, kAXVerticalScrollBarAttribute), tableFrame.height > viewport.height else { break }
            let value = nextScrollValue(current: (KakaoApp.copy(bar as! AXUIElement, kAXValueAttribute) as? Double) ?? 1, elementMidY: frame.midY,
                                        viewportMidY: viewport.midY, tableHeight: tableFrame.height, viewportHeight: viewport.height)
            try guardian.run { _ = AXUIElementSetAttributeValue(bar as! AXUIElement, kAXValueAttribute as CFString, value as CFNumber) }
            Thread.sleep(forTimeInterval: 0.25)
            scrolled = true
        }
        defer {
            if scrolled, let bar = KakaoApp.copy(area, kAXVerticalScrollBarAttribute) {
                _ = AXUIElementSetAttributeValue(bar as! AXUIElement, kAXValueAttribute as CFString, 1.0 as CFNumber)
            }
        }
        guard let elementFrame = KakaoApp.frame(element), viewport.contains(elementFrame) else { throw HostError.captureFailed }
        let (capture, scale) = try captureWindow(pid: application.processIdentifier, frame: windowFrame)
        return try crop(capture: capture, scale: scale, window: windowFrame, element: elementFrame, inset: inset)
    }

    func image(token: String, imageId: String) throws -> [String: Any] {
        let photo = try capturedElement(token: token, id: imageId, inset: photoInset)
        guard let jpeg = encodeJPEG(photo, maxBytes: 690_000) else { throw HostError.captureFailed }
        return ["mime": "image/jpeg", "base64": jpeg.base64EncodedString(), "width": photo.width, "height": photo.height]
    }

    func date(token: String, itemId: String) throws -> [String: Any] {
        if let known = dateTexts["\(token)/\(itemId)"] { return ["text": known] }
        guard let text = recognizeText(try capturedElement(token: token, id: itemId, inset: 0)).flatMap(dateLabel) else { throw HostError.captureFailed }
        dateTexts["\(token)/\(itemId)"] = text
        return ["text": text]
    }

    func show(token: String, itemId: String) throws -> [String: Any] {
        let (application, app) = try app()
        let (window, element) = try element(token: token, id: itemId)
        guard isAlive(window, in: app) else { forget(token); throw HostError.roomUnavailable }
        showInKakao(window: window, element: element, pid: application.processIdentifier)
        return ["shown": true]
    }

    private var stage = PhotoStage()

    private func mine(token: String, kind: String) throws -> [[String: Any]] {
        let messages = (try read(token: token, position: "bottom")["messages"] as? [[String: Any]]) ?? []
        return messages.filter { ($0["mine"] as? Bool) == true && ($0["kind"] as? String) == kind }
    }

    private func focusedElement(_ app: AXUIElement) -> AXUIElement? {
        KakaoApp.copy(app, kAXFocusedUIElementAttribute).map { $0 as! AXUIElement }
    }

    // The send button sits at the input's level, is pressable and carries a title.
    private func sendButton(of window: AXUIElement, input: AXUIElement) -> AXUIElement? {
        let inputTop = KakaoApp.frame(input)?.minY ?? .greatestFiniteMagnitude
        let buttons = KakaoApp.children(window).filter { button in
            var actions: CFArray?
            AXUIElementCopyActionNames(button, &actions)
            return KakaoApp.role(button) == kAXButtonRole && ((actions as? [String]) ?? []).contains(kAXPressAction)
                && !(KakaoApp.string(button, kAXTitleAttribute) ?? "").isEmpty && (KakaoApp.frame(button)?.minY ?? 0) >= inputTop - 4
        }
        return buttons.count == 1 ? buttons[0] : nil
    }

    func sendText(token: String, text: String, draftAtOpen: String) throws -> [String: Any] {
        let (application, app) = try app()
        let window = try window(token: token)
        guard let field = input(of: window) else { throw HostError.roomUnavailable }
        let current = KakaoApp.string(field, kAXValueAttribute) ?? ""
        guard draftUnchanged(current: current, draftAtOpen: draftAtOpen) else {
            return ["status": "draftChanged", "draft": String(String.UnicodeScalarView(current.unicodeScalars.prefix(10_000)))]
        }
        let before = try mine(token: token, kind: "text").compactMap { $0["text"] as? String }
        try guardian.run {
            guard AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, text as CFString) == .success,
                  normalizeForConfirm(KakaoApp.string(field, kAXValueAttribute) ?? "") == normalizeForConfirm(text) else {
                _ = AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, current as CFString)
                throw HostError.structure
            }
            if let button = sendButton(of: window, input: field), (KakaoApp.copy(button, kAXEnabledAttribute) as? Bool) == true {
                _ = AXUIElementPerformAction(button, kAXPressAction as CFString)
            } else {
                // Return sends only when this room's input is KakaoTalk's focused element.
                _ = AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
                guard let focused = focusedElement(app), CFEqual(focused, field) else {
                    _ = AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, current as CFString)
                    throw HostError.structure
                }
                for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: 36, keyDown: down)?.postToPid(application.processIdentifier) }
            }
        }
        let sent = confirmSent(text: text, before: before, timeout: 5) { try mine(token: token, kind: "text").compactMap { $0["text"] as? String } }
        return ["status": sent ? "sent" : "unconfirmed", "draft": NSNull()]
    }

    func stagePhoto(token: String, format: String, base64: String) throws -> [String: Any] {
        _ = try registry.entry(token)
        return ["stageId": try stage.add(token: token, format: format, base64: base64)]
    }

    private func pasteMenuItem(_ app: AXUIElement) -> AXUIElement? {
        guard let bar = KakaoApp.copy(app, kAXMenuBarAttribute) else { return nil }
        var found: AXUIElement?
        func walk(_ element: AXUIElement, _ depth: Int) {
            guard found == nil, depth < 4 else { return }
            if KakaoApp.string(element, kAXMenuItemCmdCharAttribute) == "V", (KakaoApp.copy(element, kAXMenuItemCmdModifiersAttribute) as? Int) == 0 { found = element; return }
            KakaoApp.children(element).forEach { walk($0, depth + 1) }
        }
        walk(bar as! AXUIElement, 0)
        return found
    }

    // Unverified on a device until the user allows a paste test (spec 7.6a): paste through the menu,
    // press a send button if KakaoTalk shows a confirmation window, then restore the pasteboard.
    func sendPhotos(token: String, stageIds: [String]) throws -> [String: Any] {
        let photos = try stage.photos(token: token, ids: stageIds).map { data -> Data in
            guard let png = pngData(data) else { throw HostError.photoInvalid }
            return png
        }
        let (_, app) = try app()
        let window = try window(token: token)
        guard let field = input(of: window) else { throw HostError.roomUnavailable }
        let before = try mine(token: token, kind: "photo").count
        try guardian.run {
            _ = AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
            guard let focused = focusedElement(app), CFEqual(focused, field), let paste = pasteMenuItem(app) else { throw HostError.structure }
            try withTemporaryPasteboard(.general, items: photos, type: .png) {
                let windowsBefore = KakaoApp.windows(app)
                _ = AXUIElementPerformAction(paste, kAXPressAction as CFString)
                Thread.sleep(forTimeInterval: 1.0)
                for added in KakaoApp.windows(app) where !windowsBefore.contains(where: { CFEqual($0, added) }) {
                    if let button = KakaoApp.children(added).first(where: { ["전송", "보내기", "Send"].contains(KakaoApp.string($0, kAXTitleAttribute) ?? "") }) {
                        _ = AXUIElementPerformAction(button, kAXPressAction as CFString)
                    }
                }
                Thread.sleep(forTimeInterval: 0.5)
            }
        }
        stage.clear(token: token)
        let deadline = Date().addingTimeInterval(5)
        repeat {
            if (try? mine(token: token, kind: "photo").count) ?? 0 > before { return ["status": "sent"] }
            Thread.sleep(forTimeInterval: 0.3)
        } while Date() < deadline
        return ["status": "unconfirmed"]
    }

    func window(token: String) throws -> AXUIElement {
        let entry = try registry.entry(token)
        let (_, app) = try app()
        // A full-screen front window hides every KakaoTalk window from accessibility; the room is kept for later.
        if KakaoApp.windows(app).isEmpty && KakaoApp.frontmostIsFullScreen() { throw HostError.fullScreen }
        guard isAlive(entry.window, in: app) else { forget(token); throw HostError.roomUnavailable }
        return entry.window
    }

    func inputElement(token: String) throws -> AXUIElement {
        guard let field = input(of: try window(token: token)) else { throw HostError.roomUnavailable }
        return field
    }

    private func multi(_ element: AXUIElement, _ attributes: CFArray) -> [AnyObject]? {
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, attributes, AXCopyMultipleAttributeOptions(rawValue: 0), &values) == .success else { return nil }
        return values as? [AnyObject]
    }

    private func readRows(_ rows: ArraySlice<AXUIElement>) -> (rows: [RoomRow], elements: [[AXUIElement]]) {
        var parsed: [RoomRow] = []
        var elements: [[AXUIElement]] = []
        for row in rows.prefix(600) {
            guard let cell = KakaoApp.children(row).first else { parsed.append(RoomRow(cells: [])); elements.append([]); continue }
            let parts = KakaoApp.children(cell)
            elements.append(parts)
            parsed.append(RoomRow(cells: parts.map { part in
                guard let values = multi(part, partAttributes).flatMap(decodePart) else { return RoomNode(role: "", frame: .zero, value: nil, hasDescription: false, pressable: false, links: []) }
                var pressable = false
                if values.role == kAXButtonRole {
                    var actions: CFArray?
                    AXUIElementCopyActionNames(part, &actions)
                    pressable = ((actions as? [String]) ?? []).contains(kAXPressAction)
                }
                let links = values.role == kAXTextAreaRole ? values.children.compactMap { link -> String? in
                    guard let pair = multi(link, [kAXURLAttribute, kAXTitleAttribute] as CFArray), pair.count == 2 else { return nil }
                    return (pair[0] as? URL)?.absoluteString ?? (pair[1] as? String)
                } : []
                return RoomNode(role: values.role, frame: values.frame,
                                value: [kAXStaticTextRole, kAXTextAreaRole].contains(values.role) ? values.value : nil,
                                hasDescription: !(values.description ?? "").isEmpty, pressable: pressable, links: links)
            }))
        }
        return (parsed, elements)
    }

    // The oldest row element each room has delivered, so an 'older' read continues right above it.
    private var oldestRow: [String: AXUIElement] = [:]

    func read(token: String, position: String) throws -> [String: Any] {
        let window = try window(token: token)
        guard let (area, table) = messageTable(of: window), let frame = KakaoApp.frame(window) else { throw HostError.structure }
        var all = KakaoApp.children(table)
        let index = { (rows: [AXUIElement]) -> Int? in self.oldestRow[token].flatMap { oldest in rows.firstIndex { CFEqual($0, oldest) } } }
        var atStart = false
        let range: Range<Int>
        if position == "older" {
            if needsOlderRows(oldest: index(all)), let bar = KakaoApp.copy(area, kAXVerticalScrollBarAttribute) {
                let before = all.count
                try guardian.run {
                    _ = AXUIElementSetAttributeValue(bar as! AXUIElement, kAXValueAttribute as CFString, 0.0 as CFNumber)
                    Thread.sleep(forTimeInterval: 0.6)
                }
                all = KakaoApp.children(table)
                try guardian.run { _ = AXUIElementSetAttributeValue(bar as! AXUIElement, kAXValueAttribute as CFString, 1.0 as CFNumber) }
                atStart = all.count == before && (index(all) ?? 0) <= olderBatch
            }
            range = olderRowRange(oldest: index(all), count: all.count)
        } else {
            range = bottomRowRange(count: all.count)
        }
        let (rows, elements) = readRows(all[range])
        if let first = range.first, index(all).map({ first < $0 }) ?? true { oldestRow[token] = all[first] }
        var messages: [[String: Any]] = parseRoom(rows, window: frame).map { message in
            let ids = message.imageNodes.map { id(for: elements[message.rowIndex][$0], token: token) }
            return messageJSON(message, imageIds: message.kind == "photo" ? ids : [], itemId: ids.first)
        }
        messages = position == "bottom" ? Array(messages.suffix(400)) : Array(messages.prefix(400))
        var data: [String: Any] = ["messages": messages, "atStart": atStart, "observedAt": ISO8601DateFormatter().string(from: Date())]
        // Keep the reply under the 256KB room-message cap by dropping the messages farthest from the read position.
        while let encoded = try? JSONSerialization.data(withJSONObject: data), encoded.count > 250_000, !messages.isEmpty {
            if position == "bottom" { messages.removeFirst() } else { messages.removeLast() }
            data["messages"] = messages
        }
        return data
    }

    func close(token: String, draft: String) throws -> [String: Any] {
        let entry = try registry.entry(token)
        let (_, app) = try app()
        defer { forget(token) }
        guard isAlive(entry.window, in: app) else { return ["closed": true] }
        try guardian.run {
            if let field = input(of: entry.window), (KakaoApp.string(field, kAXValueAttribute) ?? "") != draft {
                _ = AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, draft as CFString)
            }
            // The window closes even if it was already open: an open room window keeps marking messages read.
            if let button = KakaoApp.copy(entry.window, kAXCloseButtonAttribute) {
                _ = AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString)
            }
        }
        return ["closed": true]
    }

    func closeAll() {
        for token in Array(registry.entries.keys) {
            guard let entry = try? registry.entry(token),
                  let button = KakaoApp.copy(entry.window, kAXCloseButtonAttribute) else { continue }
            _ = AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString)
        }
    }

    private func forget(_ token: String) {
        registry.remove(token)
        oldestRow.removeValue(forKey: token)
        dateTexts = dateTexts.filter { !$0.key.hasPrefix(token + "/") }
        stage.clear(token: token)
        elementIDs.removeValue(forKey: token)
    }
}
