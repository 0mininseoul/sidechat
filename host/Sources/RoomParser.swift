import Foundation
import CoreGraphics

// One element inside a KakaoTalk room message cell, as read from accessibility (spec 12a).
struct RoomNode {
    let role: String
    let frame: CGRect
    let value: String?
    let hasDescription: Bool
    let pressable: Bool
    let links: [String]
}

struct RoomRow { let cells: [RoomNode] }

struct RoomMessage: Equatable {
    let kind: String
    let mine: Bool
    let sender: String?
    let time: String?
    let text: String?
    let unreadCount: Int?
    let imageNodes: [Int]
    let imageFrames: [CGRect]
    let width: Int?
    let height: Int?
    let urls: [String]
    let rowIndex: Int
}

// "오후 2:05", or "14:05" on a Mac set to 24-hour time (2026-11-06 user request).
private let timePattern = "\\A(?:(?:오전|오후) \\d{1,2}|[01]?\\d|2[0-3]):[0-5]\\d\\z"
private let countPattern = "\\A\\d{1,3}\\z"
private let countedTimePattern = "\\A\\d{1,3}\\s+(?:(?:오전|오후) \\d{1,2}|[01]?\\d|2[0-3]):[0-5]\\d\\z"
// Any clock on its own, in a format this build may not know, with or without a count before it.
private let bareTimePattern = "\\A(\\d{1,3}\\s+)?((오전|오후|AM|PM|am|pm)\\s*)?\\d{1,2}:\\d{2}(:\\d{2})?(\\s*(AM|PM|am|pm))?\\z"
private let urlPattern = try! NSRegularExpression(pattern: "https?://[^\\s<>\"']+")

private func matches(_ value: String?, _ pattern: String) -> Bool {
    guard let value else { return false }
    return value.trimmingCharacters(in: .whitespacesAndNewlines).range(of: pattern, options: .regularExpression) != nil
}

func looksLikeTime(_ value: String?) -> Bool { matches(value, bareTimePattern) }

// While someone has yet to read a message, KakaoTalk joins the unread count and the time in one text.
private func countAndTime(_ value: String?) -> (count: Int?, time: String)? {
    guard let value, matches(value, countedTimePattern) else { return nil }
    let parts = value.split(whereSeparator: \.isWhitespace).map(String.init)
    return (Int(parts[0]), parts.dropFirst().joined(separator: " "))
}

private func urls(in text: String, links: [String]) -> [String] {
    var found = urlPattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { (text as NSString).substring(with: $0.range) }
    found = found.map { $0.replacingOccurrences(of: "[.,!?;:)\\]}'\"…]+$", with: "", options: .regularExpression) }
    for link in links where link.lowercased().hasPrefix("http") && !found.contains(link) { found.append(link) }
    return Array(found.prefix(20))
}

// KakaoTalk 26.9 puts two small pressable buttons under a message that has reactions (measured 2026-11-05, 24pt, no
// description). Reactions are left out (spec 2), and these buttons must not make the row look like a link card.
func isReactionButton(_ node: RoomNode) -> Bool {
    node.role == "AXButton" && node.pressable && !node.hasDescription
        && node.frame.width <= 28 && node.frame.height <= 28 && abs(node.frame.width - node.frame.height) <= 2
}

// KakaoTalk's mark of where the reader stopped. It comes as a text with no sender, time or count of its own.
let readMarkerText = "여기까지 읽었습니다"

