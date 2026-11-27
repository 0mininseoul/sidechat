import Foundation
import Darwin

let maximumFrameBytes = 29_360_128
let maximumSmallRequestBytes = 65_536
let maximumResponseBytes = 1_048_576
let maximumListResponseBytes = 65_536
let maximumRequests = 600
let maximumPageRooms = 20
let largeFrameSeconds: UInt64 = 10

let baseCommands = ["hello", "getMockChats", "getVisibleChats"]
let listCommands = ["getChatPage"]
let roomCommands = ["openRoom", "getRoomMessages", "getRoomImage", "getRoomDate", "getRoomReply", "showInKakao", "getLinkPreview",
                    "sendMessage", "stagePhoto", "sendPhotos", "closeRoom"]
// Commands that take no params and change nothing in KakaoTalk.
let utilityCommands = ["openCaptureSettings", "getWallpaper", "claimHost", "openAccessibilitySettings", "getDiagnostics"]
// Commands that take params and touch only Sidechat's own files.
let usageCommands = ["setUsage"]
// Picks which of KakaoTalk's two chat lists shows (spec 7.15).
// getChatLists only reads the chats pane's shape (spec 7.17); it takes no params.
let tabCommands = ["setChatTab"]
let listShapeCommands = ["getChatLists"]
// Commands that need KakaoTalk to itself. Everything else is answered with or without the lock.
let kakaoCommands: Set<String> = ["claimHost", "getVisibleChats", "getChatPage", "openRoom", "getRoomMessages", "closeRoom", "getRoomImage", "getRoomDate", "getRoomReply", "showInKakao", "sendMessage", "stagePhoto", "sendPhotos", "setChatTab", "getChatLists"]
let writeCommands: Set<String> = ["getChatPage", "openRoom", "showInKakao", "sendMessage", "stagePhoto", "sendPhotos", "closeRoom", "setChatTab"]
// Commands this build answers; hello advertises exactly these.
let implementedCommands = baseCommands + ["getChatPage", "getLinkPreview", "openRoom", "getRoomMessages", "closeRoom", "getRoomImage", "getRoomDate", "getRoomReply", "showInKakao", "sendMessage", "stagePhoto", "sendPhotos", "openCaptureSettings", "getWallpaper", "claimHost", "openAccessibilitySettings", "getDiagnostics", "setUsage", "setChatTab", "getChatLists"]
let requestWindowSeconds: TimeInterval = 60
// Extensions older than this send requests this host refuses.
// 0.1.13 messages carry replyId, which older extensions refuse (spec 7.26).
let minimumExtensionVersion = "0.1.13"

func originAllowed(_ origin: String, allowed: [String]) -> Bool {
    allowed.contains(origin) && origin.range(of: "\\Achrome-extension://[a-p]{32}/\\z", options: .regularExpression) != nil
}

// Caps the request rate instead of the session total, so an open panel can keep
// re-reading the visible list while a runaway caller is still stopped.
struct RequestBudget {
    private var recent: [TimeInterval] = []

    mutating func allow(at now: TimeInterval) -> Bool {
        recent.removeAll { now - $0 >= requestWindowSeconds }
        guard recent.count < maximumRequests else { return false }
        recent.append(now)
        return true
    }
}

