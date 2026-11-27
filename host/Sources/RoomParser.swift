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
    // Inside a scroll area of the row, such as a channel's carousel (spec 7.27).
    var nested = false
    // A button's description; KakaoTalk 26.10 names a date divider's date there (spec 7.34).
    var label: String? = nil
}

struct RoomRow {
    let cells: [RoomNode]
    // Where the row starts on screen. KakaoTalk 26.10 tells a reply only by the space above its text (2026-11-27).
    var top: CGFloat? = nil
}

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
    // The bubble of a reply, whose top part shows whom it answers and what (spec 7.26).
    var replyNode: Int? = nil
    // A channel card whose buttons only KakaoTalk can show; the text's item is those buttons.
    var buttons = false
}

// A channel card's buttons: pressable, no description, not a reaction. Their labels are not exposed, and asking for
// their title takes seconds, so cards are told by shape (measured 2026-11-07).
private func isCardButton(_ node: RoomNode) -> Bool { node.role == "AXButton" && node.pressable && !node.hasDescription && !isReactionButton(node) }

// A reply's bubble holds "…에게 답장" and the quoted text above the reply's own text, drawn only (measured 2026-11-07:
// a plain text starts 8pt below its bubble's top, a reply's 57pt). The part above the text, or nil for a plain text.
func replyQuoteRect(bubble: CGRect, text: CGRect) -> CGRect? {
    let top = text.minY - bubble.minY
    guard top >= 30 else { return nil }
    return CGRect(x: bubble.minX, y: bubble.minY, width: bubble.width, height: top - 2)
}

// KakaoTalk 26.10 draws no bubble (2026-11-27): the text area is as wide as the bubble, and a reply's "…에게 답장" and
// quote are drawn in the space between the row's top, or the sender's name, and the text (67pt; a plain text 13-18pt).
func quoteTop(row: CGFloat, text: CGRect, others: [CGRect]) -> CGFloat {
    // Only what is above the text: the profile picture sits beside it.
    others.filter { $0.maxY <= text.minY + 1 && $0.maxX > text.minX && $0.minX < text.maxX }.map(\.maxY).reduce(row, max)
}

func replyQuoteAbove(text: CGRect, top: CGFloat) -> CGRect? {
    guard text.minY - top >= 30 else { return nil }
    return CGRect(x: text.minX - 8, y: top + 2, width: text.width + 16, height: text.minY - top - 4)
}

struct ReplyLabel: Equatable {
    let to: String?
    let quote: String?
}

