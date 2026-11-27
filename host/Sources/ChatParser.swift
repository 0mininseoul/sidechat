import Foundation

struct Chat: Sendable {
    let id: String
    let title: String
    let preview: String?
    let time: String?
    let unreadCount: Int?
    let isSelf: Bool
    var row = 0
    var json: [String: Any] {
        ["id": id, "title": title, "preview": preview as Any? ?? NSNull(),
         "time": time as Any? ?? NSNull(), "unreadCount": unreadCount as Any? ?? NSNull(), "isSelf": isSelf]
    }
}
struct ChatSnapshot: Sendable {
    let source: String
    var chats: [Chat]
    let observedAt: String
    var firstRow = 0
    var rowCount = 0
    var nextRow: Int?
    // Set only for a panel that picked a list: which list this read shows, nil inside when it cannot be told.
    var tab: ChatTab??
    var json: [String: Any] {
        var fields: [String: Any] = ["source": source, "chats": chats.map(\.json), "observedAt": observedAt, "partial": true,
                                     "firstRow": firstRow, "rowCount": rowCount]
        if let nextRow { fields["nextRow"] = nextRow }
        if let tab { fields["tab"] = tab?.rawValue ?? NSNull() }
        return fields
    }
}
struct ChatNode: Sendable {
    let role: String
    let identifier: String
    let label: String
    let value: String?
    let children: [ChatNode]
    init(role: String, identifier: String = "", label: String = "", value: String? = nil, children: [ChatNode] = []) {
        self.role = role; self.identifier = identifier; self.label = label; self.value = value; self.children = children
    }
}

// Discovery metadata never contains row values or conversation text.
struct VisibleListNode: Sendable {
    let role: String
    let identifier: String
    let label: String
    let title: String
    let help: String
    // Only a heading text straight under the window keeps its value, and only when it is a heading word.
    let value: String
    let minimized: Bool?
    let children: [VisibleListNode]
    init(role: String, identifier: String = "", label: String = "", title: String = "", help: String = "", value: String = "", minimized: Bool? = nil, children: [VisibleListNode] = []) {
        self.role = role; self.identifier = identifier; self.label = label; self.title = title
        self.help = help; self.value = value; self.minimized = minimized; self.children = children
    }
}
enum VisibleListMode { case semantic, structural }
struct RowReadPolicy {
    let identifier: Bool
    let description: Bool
    let value: Bool
}
func rowReadPolicy(role: String, mode: VisibleListMode) throws -> RowReadPolicy {
    if mode == .semantic {
        guard ["AXRow", "AXCell", "AXGroup", "AXStaticText", "AXImage"].contains(role) else { throw HostError.structure }
        return RowReadPolicy(identifier: true, description: true, value: true)
    }
    switch role {
    case "AXRow", "AXCell", "AXScrollArea", "AXUnknown": return RowReadPolicy(identifier: false, description: false, value: false)
    case "AXButton", "AXImage": return RowReadPolicy(identifier: false, description: true, value: false)
    case "AXStaticText", "AXTextArea": return RowReadPolicy(identifier: false, description: false, value: true)
    default: throw HostError.structure
    }
}
struct VisibleListSelection {
    let mode: VisibleListMode
    let path: [Int]
}
// Where the list check stopped, as a fixed word for the diagnostics: window, sidebar, heading, tables, path, container.
struct ListShapeProblem: Error {
    let reason: String
}
let listHeadingWords = ["채팅", "Chats"]

func discoverVisibleList(_ window: VisibleListNode) throws -> VisibleListSelection {
    do { return try visibleListShape(window) } catch is ListShapeProblem { throw HostError.list }
}

