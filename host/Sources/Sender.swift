import Foundation
import AppKit
import UniformTypeIdentifiers

// Sending text and photos into a KakaoTalk room (spec 6.7, 6.7a, 7.6, 7.6a). Each send runs once:
// an unconfirmed send is reported as such and never retried, so a message cannot go out twice.

func normalizeForConfirm(_ text: String) -> String {
    text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        .precomposedStringWithCanonicalMapping
        .replacingOccurrences(of: "\\s+\\z", with: "", options: .regularExpression)
}

// The KakaoTalk input must still hold what Sidechat showed as the draft; otherwise the user changed it there.
func draftUnchanged(current: String, draftAtOpen: String) -> Bool {
    normalizeForConfirm(current) == normalizeForConfirm(draftAtOpen)
}

// One message as a send check compares it. KakaoTalk shows a time only on the last message of each minute, so a
// message loses its time when a newer one arrives; a missing time matches any time.
struct SentCheckItem {
    let kind: String
    let mine: Bool
    let sender: String?
    let time: String?
    let text: String

    init(kind: String, mine: Bool, sender: String? = nil, time: String? = nil, text: String = "") {
        self.kind = kind
        self.mine = mine
        self.sender = sender
        self.time = time
        self.text = normalizeForConfirm(text)
    }

    init(_ message: [String: Any]) {
        self.init(kind: message["kind"] as? String ?? "", mine: message["mine"] as? Bool ?? false, sender: message["sender"] as? String,
                  time: message["time"] as? String, text: message["text"] as? String ?? "")
    }

    func same(as other: SentCheckItem) -> Bool {
        kind == other.kind && mine == other.mine && sender == other.sender && text == other.text
            && (time == other.time || time == nil || other.time == nil)
    }
}

// What a newer bottom read shows below the end of an older one: the longest end of `before` found in `after`, at its
// first place, as the panel lines up its thread. nil when the two share nothing, as when more arrived than a read holds.
func messagesBelow(_ before: [SentCheckItem], in after: [SentCheckItem]) -> [SentCheckItem]? {
    guard !before.isEmpty else { return after }
    for length in stride(from: min(before.count, after.count), through: 1, by: -1) {
        let tail = before.suffix(length)
        for start in 0...(after.count - length) where zip(tail, after[start..<(start + length)]).allSatisfy({ $0.same(as: $1) }) {
            return Array(after[(start + length)...])
        }
    }
    return nil
}

// A send is confirmed once a message of mine that `matches` accepts shows below what the room ended with before it.
// The bottom read keeps a fixed number of rows, so counting alone misses a send that pushed an equal message out at the
// top; counting is left for reads that share nothing.
func sentSeen(before: [SentCheckItem], after: [SentCheckItem], matches: (SentCheckItem) -> Bool) -> Bool {
    guard let below = messagesBelow(before, in: after) else {
        return after.filter { $0.mine && matches($0) }.count > before.filter { $0.mine && matches($0) }.count
    }
    return below.contains { $0.mine && matches($0) }
}

func confirmSent(text: String, before: [SentCheckItem], timeout: TimeInterval, interval: TimeInterval = 0.3, read: () throws -> [SentCheckItem]) -> Bool {
    let target = normalizeForConfirm(text)
    let deadline = Date().addingTimeInterval(timeout)
    repeat {
        if let now = try? read(), sentSeen(before: before, after: now, matches: { $0.kind == "text" && $0.text == target }) { return true }
        Thread.sleep(forTimeInterval: interval)
    } while Date() < deadline
    return false
}

// Presses a menu's plain paste item. Anything else closes the menu again, so it cannot stay on screen.
// The input's menu shows no shortcuts, so the title is all that names the item.
func pressPaste<Item>(items: [Item], title: (Item) -> String?, isEnabled: (Item) -> Bool, press: (Item) -> Void, close: () -> Void) -> Bool {
    guard let item = items.first(where: { ["붙여넣기", "Paste"].contains(title($0) ?? "") }), isEnabled(item) else {
        close()
        return false
    }
    press(item)
    return true
}

func photoSendButton<Button>(_ buttons: [Button], title: (Button) -> String?) -> Button? {
    buttons.first { button in
        let name = title(button) ?? ""
        return ["전송", "보내기", "Send"].contains(name) || name.hasSuffix(" 전송")
    }
}

func whenAppears<Value>(timeout: TimeInterval, interval: TimeInterval, find: () -> Value?) -> Value? {
    let deadline = Date().addingTimeInterval(timeout)
    repeat {
        if let found = find() { return found }
        Thread.sleep(forTimeInterval: interval)
    } while Date() < deadline
    return nil
}

// Puts photos on the pasteboard for one paste and always restores what the user had there.
func withTemporaryPasteboard<T>(_ board: NSPasteboard, items: [Data], type: NSPasteboard.PasteboardType, _ body: () throws -> T) rethrows -> T {
    let saved: [[(NSPasteboard.PasteboardType, Data)]] = (board.pasteboardItems ?? []).map { item in
        item.types.compactMap { kind in item.data(forType: kind).map { (kind, $0) } }
    }
    board.clearContents()
    board.writeObjects(items.map { data in let item = NSPasteboardItem(); item.setData(data, forType: type); return item })
    defer {
        board.clearContents()
        board.writeObjects(saved.map { pairs in
            let item = NSPasteboardItem()
            pairs.forEach { item.setData($0.1, forType: $0.0) }
            return item
        })
    }
    return try body()
}

// Photos waiting to be sent, held in memory per room token only.
struct PhotoStage {
    private var staged: [String: [(id: String, data: Data)]] = [:]
    private var counter = 0

    mutating func add(token: String, format: String, base64: String) throws -> String {
        guard let data = Data(base64Encoded: base64), !data.isEmpty else { throw HostError.photoInvalid }
        guard data.count <= 20 * 1024 * 1024 else { throw HostError.photoTooLarge }
        guard (staged[token]?.count ?? 0) < 10 else { throw HostError.photoInvalid }
        counter += 1
        let id = "stage-\(counter)"
        staged[token, default: []].append((id, data))
        return id
    }

    func photos(token: String, ids: [String]) throws -> [Data] {
        try ids.map { id in
            guard let photo = staged[token]?.first(where: { $0.id == id }) else { throw HostError.photoInvalid }
            return photo.data
        }
    }

    mutating func clear(token: String) { staged.removeValue(forKey: token) }
}

// Re-encodes any supported photo as PNG for the pasteboard (an animated GIF keeps its first frame).
func pngData(_ data: Data) -> Data? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
    let output = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(destination, image, nil)
    return CGImageDestinationFinalize(destination) ? output as Data : nil
}