// Lines read from a reply's quote: "이름에게 답장" names whom it answers, the rest is the quoted text.
func replyLabel(lines: [String]) -> ReplyLabel? {
    var lines = lines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    guard !lines.isEmpty else { return nil }
    var to: String?
    if let index = lines.firstIndex(where: { $0.range(of: "\\S\\s*에게 답장\\z", options: .regularExpression) != nil }) {
        let line = lines.remove(at: index)
        to = String(line[..<line.range(of: "에게 답장", options: .backwards)!.lowerBound]).trimmingCharacters(in: .whitespaces)
    }
    let quote = lines.joined(separator: " ")
    return ReplyLabel(to: to, quote: quote.isEmpty ? nil : String(quote.prefix(300)))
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
        // A date divider: one button that does nothing, wider than a profile picture. KakaoTalk 26.10 names its date in
        // the description (2026-11-26); 26.9 drew it only, so it is then read from a capture.
        if cells.count == 1, cells[0].role == "AXButton", !cells[0].pressable, cells[0].frame.height <= 40, cells[0].frame.width >= 100 {
            let named = cells[0].label.flatMap(dateLabel)
            // A divider that names its date needs no capture, so it carries no item to capture.
            messages.append(RoomMessage(kind: "date", mine: false, sender: nil, time: nil, text: named, unreadCount: nil, imageNodes: named == nil ? [0] : [],
                                        imageFrames: named == nil ? [cells[0].frame] : [], width: nil, height: nil, urls: [], rowIndex: rowIndex))
            continue
        }
        // KakaoTalk's notices (someone joined or left, the read marker) are one text area with no bubble, name or time,
        // in the middle of the window. KakaoTalk 26.10 draws messages without bubbles too, so a lone text area that
        // starts in the others' message column, 60pt from the left (2026-11-26), or sits off the middle is a message.
        if cells.count == 1, cells[0].role == "AXTextArea", let notice = cells[0].value?.trimmingCharacters(in: .whitespacesAndNewlines), !notice.isEmpty,
           abs(cells[0].frame.midX - window.midX) <= 8, cells[0].frame.minX - window.minX > 72 {
            let marker = notice.trimmingCharacters(in: CharacterSet(charactersIn: ".")) == readMarkerText
            messages.append(RoomMessage(kind: "system", mine: false, sender: nil, time: nil, text: marker ? readMarkerText : String(notice.prefix(10_000)), unreadCount: nil,
                                        imageNodes: [], imageFrames: [], width: nil, height: nil, urls: [], rowIndex: rowIndex))
            continue
        }
        // A channel's notice above its card: a text over a wide button, nothing else (spec 7.27).
        if cells.count == 2, let area = cells.first(where: { $0.role == "AXTextArea" }), let cover = cells.first(where: { $0.role == "AXButton" }),
           cover.pressable, !cover.hasDescription, cover.frame.contains(CGPoint(x: area.frame.midX, y: area.frame.midY)),
           let notice = area.value?.trimmingCharacters(in: .whitespacesAndNewlines), !notice.isEmpty {
            messages.append(RoomMessage(kind: "system", mine: false, sender: nil, time: nil, text: String(notice.prefix(10_000)), unreadCount: nil,
                                        imageNodes: [], imageFrames: [], width: nil, height: nil, urls: [], rowIndex: rowIndex))
            continue
        }

        let isSquare = { (f: CGRect) in abs(f.width - f.height) <= 2 }
        let top = cells.filter { !$0.nested }
        let profile = top.contains { $0.role == "AXButton" && $0.hasDescription && (34...40).contains($0.frame.width) && isSquare($0.frame) }
        let share = top.contains { $0.role == "AXButton" && $0.hasDescription && (28...33).contains($0.frame.width) && isSquare($0.frame) }
        let statics = top.filter { $0.role == "AXStaticText" }
        let joined = statics.lazy.compactMap { countAndTime($0.value) }.first
        let time = joined?.time ?? statics.first { matches($0.value, timePattern) }?.value
        let count = joined?.count ?? statics.first { matches($0.value, countPattern) }?.value.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        let names = statics.filter { !looksLikeTime($0.value) && !matches($0.value, countPattern) && !($0.value ?? "").isEmpty }

        // Channel messages (spec 7.27): a carousel of cards, or one card. Each card is its image, when it can be
        // captured, and its text, which points at the card's buttons. The image was left out while its capture came out
        // misplaced (spec 7.29); the channel's menu panel had been captured with the window (spec 7.35).
        // A card's bubble is two pressable buttons of the same frame; a link card's two buttons differ in height.
        let cardButtons = cells.indices.filter { isCardButton(cells[$0]) }
        let paired = cardButtons.filter { index in
            cells[index].frame.height >= 100 && cardButtons.contains { $0 != index && cells[$0].nested == cells[index].nested
                && abs(cells[$0].frame.minX - cells[index].frame.minX) <= 1 && abs(cells[$0].frame.minY - cells[index].frame.minY) <= 1
                && abs(cells[$0].frame.width - cells[index].frame.width) <= 1 && abs(cells[$0].frame.height - cells[index].frame.height) <= 1 }
        }
        if !paired.isEmpty {
            let sender = profile ? names.first?.value : lastSender
            lastSender = sender
            var bubbles: [Int] = []
            for index in paired where !bubbles.contains(where: { cells[$0].frame.contains(CGPoint(x: cells[index].frame.midX, y: cells[index].frame.midY)) }) {
                bubbles.append(index)
            }
            for bubble in bubbles.sorted(by: { cells[$0].frame.minX < cells[$1].frame.minX }) {
                let box = cells[bubble].frame
                let members = cells.indices.filter { $0 != bubble && cells[$0].nested == cells[bubble].nested && box.contains(CGPoint(x: cells[$0].frame.midX, y: cells[$0].frame.midY)) }
                let image = members.filter { cells[$0].role == "AXImage" && !cells[$0].hasDescription && min(cells[$0].frame.width, cells[$0].frame.height) >= 60 }
                    .max { cells[$0].frame.width * cells[$0].frame.height < cells[$1].frame.width * cells[$1].frame.height }
                let areas = members.filter { cells[$0].role == "AXTextArea" }
                let bodyEnd = areas.map { cells[$0].frame.maxY }.max() ?? box.minY
                // A lone card's statics below its text are the channel's footer; a carousel card's last line is its own.
                let texts = members.filter { [ "AXStaticText", "AXTextArea" ].contains(cells[$0].role) && (cells[bubble].nested || cells[$0].frame.minY < bodyEnd) }
                    .sorted { (cells[$0].frame.minY, cells[$0].frame.minX) < (cells[$1].frame.minY, cells[$1].frame.minX) }
                // A label and its value sit side by side; KakaoTalk shows them as one line.
                var lines: [[Int]] = []
                for index in texts {
                    if let last = lines.last?.last, abs(cells[last].frame.minY - cells[index].frame.minY) <= 3 { lines[lines.count - 1].append(index) } else { lines.append([index]) }
                }
                let text = lines.map { $0.compactMap { cells[$0].value?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "  ") }
                    .filter { !$0.isEmpty }.joined(separator: "\n")
                let action = members.filter { isCardButton(cells[$0]) && !paired.contains($0) && cells[$0].frame.height < 130 && cells[$0].frame.minY >= bodyEnd - 2 }
                    .max { cells[$0].frame.minY < cells[$1].frame.minY }
                let message = { (kind: String, text: String?, nodes: [Int]) -> RoomMessage in
                    let frames = nodes.map { cells[$0].frame }
                    return RoomMessage(kind: kind, mine: false, sender: sender, time: time, text: text, unreadCount: count, imageNodes: nodes, imageFrames: frames,
                                       width: frames.first.map { Int($0.width.rounded()) }, height: frames.first.map { Int($0.height.rounded()) },
                                       urls: text.map { urls(in: $0, links: members.flatMap { cells[$0].links }) } ?? [], rowIndex: rowIndex)
                }
                if let image, cells[image].frame.minX >= window.minX - 1, cells[image].frame.maxX <= window.maxX + 1 { messages.append(message("photo", nil, [image])) }
                if !text.isEmpty {
                    var card = message("text", String(text.prefix(10_000)), action.map { [$0] } ?? [])
                    card.buttons = action != nil
                    messages.append(card)
                }
            }
            continue
        }
        if cells.filter({ $0.role == "AXButton" && $0.pressable && !isReactionButton($0) }).count >= 2 { continue }

        let textAreas = top.filter { $0.role == "AXTextArea" }
        let text = textAreas.compactMap(\.value).filter { !$0.isEmpty }.joined(separator: "\n")
        let links = textAreas.flatMap(\.links)
        // An image that holds a text area is the bubble behind that text, not content.
        // A small image with a description is a channel's badge, not content (spec 7.27).
        let contentImages = cells.indices.filter { index in
            cells[index].role == "AXImage" && !cells[index].nested && !textAreas.contains { cells[index].frame.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
                && !(cells[index].hasDescription && max(cells[index].frame.width, cells[index].frame.height) < 60)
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
        // An item alert's title sits above its fields as a wide label; labels below them are its footer (spec 7.27).
        let firstArea = textAreas.map(\.frame.minY).min() ?? -.greatestFiniteMagnitude
        let titles = names.dropFirst(profile ? 1 : 0).filter { $0.frame.width >= 150 && $0.frame.maxY <= firstArea + 2 }.compactMap(\.value)
        let body: String? = text.isEmpty ? nil : (titles + [text]).joined(separator: "\n")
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
            var message = base("text", body, textItem)
            if let area = textAreas.first, let bubble = cells.indices.first(where: { cells[$0].role == "AXImage" && cells[$0].frame.contains(CGPoint(x: area.frame.midX, y: area.frame.midY)) }),
               replyQuoteRect(bubble: cells[bubble].frame, text: area.frame) != nil {
                message.replyNode = bubble
            } else if let area = textAreas.first, let rowTop = row.top, !cells.contains(where: { $0.role == "AXImage" && $0.frame.contains(CGPoint(x: area.frame.midX, y: area.frame.midY)) }),
                      replyQuoteAbove(text: area.frame, top: quoteTop(row: rowTop, text: area.frame, others: top.filter { $0.frame != area.frame }.map(\.frame))) != nil {
                // The row itself comes right after its parts, so the whole quote can be brought on screen.
                message.replyNode = cells.count
            }
            messages.append(message)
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

// After Return, windows on other desktops can show up beside the new room window (2026-11-18), so of several new
// windows the one with the room's name is the room. New windows still without a name are waited for.
enum OpenedWindow<Window: Equatable>: Equatable {
    case found(Window)
    case wait
    case ambiguous
}

func openedWindow<Window: Equatable>(added: [Window], named: (Window) -> Bool) -> OpenedWindow<Window> {
    if added.count == 1 { return .found(added[0]) }
    let rooms = added.filter(named)
    if rooms.count == 1 { return .found(rooms[0]) }
    return rooms.count > 1 ? .ambiguous : .wait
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

// What of the message area is not under another part of the window: a bar across its top or bottom edge (less than a
// third of its height) takes that edge's strip away; anything inside is part of the messages' own drawing.
func uncoveredViewport(_ viewport: CGRect, covers: [CGRect]) -> CGRect {
    var top = viewport.minY, bottom = viewport.maxY
    for cover in covers where cover.intersects(viewport) && cover.width >= 40 && cover.height < viewport.height / 3 {
        if cover.minY <= viewport.minY + 2 { top = max(top, cover.maxY) }
        else if cover.maxY >= viewport.maxY - 2 { bottom = min(bottom, cover.minY) }
    }
    return CGRect(x: viewport.minX, y: top, width: viewport.width, height: max(0, bottom - top))
}

// Focus may move off the list's search field onto the list only while the user is not in KakaoTalk, so nothing they
// type is cut off; a room window's input never gives up focus to an open.
func mayMoveFocusToList(focusedRole: String?, inListWindow: Bool, kakaoFrontmost: Bool) -> Bool {
    guard inListWindow, !kakaoFrontmost, let role = focusedRole else { return false }
    return ["AXTextField", "AXSearchField", "AXComboBox"].contains(role)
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
func messageJSON(_ m: RoomMessage, imageIds: [String], itemId: String?, replyId: String? = nil) -> [String: Any] {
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
            "urls": Array(m.urls.filter { $0.count <= 2048 }.prefix(20)), "replyId": replyId as Any? ?? NSNull(), "buttons": m.buttons]
}