func visibleListShape(_ window: VisibleListNode) throws -> VisibleListSelection {
    guard window.role == "AXWindow", window.minimized == false,
          ["KakaoTalk", "카카오톡"].contains(window.title) else { throw ListShapeProblem(reason: "window") }
    var semanticCandidates: [[Int]] = []
    var tablePaths: [[Int]] = []
    var semanticNavigation = false
    var semanticSearch = false
    var visited = 0
    func inspect(_ node: VisibleListNode, path: [Int]) throws {
        visited += 1
        guard visited <= 180, path.count <= 5, node.children.count <= 80 else { throw HostError.structure }
        if ["AXButton", "AXRadioButton", "AXTab"].contains(node.role),
           ["채팅", "Chats", "Chat"].contains(node.label.isEmpty ? node.title : node.label) { semanticNavigation = true }
        if node.role == "AXSearchField" || (node.role == "AXTextField" && ["검색", "Search"].contains(node.label)) { semanticSearch = true }
        if ["AXTable", "AXOutline", "AXList"].contains(node.role) {
            if node.role == "AXTable" { tablePaths.append(path) }
            if ["chatList", "chatsList", "chat_list", "ChatListTable"].contains(node.identifier) ||
               ["채팅 목록", "채팅목록", "Chat list", "Chats"].contains(node.label) { semanticCandidates.append(path) }
            return
        }
        guard ["AXWindow", "AXGroup", "AXSplitGroup", "AXScrollArea", "AXTabGroup", "AXToolbar"].contains(node.role) else { return }
        for (index, child) in node.children.enumerated() { try inspect(child, path: path + [index]) }
    }
    try inspect(window, path: [])
    if semanticNavigation, semanticSearch, semanticCandidates.count == 1 {
        return VisibleListSelection(mode: .semantic, path: semanticCandidates[0])
    }
    // KakaoTalk 26.9 observed root layout. Navigation identifiers alone do not
    // establish the current pane; require its separate direct content heading.
    for identifier in ["friends", "chatrooms", "more"] {
        guard window.children.filter({ $0.role == "AXButton" && $0.identifier == identifier }).count == 1 else { throw ListShapeProblem(reason: "sidebar") }
    }
    // The 채팅 button over a list split from open chats, or a 채팅 text over the one list (spec 7.17): exactly one.
    let headings = window.children.filter {
        $0.role == "AXButton" && $0.identifier.isEmpty &&
        listHeadingWords.contains($0.label.isEmpty ? $0.title : $0.label) &&
        ($0.title.isEmpty || listHeadingWords.contains($0.title))
    } + window.children.filter { $0.role == "AXStaticText" && listHeadingWords.contains($0.value) }
    guard headings.count == 1 else { throw ListShapeProblem(reason: "heading") }
    guard tablePaths.count == 1, semanticCandidates.count <= 1 else { throw ListShapeProblem(reason: "tables") }
    let path = tablePaths[0]
    guard path.count == 2 else { throw ListShapeProblem(reason: "path") }
    let container = window.children[path[0]]
    guard container.role == "AXScrollArea", (1...2).contains(container.children.count),
          path[1] == 0, container.children[0].role == "AXTable",
          container.children.dropFirst().allSatisfy({ $0.role == "AXScrollBar" }),
          semanticCandidates.allSatisfy({ $0 == path }) else { throw ListShapeProblem(reason: "container") }
    return VisibleListSelection(mode: .structural, path: path)
}

func requireVisibleRows<T>(_ rows: [T]?) throws -> [T] {
    guard let rows, rows.count <= 50 else { throw HostError.list }
    return rows
}

private func exactDigits(_ value: String) -> Bool {
    (1...9).contains(value.utf8.count) && value.utf8.allSatisfy { (48...57).contains($0) }
}

// KakaoTalk 26.10 writes a room's member count as "N명", puts what the room is set to after its time ("오후 3:00, 알림 끄기",
// "…, 입력창 잠금"), and its unread count as "안읽음 N" (measured 2026-11-27). Without these, group rooms and rooms with
// unread messages were left out of the list.
func listMemberCount(_ value: String) -> Bool {
    exactDigits(value) || (value.hasSuffix("명") && exactDigits(String(value.dropLast())))
}

func listTime(_ value: String) -> String? {
    if structuralTime(value) { return value }
    guard let comma = value.range(of: ", ") else { return nil }
    let time = String(value[..<comma.lowerBound])
    return structuralTime(time) ? time : nil
}

// nil inside: a count shown only as more than it says ("99+").
func listUnread(_ value: String) -> Int?? {
    var count = value
    for label in ["안읽음 ", "안 읽음 "] where count.hasPrefix(label) { count = String(count.dropFirst(label.count)) }
    if count == "99+" { return .some(nil) }
    guard exactDigits(count), let number = Int(count) else { return nil }
    return .some(number)
}