// Reads message rows without guessing: link-card rows are skipped (Sidechat draws its own card from the URL),
// unrecognized rows become "unknown". A date divider has no readable text, so it becomes a "date" message whose
// label is read later from a capture. A photo bundle stays one message with every image in it.
func parseRoom(_ rows: [RoomRow], window: CGRect) -> [RoomMessage] {
    var messages: [RoomMessage] = []
    var lastSender: String?
    for (rowIndex, row) in rows.enumerated() {
        let cells = row.cells
        guard !cells.isEmpty else { continue }
        if cells.count == 1, cells[0].role == "AXButton", !cells[0].hasDescription, !cells[0].pressable, cells[0].frame.height <= 40 {
            messages.append(RoomMessage(kind: "date", mine: false, sender: nil, time: nil, text: nil, unreadCount: nil, imageNodes: [0],
                                        imageFrames: [cells[0].frame], width: nil, height: nil, urls: [], rowIndex: rowIndex))
            continue
        }
        if cells.filter({ $0.role == "AXButton" && $0.pressable && !isReactionButton($0) }).count >= 2 { continue }

        let isSquare = { (f: CGRect) in abs(f.width - f.height) <= 2 }
        let profile = cells.contains { $0.role == "AXButton" && $0.hasDescription && (34...40).contains($0.frame.width) && isSquare($0.frame) }
        let share = cells.contains { $0.role == "AXButton" && $0.hasDescription && (28...33).contains($0.frame.width) && isSquare($0.frame) }
        let statics = cells.filter { $0.role == "AXStaticText" }
        let joined = statics.lazy.compactMap { countAndTime($0.value) }.first
        let time = joined?.time ?? statics.first { matches($0.value, timePattern) }?.value
        let count = joined?.count ?? statics.first { matches($0.value, countPattern) }?.value.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        let names = statics.filter { !looksLikeTime($0.value) && !matches($0.value, countPattern) && !($0.value ?? "").isEmpty }
        let textAreas = cells.filter { $0.role == "AXTextArea" }
        let text = textAreas.compactMap(\.value).filter { !$0.isEmpty }.joined(separator: "\n")
        let links = textAreas.flatMap(\.links)
        // An image that holds a text area is the bubble behind that text, not content.
        let contentImages = cells.indices.filter { index in
            cells[index].role == "AXImage" && !textAreas.contains { cells[index].frame.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
        }
        // The whole bundle decides: its first image can sit left of the middle on either side.
        let imageFrames = contentImages.map { cells[$0].frame }
        let main = textAreas.first?.frame ?? imageFrames.dropFirst().reduce(imageFrames.first) { $0?.union($1) }
        let mine = (main?.midX ?? 0) > window.midX
        // The read marker is a divider (2026-11-06 user report). A message someone sends with the same words has a time,
        // a count or a name with it, or comes from me.
        if !mine, !profile, time == nil, count == nil, contentImages.isEmpty, links.isEmpty, textAreas.count == 1,
           text.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: ".")) == readMarkerText {
            messages.append(RoomMessage(kind: "system", mine: false, sender: nil, time: nil, text: readMarkerText, unreadCount: nil, imageNodes: [],
                                        imageFrames: [], width: nil, height: nil, urls: [], rowIndex: rowIndex))
            continue
        }
        let sender: String? = mine ? nil : (profile ? names.first?.value : lastSender)
        if !mine { lastSender = sender }
        let base = { (kind: String, text: String?, images: [Int]) -> RoomMessage in
            let frames = images.map { cells[$0].frame }
            let box = frames.dropFirst().reduce(frames.first ?? .null) { $0.union($1) }
            return RoomMessage(kind: kind, mine: mine, sender: sender, time: time, text: text, unreadCount: count, imageNodes: images,
                               imageFrames: frames, width: frames.isEmpty ? nil : Int(box.width.rounded()), height: frames.isEmpty ? nil : Int(box.height.rounded()),
                               urls: text.map { urls(in: $0, links: links) } ?? [], rowIndex: rowIndex)
        }
        let body: String? = text.isEmpty ? nil : text
        // KakaoTalk shows only the start of a long text and ends it with an ellipsis; such a text points at its text
        // area, so the panel can show the whole of it in KakaoTalk.
        let cut = body.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.map { $0.hasSuffix("…") || $0.hasSuffix("...") } ?? false
        let textItem = cut ? cells.indices.first { cells[$0].role == "AXTextArea" }.map { [$0] } ?? [] : []
        if !contentImages.isEmpty {
            let first = cells[contentImages[0]].frame
            if !share, contentImages.count == 1, isSquare(first) || abs(first.width - first.height) <= max(first.width, first.height) * 0.15, (60...220).contains(first.width) {
                messages.append(base("emoticon", body, [contentImages[0]]))
            } else {
                messages.append(base("photo", nil, contentImages))
                if let body { messages.append(base("text", body, [])) }
            }
        } else if let body {
            messages.append(base("text", body, textItem))
        } else {
            messages.append(base("unknown", nil, []))
        }
    }
    return messages
}

