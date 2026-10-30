import Foundation
import Darwin

let maximumFrameBytes = 65_536
let maximumRequests = 64
let requestWindowSeconds: TimeInterval = 60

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
    static let responseLarge = HostError(code: "RESPONSE_TOO_LARGE", message: "Response exceeds the size limit.")
    static let notTrusted = HostError(code: "AX_NOT_TRUSTED", message: "Accessibility access has not been granted.")
    static let notRunning = HostError(code: "KAKAO_NOT_RUNNING", message: "KakaoTalk is not running.")
    static let appAmbiguous = HostError(code: "KAKAO_AMBIGUOUS", message: "KakaoTalk process cannot be identified safely.")
    static let window = HostError(code: "WINDOW_UNAVAILABLE", message: "KakaoTalk main chat-list window is unavailable.")
    static let list = HostError(code: "LIST_UNAVAILABLE", message: "A supported visible chat list could not be identified.")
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
    guard Set(fields.keys) == Set(["version", "id", "command"]), let id else {
        throw RequestFailure(error: .request, id: id)
    }
    guard tokens["version"] == "1" else { throw RequestFailure(error: .version, id: id) }
    guard let command = fields["command"] as? String,
          ["hello", "getMockChats", "getVisibleChats"].contains(command) else {
        throw RequestFailure(error: .command, id: id)
    }
    return Request(id: id, command: command)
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

struct NativeTransport {
    private func readExact(_ length: Int, emptyEOFAllowed: Bool) throws -> Data? {
        var data = Data()
        var deadline: UInt64? = emptyEOFAllowed ? nil : DispatchTime.now().uptimeNanoseconds + 2_000_000_000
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
            var buffer = [UInt8](repeating: 0, count: min(length - data.count, 8_192))
            let count = Darwin.read(STDIN_FILENO, &buffer, buffer.count)
            if count == 0 {
                if data.isEmpty && emptyEOFAllowed { return nil }
                throw HostError.frame
            }
            if count < 0 { if errno == EINTR { continue }; throw HostError.frame }
            if deadline == nil { deadline = DispatchTime.now().uptimeNanoseconds + 2_000_000_000 }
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
    @discardableResult func writeResponse(_ response: [String: Any]) -> Bool {
        guard let payload = try? JSONSerialization.data(withJSONObject: response, options: [.sortedKeys]),
              payload.count <= maximumFrameBytes else { return false }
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