struct HostError: Error {
    let code: String
    let message: String
    static let origin = HostError(code: "ORIGIN_DENIED", message: "Launching extension is not allowed.")
    static let frame = HostError(code: "FRAME_INVALID", message: "Native message frame is incomplete or invalid.")
    static let frameLarge = HostError(code: "FRAME_TOO_LARGE", message: "Native message exceeds the size limit.")
    static let frameTimeout = HostError(code: "FRAME_TIMEOUT", message: "Native message did not finish in time.")
    static let json = HostError(code: "JSON_INVALID", message: "Request JSON is invalid.")
    static let request = HostError(code: "REQUEST_INVALID", message: "Request fields are invalid.")
    static let version = HostError(code: "VERSION_UNSUPPORTED", message: "Protocol version is unsupported.")
    static let command = HostError(code: "COMMAND_UNSUPPORTED", message: "Command is unsupported.")
    static let limit = HostError(code: "REQUEST_LIMIT", message: "Native session request rate limit reached.")
    static let requestLarge = HostError(code: "REQUEST_TOO_LARGE", message: "Request exceeds the size limit for its command.")
    static let roomChanged = HostError(code: "ROOM_CHANGED", message: "The chat list changed before the room could be opened.")
    static let roomAmbiguous = HostError(code: "ROOM_AMBIGUOUS", message: "More than one room matches; nothing was opened.")
    static let roomListPending = HostError(code: "ROOM_LIST_PENDING", message: "The room's window is open, but the whole list is needed to tell it from others with its name.")
    static let roomMismatch = HostError(code: "ROOM_MISMATCH", message: "The window's title is not the room's name; nothing was sent.")
    static let roomUnavailable = HostError(code: "ROOM_UNAVAILABLE", message: "The room window is no longer available.")
    static let roomToken = HostError(code: "ROOM_TOKEN_INVALID", message: "Unknown room token.")
    static let captureDenied = HostError(code: "CAPTURE_DENIED", message: "Screen recording permission has not been granted.")
    static let captureFailed = HostError(code: "CAPTURE_FAILED", message: "The room window could not be captured.")
    // Finer capture failures, so a diagnostic report can tell them apart.
    static let captureNoWindow = HostError(code: "CAPTURE_NO_WINDOW", message: "The room window was not among the windows that can be captured.")
    static let captureTimeout = HostError(code: "CAPTURE_TIMEOUT", message: "The window capture did not finish in time.")
    static let captureOffScreen = HostError(code: "CAPTURE_OFF_SCREEN", message: "The element is not wholly inside the room window's view.")
    static let captureMinimized = HostError(code: "CAPTURE_MINIMIZED", message: "The room window is minimized.")
    static let captureHidden = HostError(code: "CAPTURE_HIDDEN", message: "The room window is not drawn on any screen now, so its capture is empty.")
    static let imageUnavailable = HostError(code: "IMAGE_UNAVAILABLE", message: "The image is not available in this room.")
    static let linkBlocked = HostError(code: "LINK_BLOCKED", message: "The link address is not allowed.")
    static let linkSkipped = HostError(code: "LINK_SKIPPED", message: "The link looks single-use and was not fetched.")
    static let linkFailed = HostError(code: "LINK_FAILED", message: "The link preview could not be fetched.")
    static let wallpaperUnavailable = HostError(code: "WALLPAPER_UNAVAILABLE", message: "The desktop picture could not be read.")
    static let photoInvalid = HostError(code: "PHOTO_INVALID", message: "The photo is not supported.")
    static let photoTooLarge = HostError(code: "PHOTO_TOO_LARGE", message: "The photo is too large.")
    static let sendBusy = HostError(code: "SEND_BUSY", message: "Another send is still in progress.")
    static let focusGuard = HostError(code: "FOCUS_GUARD", message: "KakaoTalk took focus; the action was stopped.")
    static let kakaoInUse = HostError(code: "KAKAO_IN_USE", message: "KakaoTalk is in front, so its window stays where it is.")
    static let inputFocused = HostError(code: "KAKAO_INPUT_FOCUSED", message: "KakaoTalk focus is on a text input; the room was not opened.")
    static let hostBusy = HostError(code: "HOST_BUSY", message: "Another Sidechat host is using KakaoTalk.")
    static let responseLarge = HostError(code: "RESPONSE_TOO_LARGE", message: "Response exceeds the size limit.")
    static let notTrusted = HostError(code: "AX_NOT_TRUSTED", message: "Accessibility access has not been granted.")
    static let notRunning = HostError(code: "KAKAO_NOT_RUNNING", message: "KakaoTalk is not running.")
    static let appAmbiguous = HostError(code: "KAKAO_AMBIGUOUS", message: "KakaoTalk process cannot be identified safely.")
    static let fullScreen = HostError(code: "KAKAO_FULL_SCREEN", message: "The front window is full screen; KakaoTalk windows on other spaces cannot be read.")
    static let window = HostError(code: "WINDOW_UNAVAILABLE", message: "KakaoTalk main chat-list window is unavailable.")
    static let list = HostError(code: "LIST_UNAVAILABLE", message: "A supported visible chat list could not be identified.")
    static let otherPane = HostError(code: "KAKAO_OTHER_PANE", message: "KakaoTalk shows its friends or more pane and the user is in KakaoTalk.")
    static let structure = HostError(code: "STRUCTURE_UNEXPECTED", message: "Visible chat-list structure is unsupported.")
    static let axTimeout = HostError(code: "AX_TIMEOUT", message: "Accessibility read exceeded its limit.")
}