// The row must still be the room the user clicked; duplicate titles are refused rather than guessed.
// A room's rows among these: the one still showing what the list showed, otherwise every row with its name
// (a new message changes the preview). Many rooms share a name, so a name alone proves little.
func roomRows(title: String, preview: String?, time: String?, in chats: [Chat]) throws -> (exact: Chat?, named: [Chat]) {
    let named = chats.filter { $0.title == title }
    let exact = named.filter { $0.preview == preview && $0.time == time }
    guard exact.count <= 1 else { throw HostError.roomAmbiguous }
    return (exact.first, named)
}

// A window is the room only if its title is the room's name (spec 6.7). The title and the list row can differ in how
// Hangul is composed and in spaces at the ends, never in the name itself.
func windowIsRoom(title: String?, room: String) -> Bool {
    let name = { (text: String) in text.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping }
    guard let title, !name(room).isEmpty else { return false }
    return name(title) == name(room)
}

// An open window says only what its room is called, and many rooms share a name, so it is used only when the whole
// list shows one room with that name.
func checkReuse(titleRows: Int?) throws {
    guard let titleRows else { throw HostError.roomListPending }
    guard titleRows == 1 else { throw HostError.roomAmbiguous }
}

// Return opens the selected list row only when KakaoTalk's focus is in the list window and not on any text input;
// a Return that reached a room input would send its text.
func safeToPressReturn(focusedRole: String?, inListWindow: Bool) -> Bool {
    guard inListWindow, let role = focusedRole else { return false }
    return !["AXTextArea", "AXTextField", "AXSearchField", "AXComboBox"].contains(role)
}

struct RoomRegistry<Window> {
    struct Entry {
        let window: Window
        let title: String
    }
    private(set) var entries: [String: Entry] = [:]

    mutating func add(_ window: Window, title: String) -> String {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
        var token: String
        repeat { token = String((0..<24).map { _ in alphabet.randomElement()! }) } while entries[token] != nil
        entries[token] = Entry(window: window, title: title)
        return token
    }
    func entry(_ token: String) throws -> Entry {
        guard let entry = entries[token] else { throw HostError.roomToken }
        return entry
    }
    mutating func remove(_ token: String) { entries.removeValue(forKey: token) }
}

// Opening a room presses a key in KakaoTalk, so it is reported as failed if that brought KakaoTalk forward. KakaoTalk
// already in front, or the user going elsewhere, is the user's doing. Sends stay outside: a press cannot be undone, so
// only the message appearing says how they went.
struct FocusGuard {
    let kakaoInFront: () -> Bool
    func run<T>(_ body: () throws -> T) throws -> T {
        let wasInFront = kakaoInFront()
        let result = try body()
        guard wasInFront || !kakaoInFront() else { throw HostError.focusGuard }
        return result
    }
}

private func capped(_ text: String?, _ limit: Int) -> Any {
    guard let text else { return NSNull() }
    return String(String.UnicodeScalarView(text.unicodeScalars.prefix(limit)))
}

// Wire form of one message, trimmed to the protocol limits so an unusual message can never make the
// extension reject the whole reply.
func messageJSON(_ m: RoomMessage, imageIds: [String], itemId: String?) -> [String: Any] {
    let size = { (value: Int?) -> Any in value.flatMap { $0 > 0 ? $0 : nil } ?? NSNull() }
    // Bundle images keep their place inside the bundle's box so the view can lay them out like KakaoTalk.
    let box = m.imageFrames.dropFirst().reduce(m.imageFrames.first ?? .null) { $0.union($1) }
    let images: [[String: Any]] = imageIds.count == m.imageFrames.count ? zip(imageIds, m.imageFrames).prefix(20).compactMap { id, frame in
        guard frame.width >= 1, frame.height >= 1 else { return nil }
        return ["imageId": id, "x": Int((frame.minX - box.minX).rounded()), "y": Int((frame.minY - box.minY).rounded()),
                "width": Int(frame.width.rounded()), "height": Int(frame.height.rounded())]
    } : []
    let imageId = imageIds.first
    return ["kind": m.kind, "mine": m.mine, "sender": capped(m.sender, 500), "time": capped(m.time, 100),
            "text": capped(m.text, 10_000), "unreadCount": m.unreadCount as Any? ?? NSNull(),
            "imageId": imageId as Any? ?? NSNull(), "itemId": itemId as Any? ?? NSNull(),
            "width": size(m.width), "height": size(m.height), "images": images,
            "urls": Array(m.urls.filter { $0.count <= 2048 }.prefix(20))]
}