private func structuralTime(_ value: String) -> Bool {
    guard value.utf16.count <= 100 else { return false }
    func matches(_ pattern: String) -> Bool { value.range(of: "\\A(?:" + pattern + ")\\z", options: .regularExpression) != nil }
    if matches("(?:오전|오후) ?(?:[1-9]|1[0-2]):[0-5][0-9]|(?:[1-9]|1[0-2]):[0-5][0-9] [AP]M|(?:[0-9]|[01][0-9]|2[0-3]):[0-5][0-9]|오늘|어제|Today|Yesterday") { return true }
    let patterns = [
        "([0-9]{4})[./-] ?([0-9]{1,2})[./-] ?([0-9]{1,2})\\.?",
        "([0-9]{1,2})월 ([0-9]{1,2})일",
        "([0-9]{1,2})[./]([0-9]{1,2})\\.?"
    ]
    for (index, pattern) in patterns.enumerated() {
        guard let regex = try? NSRegularExpression(pattern: "\\A" + pattern + "\\z"),
              let match = regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) else { continue }
        var components: [Int] = []
        for capture in 1..<match.numberOfRanges {
            guard let range = Range(match.range(at: capture), in: value), let number = Int(value[range]) else { return false }
            components.append(number)
        }
        let year = index == 0 ? components[0] : 2000
        let month = components[index == 0 ? 1 : 0]
        let day = components[index == 0 ? 2 : 1]
        guard (1...9999).contains(year), (1...12).contains(month), (1...31).contains(day) else { return false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let dateParts = DateComponents(year: year, month: month, day: day)
        guard let date = calendar.date(from: dateParts) else { return false }
        let actual = calendar.dateComponents([.year, .month, .day], from: date)
        return actual.year == year && actual.month == month && actual.day == day
    }
    return false
}

// Positional parsing is restricted to the independently identified 26.9 chat
// table. Opaque identifiers carry no meaning and combined text is never split.
func parseStructuralVisibleRows(_ rows: [ChatNode], sessionID: String) throws -> [Chat] {
    guard rows.count <= 50 else { throw HostError.structure }
    return try rows.enumerated().map { index, row in
        var visited = 0
        func validate(_ node: ChatNode, depth: Int) throws {
            visited += 1
            guard visited <= 40, depth <= 4, node.children.count <= 30,
                  ["AXRow", "AXCell", "AXButton", "AXStaticText", "AXImage", "AXScrollArea", "AXTextArea", "AXUnknown"].contains(node.role),
                  node.identifier.utf8.count <= 32_768, node.label.utf8.count <= 32_768,
                  (node.value?.utf8.count ?? 0) <= 32_768 else { throw HostError.structure }
            for child in node.children { try validate(child, depth: depth + 1) }
        }
        try validate(row, depth: 0)
        guard row.role == "AXRow", row.value == nil, row.children.count == 1,
              let cell = row.children.first, cell.role == "AXCell", cell.value == nil,
              let profile = cell.children.first, profile.role == "AXButton", profile.label == "프로필",
              profile.value == nil, profile.children.isEmpty else { throw HostError.structure }
        let previews = cell.children.enumerated().filter { $0.element.role == "AXScrollArea" }
        guard previews.count == 1 else { throw HostError.structure }
        let (previewIndex, container) = previews[0]
        guard container.value == nil, container.children.count <= 1 else { throw HostError.structure }
        let preview: String?
        if let area = container.children.first {
            // An emoticon inside the preview text shows up as an element of its own.
            guard area.role == "AXTextArea", area.children.allSatisfy({ $0.role == "AXUnknown" && $0.children.isEmpty }),
                  let value = area.value else { throw HostError.structure }
            preview = cappedUTF16(value, limit: 4_000)
        } else { preview = nil }
        var before: [String] = []
        var after: [String] = []
        var selfBadges = 0
        for (fieldIndex, field) in cell.children.enumerated() where fieldIndex != 0 && fieldIndex != previewIndex {
            guard field.children.isEmpty else { throw HostError.structure }
            if field.role == "AXImage" {
                if field.label == "badge me" { selfBadges += 1 }
                continue
            }
            guard field.role == "AXStaticText", let value = field.value else { throw HostError.structure }
            if fieldIndex < previewIndex { before.append(value) } else { after.append(value) }
        }
        guard selfBadges <= 1, (1...3).contains(before.count), after.count <= 1,
              let rawTitle = before.first, !rawTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              rawTitle.rangeOfCharacter(from: .newlines) == nil else { throw HostError.structure }
        // KakaoTalk 26.10 has no badge and names the self chat "나와의 채팅, <name>" (its window keeps "<name>").
        // A room with a member count is never the self chat, so such a row keeps its name as it is.
        let selfName = selfChatName(rawTitle, members: before.count == 3)
        let title = cappedUTF16(selfName ?? teamChatName(rawTitle) ?? rawTitle, limit: 500)
        guard !title.isEmpty else { throw HostError.structure }
        let time: String?
        if before.count == 1 { time = nil }
        else {
            // Both ordinary group and open-chat rows expose this numeric slot.
            // Discard it without inferring participants, unread, or identity.
            if before.count == 3 { guard listMemberCount(before[1]) else { throw HostError.structure } }
            // A room nobody has written in yet has an empty time.
            guard let last = before.last else { throw HostError.structure }
            if last.isEmpty { time = nil }
            else { guard let shown = listTime(last) else { throw HostError.structure }; time = shown }
        }
        let unread: Int?
        if let rawUnread = after.first {
            guard let count = listUnread(rawUnread) else { throw HostError.structure }
            unread = count
        } else { unread = nil }
        return Chat(id: "visible-\(sessionID)-\(index)", title: title, preview: preview,
                    time: time, unreadCount: unread, isSelf: selfBadges == 1 || selfName != nil)
    }
}

