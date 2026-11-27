import Foundation
import Darwin

@main struct ParserTests {
    static var checks = 0
    static func check(_ condition: @autoclosure () -> Bool, _ name: String) {
        checks += 1
        if !condition() { fputs("FAILED: \(name)\n", stderr); exit(1) }
    }
    static func rejected(_ row: ChatNode, _ name: String) {
        do { _ = try parseVisibleRows([row], sessionID: "synthetic"); check(false, name) }
        catch { check(true, name) }
    }
    static func text(_ key: String, _ value: String) -> ChatNode { ChatNode(role: "AXStaticText", identifier: key, value: value) }
    static func row(_ fields: [ChatNode]) -> ChatNode { ChatNode(role: "AXRow", children: [ChatNode(role: "AXCell", children: fields)]) }
    static func structural(_ before: [ChatNode], preview: ChatNode = ChatNode(role: "AXScrollArea", children: [ChatNode(role: "AXTextArea", value: "합성 미리보기")]), after: [ChatNode] = []) -> ChatNode {
        row([ChatNode(role: "AXButton", label: "프로필")] + before + [preview] + after)
    }
    static func structuralRejected(_ value: ChatNode, _ name: String) {
        do { _ = try parseStructuralVisibleRows([value], sessionID: "synthetic"); check(false, name) }
        catch let error as HostError { check(error.code == "STRUCTURE_UNEXPECTED", name) }
        catch { check(false, name) }
    }
    static func listWindow(_ children: [VisibleListNode]? = nil) -> VisibleListNode {
        VisibleListNode(role: "AXWindow", title: "카카오톡", minimized: false, children: children ?? [
            VisibleListNode(role: "AXButton", identifier: "friends"),
            VisibleListNode(role: "AXButton", identifier: "chatrooms", help: "채팅 (⌘2)"),
            VisibleListNode(role: "AXButton", identifier: "more"),
            VisibleListNode(role: "AXButton", label: "채팅", title: "채팅"),
            VisibleListNode(role: "AXButton", label: "검색"),
            VisibleListNode(role: "AXScrollArea", children: [VisibleListNode(role: "AXTable")]),
            VisibleListNode(role: "AXScrollArea", children: [VisibleListNode(role: "AXList", label: "폴더")])
        ])
    }
    static func listRejected(_ value: VisibleListNode, _ name: String) {
        do { _ = try discoverVisibleList(value); check(false, name) }
        catch let error as HostError { check(error.code == "LIST_UNAVAILABLE", name) }
        catch { check(false, name) }
    }
    static func structuralChecks() throws {
        for role in ["AXStaticText", "AXTextArea"] {
            let policy = try rowReadPolicy(role: role, mode: .structural)
            check(!policy.identifier && !policy.description && policy.value, "structural payload reads only value for \(role)")
        }
        for role in ["AXButton", "AXImage"] {
            let policy = try rowReadPolicy(role: role, mode: .structural)
            check(!policy.identifier && policy.description && !policy.value, "structural badge anchor reads only description for \(role)")
        }
        for role in ["AXRow", "AXCell", "AXScrollArea"] {
            let policy = try rowReadPolicy(role: role, mode: .structural)
            check(!policy.identifier && !policy.description && !policy.value, "structural container needs no field attributes for \(role)")
        }
        for role in ["AXRow", "AXCell", "AXGroup", "AXStaticText", "AXImage"] {
            let policy = try rowReadPolicy(role: role, mode: .semantic)
            check(policy.identifier && policy.description && policy.value, "semantic attribute reads retained for \(role)")
        }
        do { _ = try rowReadPolicy(role: "AXTextArea", mode: .semantic); check(false, "semantic unsupported role still rejected") }
        catch let error as HostError { check(error.code == "STRUCTURE_UNEXPECTED", "semantic unsupported role still rejected") }
        do { _ = try rowReadPolicy(role: "AXGroup", mode: .structural); check(false, "structural unobserved role still rejected") }
        catch let error as HostError { check(error.code == "STRUCTURE_UNEXPECTED", "structural unobserved role still rejected") }
        let sample = structural([text("opaque-1", "합성 이름"), text("opaque-2", "오후 2:30")], after: [text("opaque-3", "7")])
        let chat = try parseStructuralVisibleRows([sample], sessionID: "sample")[0]
        check(chat.title == "합성 이름", "structural separate title")
        check(chat.preview == "합성 미리보기", "structural preview container")
        check(chat.time == "오후 2:30", "structural separate time")
        check(chat.unreadCount == 7, "structural trailing unread slot")
        check(chat.id == "visible-sample-0", "structural session identifier")
        check(!chat.isSelf, "structural self requires badge")
        check(Set(chat.json.keys) == Set(["id", "title", "preview", "time", "unreadCount", "isSelf"]), "structural wire fields unchanged")
        let unknown = try parseStructuralVisibleRows([structural([text("", "123")])], sessionID: "s")[0]
        check(unknown.title == "123", "numeric room title remains title")
        check(unknown.unreadCount == nil && unknown.time == nil, "absent structural fields stay unknown")
        check(unknown.json["unreadCount"] is NSNull, "absent structural unread wire null")
        let combined = try parseStructuralVisibleRows([structural([text("", "이름 오후 2:30")])], sessionID: "s")[0]
        check(combined.title == "이름 오후 2:30" && combined.time == nil, "combined field preserved literally")
        let cappedUnread = try parseStructuralVisibleRows([structural([text("", "합성")], after: [text("", "99+")])], sessionID: "s")[0]
        check(cappedUnread.unreadCount == nil, "capped unread remains unknown")
        let badge = ChatNode(role: "AXImage", label: "badge me")
        let selfChat = try parseStructuralVisibleRows([structural([badge, text("", "합성")])], sessionID: "s")[0]
        check(selfChat.isSelf, "exact self image badge")
        let otherBadge = try parseStructuralVisibleRows([structural([ChatNode(role: "AXImage", label: "badge me extra"), text("", "합성"), ChatNode(role: "AXImage", label: "decorative")])], sessionID: "s")[0]
        check(!otherBadge.isSelf && otherBadge.title == "합성", "other images ignored semantically")
        // KakaoTalk 26.10 drops the badge and names the row "나와의 채팅, <name>"; the room window keeps "<name>".
        let named = try parseStructuralVisibleRows([structural([text("", "나와의 채팅, 합성 이름"), text("", "오후 2:30")])], sessionID: "s")[0]
        check(named.isSelf && named.title == "합성 이름" && named.time == "오후 2:30", "26.10 self prefix marks self and leaves the window name")
        let namedGroup = try parseStructuralVisibleRows([structural([text("", "나와의 채팅, 합성"), text("", "3"), text("", "오후 2:30")])], sessionID: "s")[0]
        check(!namedGroup.isSelf && namedGroup.title == "나와의 채팅, 합성", "a room with members is never the self chat")
        let bare = try parseStructuralVisibleRows([structural([text("", "나와의 채팅, ")])], sessionID: "s")[0]
        check(!bare.isSelf && bare.title == "나와의 채팅, ", "prefix without a name stays literal")
        let unmarked = try parseStructuralVisibleRows([structural([text("", "나와의 채팅 합성")])], sessionID: "s")[0]
        check(!unmarked.isSelf && unmarked.title == "나와의 채팅 합성", "prefix needs its comma")
        let openChat = try parseStructuralVisibleRows([structural([text("", "합성 열린방"), ChatNode(role: "AXImage", label: "badge warehouse room"), text("", "17"), text("", "10월 27일")])], sessionID: "s")[0]
        check(openChat.title == "합성 열린방" && openChat.time == "10월 27일" && openChat.unreadCount == nil, "marked participant count excluded from unread")
        let groupChat = try parseStructuralVisibleRows([structural([text("", "합성 그룹"), text("", "17"), text("", "오후 2:30")], after: [ChatNode(role: "AXImage", label: "decoration"), text("", "4")])], sessionID: "s")[0]
        check(groupChat.title == "합성 그룹" && groupChat.time == "오후 2:30" && groupChat.unreadCount == 4, "observed numeric auxiliary field discarded without assigning meaning")
        let team = try parseStructuralVisibleRows([structural([text("", "팀채팅, 합성 팀"), text("", "5명"), text("", "오후 2:30")])], sessionID: "s")[0]
        check(team.title == "합성 팀" && !team.isSelf, "a team chat shows its name without the prefix")
        let bareTeam = try parseStructuralVisibleRows([structural([text("", "팀채팅, ")])], sessionID: "s")[0]
        check(bareTeam.title == "팀채팅, ", "a bare team prefix stays as it is")
        let teamWord = try parseStructuralVisibleRows([structural([text("", "팀채팅 합성")])], sessionID: "s")[0]
        check(teamWord.title == "팀채팅 합성", "a name that only starts with the word keeps it")
        // KakaoTalk 26.10 (2026-11-27): "N명", a setting after the time, and "안읽음 N".
        let group26 = try parseStructuralVisibleRows([structural([text("", "합성 그룹"), text("", "9명"), text("", "오후 2:30")], after: [text("", "안읽음 3")])], sessionID: "s")[0]
        check(group26.title == "합성 그룹" && group26.time == "오후 2:30" && group26.unreadCount == 3 && !group26.isSelf, "26.10 group row with member count and unread")
        let muted26 = try parseStructuralVisibleRows([structural([text("", "합성"), text("", "오전 10:05, 알림 끄기")])], sessionID: "s")[0]
        check(muted26.time == "오전 10:05" && muted26.unreadCount == nil, "a setting after the time is left out of the time")
        let locked26 = try parseStructuralVisibleRows([structural([text("", "합성 그룹"), text("", "120명"), text("", "11월 18일, 입력창 잠금")], after: [text("", "안읽음 99+")])], sessionID: "s")[0]
        check(locked26.time == "11월 18일" && locked26.unreadCount == nil, "a date with a setting, and a capped 26.10 unread count")
        check(listUnread("안읽음 12") == .some(12) && listUnread("7") == .some(7) && listUnread("99+") == .some(nil) && listUnread("안읽음") == nil && listUnread("새 메시지") == nil, "unread forms")
        check(listMemberCount("17") && listMemberCount("3명") && !listMemberCount("명") && !listMemberCount("세명"), "member count forms")
        check(listTime("오후 2:30, 알림 끄기") == "오후 2:30" && listTime("어제") == "어제" && listTime("합성, 알림 끄기") == nil && listTime("합성") == nil, "time forms")
        structuralRejected(structural([text("", "합성"), text("", "합성 이름, 오후 2:30")]), "a title-like text with a comma is not a time")
        structuralRejected(structural([text("", "합성"), text("", "오후 2:30")], after: [text("", "안읽음 셋")]), "an unread word without a number is not a count")
        let emptyPreview = try parseStructuralVisibleRows([structural([text("", "합성")], preview: ChatNode(role: "AXScrollArea"))], sessionID: "s")[0]
        check(emptyPreview.preview == nil, "explicit empty preview container stays unknown")
        let blankPreview = try parseStructuralVisibleRows([structural([text("", "합성")], preview: ChatNode(role: "AXScrollArea", children: [ChatNode(role: "AXTextArea", value: "")]))], sessionID: "s")[0]
        check(blankPreview.preview == "", "present empty preview preserved")
        structuralRejected(row([text("", "합성"), ChatNode(role: "AXScrollArea")]), "profile anchor required")
        structuralRejected(structural([text("", "합성"), text("", "다른 이름")]), "ambiguous second title rejected")
        structuralRejected(structural([text("", "합성"), text("", "17"), text("", "18"), text("", "오후 2:30")]), "duplicate auxiliary field rejected")
        structuralRejected(structural([text("", "합성"), ChatNode(role: "AXImage", label: "badge warehouse room"), text("", "17"), text("", "잘못된 시간")]), "participant count requires final strong time")
        structuralRejected(structural([text("", "합성"), text("", "오후 99:99")]), "invalid clock rejected")
        structuralRejected(structural([text("", "합성"), text("", "2026-02-30")]), "invalid calendar date rejected")
        structuralRejected(structural([text("", "합성"), text("", "오후 2:30\n")]), "time newline rejected")
        structuralRejected(structural([text("", "합성\n추가")]), "title newline rejected")
        structuralRejected(structural([text("", "합성")], after: [text("", "1"), text("", "2")]), "duplicate unread rejected")
        structuralRejected(structural([text("", "합성")], after: [text("", "2.5")]), "fractional unread rejected structurally")
        structuralRejected(structural([text("", "합성")], after: [text("", "1\n")]), "unread newline rejected")
        structuralRejected(structural([text("", "합성")], after: [ChatNode(role: "AXScrollArea")]), "duplicate preview rejected")
        structuralRejected(structural([text("", "합성")], preview: ChatNode(role: "AXScrollArea", children: [ChatNode(role: "AXTextArea", value: "one"), ChatNode(role: "AXTextArea", value: "two")])), "duplicate preview area rejected")
        structuralRejected(structural([text("", "합성")], preview: ChatNode(role: "AXScrollArea", children: [ChatNode(role: "AXTextArea")])), "missing preview value rejected")
        structuralRejected(structural([text("", "합성"), ChatNode(role: "AXGroup")]), "unobserved row group rejected")
        structuralRejected(structural([text("", "합성"), ChatNode(role: "AXButton", label: "unknown")]), "extra row button rejected")
        structuralRejected(structural([text("", "합성")], after: [ChatNode(role: "AXTextArea", value: "body")] ), "text area outside preview rejected")
        structuralRejected(ChatNode(role: "AXRow", children: [ChatNode(role: "AXCell"), ChatNode(role: "AXCell")]), "multiple cells rejected")
        structuralRejected(structural([text("", " ")]), "blank structural title rejected")
        structuralRejected(structural([text("", "e" + String(repeating: "\u{301}", count: 501))]), "oversized structural title grapheme rejected")
        let unicode = try parseStructuralVisibleRows([structural([text("", String(repeating: "😀", count: 300)), text("", "어제")], preview: ChatNode(role: "AXScrollArea", children: [ChatNode(role: "AXTextArea", value: String(repeating: "e\u{301}", count: 3000))]))], sessionID: "s")[0]
        check(unicode.title.utf16.count == 500 && unicode.preview!.utf16.count == 4000, "structural unicode field budgets")
        do { _ = try parseStructuralVisibleRows(Array(repeating: sample, count: 51), sessionID: "s"); check(false, "structural row limit") }
        catch { check(true, "structural row limit") }
        let emptyStructuralRows = try parseStructuralVisibleRows([], sessionID: "s")
        check(emptyStructuralRows.isEmpty, "structural empty list")
        let selection = try discoverVisibleList(listWindow())
        check(selection.mode == .structural && selection.path == [5, 0], "observed root context selects table only")
        var children = listWindow().children
        children[5] = VisibleListNode(role: "AXScrollArea", children: [VisibleListNode(role: "AXTable"), VisibleListNode(role: "AXScrollBar")])
        let withScrollbar = try discoverVisibleList(listWindow(children))
        check(withScrollbar.mode == .structural && withScrollbar.path == [5, 0], "observed table scrollbar sibling accepted")
        children[5] = VisibleListNode(role: "AXScrollArea", children: [VisibleListNode(role: "AXTable"), VisibleListNode(role: "AXButton")])
        listRejected(listWindow(children), "unexpected table sibling rejected")
        children[5] = VisibleListNode(role: "AXScrollArea", children: [VisibleListNode(role: "AXTable"), VisibleListNode(role: "AXScrollBar"), VisibleListNode(role: "AXScrollBar")])
        listRejected(listWindow(children), "duplicate scrollbar rejected")
        children = listWindow().children
        children[6] = VisibleListNode(role: "AXScrollArea", children: [VisibleListNode(role: "AXList", label: "Chats")])
        listRejected(listWindow(children), "conflicting semantic list context rejected")
        children = listWindow().children
        children.remove(at: 1)
        listRejected(listWindow(children), "navigation context required")
        children = listWindow().children
        children.remove(at: 3)
        listRejected(listWindow(children), "separate content heading required")
        children = listWindow().children
        children.append(VisibleListNode(role: "AXScrollArea", children: [VisibleListNode(role: "AXTable")]))
        listRejected(listWindow(children), "dual tables fail closed")
        children = listWindow().children
        children[5] = VisibleListNode(role: "AXTable")
        listRejected(listWindow(children), "structural table requires direct scroll area")
        children = listWindow().children
        children[1] = VisibleListNode(role: "AXButton", identifier: "chatrooms", label: "채팅")
        children.remove(at: 3)
        listRejected(listWindow(children), "navigation label cannot substitute content heading")
        listRejected(VisibleListNode(role: "AXWindow", title: "검색 결과", minimized: false, children: listWindow().children), "unknown main window rejected")
        listRejected(VisibleListNode(role: "AXWindow", title: "카카오톡", minimized: true, children: listWindow().children), "minimized window rejected")
        // KakaoTalk with open chats not split out: a 채팅 text heading instead of the 채팅 / 오픈채팅 buttons (spec 7.17).
        var single = listWindow().children
        single[3] = VisibleListNode(role: "AXStaticText", value: "채팅")
        let oneList = try discoverVisibleList(listWindow(single))
        check(oneList.mode == .structural && oneList.path == [5, 0], "a 채팅 text heading selects the one chat list")
        listRejected(listWindow(listWindow().children + [VisibleListNode(role: "AXStaticText", value: "채팅")]), "a heading button and a heading text at once fail closed")
        single[3] = VisibleListNode(role: "AXStaticText", value: "친구")
        listRejected(listWindow(single), "another pane's heading is no chat list")
        func shape(_ window: VisibleListNode) -> String {
            do { _ = try visibleListShape(window); return "ok" } catch let problem as ListShapeProblem { return problem.reason } catch { return "other" }
        }
        check(shape(listWindow()) == "ok", "a good list has no shape problem")
        var broken = listWindow().children
        broken.remove(at: 1)
        check(shape(listWindow(broken)) == "sidebar", "a missing side bar button is named")
        broken = listWindow().children
        broken.remove(at: 3)
        check(shape(listWindow(broken)) == "heading", "a missing heading is named")
        broken = listWindow().children
        broken.append(VisibleListNode(role: "AXScrollArea", children: [VisibleListNode(role: "AXTable")]))
        check(shape(listWindow(broken)) == "tables", "two tables are named")
        broken = listWindow().children
        broken[5] = VisibleListNode(role: "AXTable")
        check(shape(listWindow(broken)) == "path", "a table outside a scroll area is named")
        broken = listWindow().children
        broken[5] = VisibleListNode(role: "AXScrollArea", children: [VisibleListNode(role: "AXTable"), VisibleListNode(role: "AXButton")])
        check(shape(listWindow(broken)) == "container", "an odd scroll area is named")
        check(shape(VisibleListNode(role: "AXWindow", title: "카카오톡", minimized: true, children: listWindow().children)) == "window", "a minimized window is named")
        let semantic = try discoverVisibleList(listWindow([
            VisibleListNode(role: "AXButton", label: "채팅"),
            VisibleListNode(role: "AXTextField", label: "검색"),
            VisibleListNode(role: "AXScrollArea", children: [VisibleListNode(role: "AXTable", identifier: "chatList")])
        ]))
        check(semantic.mode == .semantic && semantic.path == [2, 0], "existing semantic discovery retained")
        do { _ = try requireVisibleRows(Optional<[ChatNode]>.none); check(false, "missing visible rows never falls back") }
        catch let error as HostError { check(error.code == "LIST_UNAVAILABLE", "missing visible rows never falls back") }
        let emptyVisibleRows = try requireVisibleRows([ChatNode]())
        check(emptyVisibleRows.isEmpty, "explicit empty visible rows valid")
    }
    static func main() throws {
        do { try structuralChecks() }
        catch { check(false, "structural fixture acceptance") }
        let sample = row([text("title", "합성 채팅방"), text("preview", "합성 미리보기"), text("time", "오후 2:30"), text("unreadCount", "3"), text("isSelf", "true")])
        let chats = try parseVisibleRows([sample], sessionID: "session-one")
        check(chats.count == 1, "one visible row")
        check(chats[0].title == "합성 채팅방", "semantic title")
        check(chats[0].preview == "합성 미리보기", "semantic preview")
        check(chats[0].time == "오후 2:30", "recognized time")
        check(chats[0].unreadCount == 3, "unread count")
        check(chats[0].isSelf, "explicit self flag")
        check(chats[0].id == "visible-session-one-0", "session only identifier")
        let next = try parseVisibleRows([sample], sessionID: "session-two")
        check(chats[0].id != next[0].id, "no durable identity")
        let missing = try parseVisibleRows([row([text("title", "모르는 상태")])], sessionID: "s")[0]
        check(missing.unreadCount == nil, "missing unread stays unknown")
        check(missing.time == nil, "missing time stays unknown")
        check(missing.preview == nil, "missing preview stays unknown")
        check(!missing.isSelf, "self only with evidence")
        check(missing.json["unreadCount"] is NSNull, "wire unread null")
        rejected(row([ChatNode(role: "AXStaticText", value: "이름 오후 2:30")]), "do not guess combined fields")
        rejected(row([text("title", "이름\n오후 2:30")]), "combined title rejected")
        rejected(row([text("title", "one"), text("roomName", "two")]), "ambiguous title rejected")
        rejected(row([text("title", "  ")]), "empty title rejected")
        rejected(row([text("title", "one"), text("unread", "-1")]), "negative unread rejected")
        rejected(row([text("title", "one"), text("unread", "2.5")]), "fractional unread rejected")
        rejected(row([text("title", "one"), text("unread", "99+")]), "ambiguous unread rejected")
        rejected(row([text("title", "one"), text("isSelf", "yes")]), "ambiguous self rejected")
        rejected(row([text("title", "one"), ChatNode(role: "AXTextArea", value: "message body")]), "text area rejected")
        rejected(ChatNode(role: "AXCell", children: [text("title", "one")]), "row role required")
        let capped = try parseVisibleRows([row([text("title", String(repeating: "가", count: 600)), text("preview", String(repeating: "나", count: 5000))])], sessionID: "s")[0]
        check(capped.title.count == 500, "title cap")
        check(capped.preview?.count == 4000, "preview cap")
        let unicode = try parseVisibleRows([row([text("title", String(repeating: "😀", count: 300)), text("preview", String(repeating: "😀", count: 3000))])], sessionID: "s")[0]
        check(unicode.title.utf16.count <= 500, "title UTF16 cap")
        check(unicode.preview!.utf16.count <= 4000, "preview UTF16 cap")
        let combining = try parseVisibleRows([row([text("title", String(repeating: "e\u{301}", count: 300)), text("preview", String(repeating: "e\u{301}", count: 3000))])], sessionID: "s")[0]
        check(combining.title.utf16.count <= 500, "combining title UTF16 cap")
        check(combining.preview!.utf16.count <= 4000, "combining preview UTF16 cap")
        rejected(row([text("title", "e" + String(repeating: "\u{301}", count: 501))]), "oversized title grapheme rejected")
        do { _ = try parseVisibleRows(Array(repeating: sample, count: 51), sessionID: "s"); check(false, "row limit") }
        catch { check(true, "row limit") }
        let empty = try parseVisibleRows([], sessionID: "s")
        check(empty.isEmpty, "empty visible list")
        let oddTime = try parseVisibleRows([row([text("title", "one"), text("time", "unrecognized private detail")])], sessionID: "s")[0]
        check(oddTime.time == nil, "unrecognized timestamp omitted")
        let many = try parseVisibleRows(Array(repeating: row([text("title", String(repeating: "가", count: 500)), text("preview", String(repeating: "나", count: 4000))]), count: 50), sessionID: "s")
        let response = boundedListResponse(id: "bounded", snapshot: ChatSnapshot(source: "kakao-visible", chats: many, observedAt: "2026-10-27T00:00:00Z"))
        let encoded = try JSONSerialization.data(withJSONObject: response)
        check(encoded.count <= 65536, "aggregate wire cap")
        let responseData = response["data"] as! [String: Any]
        check((responseData["chats"] as! [[String: Any]]).count < 50, "aggregate rows reduced")
        var burst = RequestBudget()
        check((0..<600).allSatisfy { burst.allow(at: TimeInterval($0) * 0.05) }, "600 requests allowed within a minute")
        check(!burst.allow(at: 30.5), "601st request within a minute rejected")
        check(burst.allow(at: 60.05), "budget frees up once the oldest request is a minute old")
        var polling = RequestBudget()
        check((0..<1800).allSatisfy { polling.allow(at: TimeInterval($0) * 2) }, "two-second polling runs for an hour")
        try RedactTests.run()
        try ImageCropTests.run()
        try LinkPreviewTests.run()
        try RoomTests.run()
        try ChatListTests.run()
        try ChatTabTests.run()
        try RoomJSONTests.run()
        try ListToleranceTests.run()
        try CaptureTests.run()
        try DateOCRTests.run()
        try SenderTests.run()
        try StabilityTests.run()
        try RoomReadTests.run()
        try UsageTests.run()
        print("\(checks) synthetic parser checks passed")
    }
}
