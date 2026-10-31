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

// A send is confirmed when one more of my messages with the same text appears than before it.
func confirmSent(text: String, before: [String], timeout: TimeInterval, interval: TimeInterval = 0.3, read: () throws -> [String]) -> Bool {
    let target = normalizeForConfirm(text)
    let earlier = before.map(normalizeForConfirm).filter { $0 == target }.count
    let deadline = Date().addingTimeInterval(timeout)
    repeat {
        if let mine = try? read(), mine.map(normalizeForConfirm).filter({ $0 == target }).count > earlier { return true }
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