func errorResponse(_ error: HostError, id: String? = nil) -> [String: Any] {
    ["version": 1, "id": id as Any? ?? NSNull(), "ok": false,
     "error": ["code": error.code, "message": error.message]]
}
func successResponse(id: String, data: [String: Any]) -> [String: Any] {
    ["version": 1, "id": id, "ok": true, "data": data]
}

struct Request {
    let id: String
    let command: String
    let params: [String: Any]
}

private func isIdentifier(_ value: Any?) -> Bool {
    guard let text = value as? String else { return false }
    let bytes = Array(text.utf8)
    return (1...64).contains(bytes.count) && bytes.allSatisfy {
        (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
    }
}

// Limits count Unicode code points, matching the extension's [...text].length.
private func isText(_ value: Any?, max: Int, allowEmpty: Bool = true) -> Bool {
    guard let text = value as? String else { return false }
    let count = text.unicodeScalars.count
    return count <= max && (allowEmpty || count > 0)
}

func wholeNumber(_ value: Any?) -> Int? {
    guard let number = value as? NSNumber, CFGetTypeID(number) == CFNumberGetTypeID(), !CFNumberIsFloatType(number) else { return nil }
    return number.intValue
}

func paramsValid(_ command: String, _ params: [String: Any]) -> Bool {
    func keys(_ expected: Set<String>) -> Bool { Set(params.keys) == expected }
    switch command {
    case "getChatPage":
        guard keys(["offset", "limit"]), let offset = wholeNumber(params["offset"]), let limit = wholeNumber(params["limit"]) else { return false }
        return offset >= 0 && (1...maximumPageRooms).contains(limit)
    case "openRoom":
        return keys(["chatId", "title", "preview", "time", "titleRows"]) && isText(params["chatId"], max: 128, allowEmpty: false) && isText(params["title"], max: 500, allowEmpty: false)
            && (params["preview"] is NSNull || isText(params["preview"], max: 4_000)) && (params["time"] is NSNull || isText(params["time"], max: 100))
            && (params["titleRows"] is NSNull || (wholeNumber(params["titleRows"]) ?? 0) >= 1)
    case "getRoomMessages":
        return keys(["roomToken", "position"]) && isIdentifier(params["roomToken"]) && ["bottom", "older"].contains(params["position"] as? String ?? "")
    case "getRoomImage":
        return keys(["roomToken", "imageId"]) && isIdentifier(params["roomToken"]) && isIdentifier(params["imageId"])
    case "showInKakao", "getRoomDate", "getRoomReply":
        return keys(["roomToken", "itemId"]) && isIdentifier(params["roomToken"]) && isIdentifier(params["itemId"])
    case "getLinkPreview":
        guard keys(["url"]), isText(params["url"], max: 2048, allowEmpty: false), let url = (params["url"] as? String)?.lowercased() else { return false }
        return url.hasPrefix("http://") || url.hasPrefix("https://")
    case "sendMessage":
        return keys(["roomToken", "text", "draftAtOpen", "requestId"]) && isIdentifier(params["roomToken"])
            && isText(params["text"], max: 10_000, allowEmpty: false) && isText(params["draftAtOpen"], max: 10_000) && isIdentifier(params["requestId"])
    case "stagePhoto":
        guard keys(["roomToken", "format", "base64"]), isIdentifier(params["roomToken"]),
              ["jpeg", "png", "heic", "gif", "webp"].contains(params["format"] as? String ?? ""),
              let data = params["base64"] as? String else { return false }
        return (1...maximumFrameBytes).contains(data.utf8.count)
    case "sendPhotos":
        guard keys(["roomToken", "stageIds", "requestId"]), isIdentifier(params["roomToken"]), isIdentifier(params["requestId"]),
              let ids = params["stageIds"] as? [Any], (1...10).contains(ids.count), ids.allSatisfy(isIdentifier) else { return false }
        return Set(ids.compactMap { $0 as? String }).count == ids.count
    case "setUsage":
        return usageSettingsValid(params)
    case "setChatTab":
        return keys(["tab"]) && (params["tab"] is NSNull || ChatTab(rawValue: params["tab"] as? String ?? "") != nil)
    case "closeRoom":
        return keys(["roomToken", "draft"]) && isIdentifier(params["roomToken"]) && isText(params["draft"], max: 10_000)
    default:
        return false
    }
}
struct RequestFailure: Error {
    let error: HostError
    let id: String?
}

// Keep raw syntax only long enough to reject duplicate keys and numeric coercion.
// Nothing from malformed payloads is copied into an error or persisted.
func decodeRequest(_ bytes: Data) throws -> Request {
    guard let text = String(data: bytes, encoding: .utf8),
          let object = try? JSONSerialization.jsonObject(with: bytes, options: [.fragmentsAllowed]) else {
        throw RequestFailure(error: .json, id: nil)
    }
    guard let fields = object as? [String: Any] else { throw RequestFailure(error: .request, id: nil) }
    let tokens = try topLevelTokens(Array(text.utf8))
    let suppliedID = fields["id"] as? String
    let id = suppliedID.flatMap { value -> String? in
        let bytes = Array(value.utf8)
        guard (1...64).contains(bytes.count), bytes.allSatisfy({
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
        }) else { return nil }
        return value
    }
    let required: Set<String> = ["version", "id", "command"]
    guard required.isSubset(of: fields.keys), Set(fields.keys).isSubset(of: required.union(["params"])), let id else {
        throw RequestFailure(error: .request, id: id)
    }
    guard tokens["version"] == "1" else { throw RequestFailure(error: .version, id: id) }
    guard let command = fields["command"] as? String, (baseCommands + listCommands + roomCommands + utilityCommands + usageCommands + tabCommands + listShapeCommands).contains(command) else {
        throw RequestFailure(error: .command, id: id)
    }
    let params = fields["params"] as? [String: Any]
    guard (listCommands + roomCommands + usageCommands + tabCommands).contains(command) ? params != nil : fields["params"] == nil else { throw RequestFailure(error: .request, id: id) }
    guard command == "stagePhoto" || bytes.count <= maximumSmallRequestBytes else { throw RequestFailure(error: .requestLarge, id: id) }
    guard params.map({ paramsValid(command, $0) }) ?? true else { throw RequestFailure(error: .request, id: id) }
    return Request(id: id, command: command, params: params ?? [:])
}

private func topLevelTokens(_ bytes: [UInt8]) throws -> [String: String] {
    var index = 0
    func whitespace(_ byte: UInt8) -> Bool { byte == 32 || byte == 9 || byte == 10 || byte == 13 }
    func skipSpace() { while index < bytes.count && whitespace(bytes[index]) { index += 1 } }
    func stringEnd(_ start: Int) -> Int {
        var cursor = start + 1
        var escaped = false
        while cursor < bytes.count {
            let byte = bytes[cursor]
            if escaped { escaped = false }
            else if byte == 92 { escaped = true }
            else if byte == 34 { return cursor + 1 }
            cursor += 1
        }
        return bytes.count
    }
    skipSpace()
    guard index < bytes.count, bytes[index] == 123 else { throw RequestFailure(error: .json, id: nil) }
    index += 1
    var result: [String: String] = [:]
    while true {
        skipSpace()
        if index < bytes.count && bytes[index] == 125 { break }
        guard index < bytes.count, bytes[index] == 34 else { throw RequestFailure(error: .json, id: nil) }
        let start = index
        index = stringEnd(index)
        guard let key = try? JSONDecoder().decode(String.self, from: Data(bytes[start..<index])), result[key] == nil else {
            throw RequestFailure(error: .json, id: nil)
        }
        skipSpace()
        guard index < bytes.count, bytes[index] == 58 else { throw RequestFailure(error: .json, id: nil) }
        index += 1
        skipSpace()
        let valueStart = index
        var depth = 0
        while index < bytes.count {
            let byte = bytes[index]
            if byte == 34 { index = stringEnd(index); continue }
            if depth == 0 && (byte == 44 || byte == 125) { break }
            if byte == 123 || byte == 91 { depth += 1 }
            if byte == 125 || byte == 93 { depth -= 1 }
            index += 1
        }
        result[key] = String(decoding: bytes[valueStart..<index], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if index < bytes.count && bytes[index] == 44 { index += 1; continue }
        break
    }
    return result
}

private let outputLock = NSLock()

struct NativeTransport {
    private func readExact(_ length: Int, emptyEOFAllowed: Bool) throws -> Data? {
        var data = Data()
        // Photo frames can be tens of megabytes, so they get a longer read window.
        let window: UInt64 = (length > maximumSmallRequestBytes ? largeFrameSeconds : 2) * 1_000_000_000
        var deadline: UInt64? = emptyEOFAllowed ? nil : DispatchTime.now().uptimeNanoseconds + window
        while data.count < length {
            let wait: Int32
            if let end = deadline {
                let now = DispatchTime.now().uptimeNanoseconds
                guard now < end else { throw HostError.frameTimeout }
                wait = Int32(min((end - now + 999_999) / 1_000_000, 2_000))
            } else { wait = -1 }
            var descriptor = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
            let status = poll(&descriptor, 1, wait)
            if status == 0 { throw HostError.frameTimeout }
            if status < 0 { if errno == EINTR { continue }; throw HostError.frame }
            var buffer = [UInt8](repeating: 0, count: min(length - data.count, 65_536))
            let count = Darwin.read(STDIN_FILENO, &buffer, buffer.count)
            if count == 0 {
                if data.isEmpty && emptyEOFAllowed { return nil }
                throw HostError.frame
            }
            if count < 0 { if errno == EINTR { continue }; throw HostError.frame }
            if deadline == nil { deadline = DispatchTime.now().uptimeNanoseconds + window }
            data.append(contentsOf: buffer[0..<count])
        }
        return data
    }
    func readFrame() throws -> Data? {
        guard let header = try readExact(4, emptyEOFAllowed: true) else { return nil }
        let length = header.enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << UInt32($1.offset * 8) }
        guard length > 0 else { throw HostError.frame }
        guard length <= maximumFrameBytes else { throw HostError.frameLarge }
        return try readExact(Int(length), emptyEOFAllowed: false)
    }
    // Background replies (link previews) and the request loop share stdout, so frames are written under one lock.
    @discardableResult func writeResponse(_ response: [String: Any]) -> Bool {
        outputLock.lock()
        defer { outputLock.unlock() }
        guard let payload = try? JSONSerialization.data(withJSONObject: response, options: [.sortedKeys]),
              payload.count <= maximumResponseBytes else { return false }
        let length = UInt32(payload.count)
        var data = Data((0..<4).map { UInt8(truncatingIfNeeded: length >> ($0 * 8)) })
        data.append(payload)
        return data.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { return false }
            var sent = 0
            while sent < buffer.count {
                let count = Darwin.write(STDOUT_FILENO, base.advanced(by: sent), buffer.count - sent)
                if count < 0 { if errno == EINTR { continue }; return false }
                if count == 0 { return false }
                sent += count
            }
            return true
        }
    }
}