let selfChatPrefix = "나와의 채팅, "
// KakaoTalk 26.10 also names a team chat "팀채팅, <name>" in the list (measured 2026-11-27); the panel shows the name only,
// which is also what the room window is called.
let teamChatPrefix = "팀채팅, "
func teamChatName(_ title: String) -> String? {
    guard title.hasPrefix(teamChatPrefix) else { return nil }
    let name = String(title.dropFirst(teamChatPrefix.count))
    return name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : name
}

func selfChatName(_ title: String, members: Bool) -> String? {
    guard !members, title.hasPrefix(selfChatPrefix) else { return nil }
    let name = String(title.dropFirst(selfChatPrefix.count))
    return name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : name
}

// JavaScript clients count UTF-16 code units. Keep whole grapheme clusters while
// enforcing the same wire limits, including emoji and combining characters.
func cappedUTF16(_ value: String, limit: Int) -> String {
    var result = ""
    var used = 0
    for character in value {
        let next = String(character)
        let length = next.utf16.count
        if used + length > limit { break }
        result.append(character)
        used += length
    }
    return result
}

// Semantic fields only. Never split combined accessibility text into guessed fields.
func parseVisibleRows(_ rows: [ChatNode], sessionID: String) throws -> [Chat] {
    guard rows.count <= 50 else { throw HostError.structure }
    var chats: [Chat] = []
    for (index, row) in rows.enumerated() {
        guard row.role == "AXRow" else { throw HostError.structure }
        var fields: [String: String] = [:]
        var visited = 0
        func visit(_ node: ChatNode, depth: Int) throws {
            visited += 1
            guard visited <= 40, depth <= 4 else { throw HostError.structure }
            guard ["AXRow", "AXCell", "AXGroup", "AXStaticText", "AXImage"].contains(node.role) else { throw HostError.structure }
            let known: [String: String] = ["title": "title", "chatTitle": "title", "roomName": "title",
                "preview": "preview", "lastMessage": "preview", "messagePreview": "preview",
                "time": "time", "timestamp": "time", "lastMessageTime": "time",
                "unreadCount": "unread", "unread": "unread", "isSelf": "self"]
            let labels: [String: String] = ["채팅방 이름": "title", "대화방 이름": "title", "Room title": "title",
                "마지막 메시지": "preview", "Message preview": "preview", "시간": "time", "Time": "time",
                "읽지 않은 메시지 수": "unread", "Unread count": "unread", "나와의 채팅": "self", "Self chat": "self"]
            if let field = known[node.identifier] ?? labels[node.label] {
                guard fields[field] == nil, let value = node.value, value.utf8.count <= 32_768 else { throw HostError.structure }
                fields[field] = value
            }
            for child in node.children { try visit(child, depth: depth + 1) }
        }
        try visit(row, depth: 0)
        guard let rawTitle = fields["title"], !rawTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !rawTitle.contains("\n"), !rawTitle.contains("\r") else { throw HostError.structure }
        let title = cappedUTF16(rawTitle, limit: 500)
        guard !title.isEmpty else { throw HostError.structure }
        let unread: Int?
        if let raw = fields["unread"] {
            guard raw.range(of: "^[0-9]{1,9}$", options: .regularExpression) != nil, let count = Int(raw) else { throw HostError.structure }
            unread = count
        } else { unread = nil }
        let time: String?
        if let rawTime = fields["time"], rawTime.utf16.count <= 100,
           rawTime.range(of: "^(?:(?:오전|오후) ?[0-9]{1,2}:[0-9]{2}|[0-9]{1,2}:[0-9]{2}(?: [AP]M)?|오늘|어제|Today|Yesterday|[0-9]{4}[./-][0-9]{1,2}[./-][0-9]{1,2}\\.?|[0-9]{1,2}월 [0-9]{1,2}일|[0-9]{1,2}[./][0-9]{1,2}\\.?)$", options: .regularExpression) != nil {
            time = rawTime
        } else { time = nil }
        let selfValue = fields["self"]
        guard selfValue == nil || selfValue == "true" || selfValue == "false" else { throw HostError.structure }
        chats.append(Chat(id: "visible-\(sessionID)-\(index)", title: title,
                          preview: fields["preview"].map { cappedUTF16($0, limit: 4_000) },
                          time: time, unreadCount: unread, isSelf: selfValue == "true"))
    }
    return chats
}

func mockSnapshot() -> ChatSnapshot {
    ChatSnapshot(source: "mock", chats: [
        Chat(id: "mock-1", title: "프로젝트 샘플", preview: "좋아요. 내일 이어서 정리해요.", time: "오후 2:42", unreadCount: 2, isSelf: false),
        Chat(id: "mock-2", title: "나에게 메모", preview: "이번 주에 읽을 책 목록 적어두기", time: "오후 1:18", unreadCount: 0, isSelf: true),
        Chat(id: "mock-3", title: "주말 산책", preview: "토요일 아침에 공원에서 만나요.", time: "오전 10:30", unreadCount: 1, isSelf: false)
    ], observedAt: ISO8601DateFormatter().string(from: Date()), rowCount: 3)
}

func boundedListResponse(id: String, snapshot: ChatSnapshot) -> [String: Any] {
    var bounded = snapshot
    while true {
        let candidate = successResponse(id: id, data: bounded.json)
        if let data = try? JSONSerialization.data(withJSONObject: candidate), data.count <= maximumListResponseBytes { return candidate }
        guard let dropped = bounded.chats.popLast() else { return errorResponse(.responseLarge, id: id) }
        // The next page starts with the room that did not fit.
        if bounded.nextRow != nil { bounded.nextRow = dropped.row }
    }
}

// Parses each visible row on its own so one unrecognized row does not hide the others. Ids end with the
// row's place in KakaoTalk's list (the host starts there when opening a room). Fails only when no row is
// readable at all.
func parseRowsSkippingUnknown(_ rows: [ChatNode], sessionID: String, mode: VisibleListMode, rowNumbers: [Int]? = nil) throws -> [Chat] {
    var chats: [Chat] = []
    for (position, row) in rows.enumerated() {
        let index = rowNumbers?[position] ?? position
        let parsed = mode == .semantic ? try? parseVisibleRows([row], sessionID: sessionID)
                                       : try? parseStructuralVisibleRows([row], sessionID: sessionID)
        guard let chat = parsed?.first else { continue }
        chats.append(Chat(id: "visible-\(sessionID)-\(index)", title: chat.title, preview: chat.preview,
                          time: chat.time, unreadCount: chat.unreadCount, isSelf: chat.isSelf, row: index))
    }
    if !rows.isEmpty && chats.isEmpty { throw HostError.structure }
    return chats
}
