import Foundation
import CoreGraphics

// Synthetic room rows shaped like the stage-0 findings (spec 12a). No real content.
enum RoomTests {
    static let window = CGRect(x: 1000, y: 40, width: 380, height: 760)
    static func n(_ role: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, value: String? = nil, description: Bool = false, pressable: Bool = false, links: [String] = []) -> RoomNode {
        RoomNode(role: role, frame: CGRect(x: window.minX + x, y: y, width: w, height: h), value: value, hasDescription: description, pressable: pressable, links: links)
    }
    static func other(name: String?, text: String, time: String?) -> RoomRow {
        var cells: [RoomNode] = []
        if let name { cells += [n("AXButton", 14, 100, 36, 36, description: true), n("AXStaticText", 60, 100, 21, 18, value: name)] }
        if let time { cells.append(n("AXStaticText", 200, 140, 48, 16, value: time)) }
        cells += [n("AXImage", 58, 120, 143, 31), n("AXTextArea", 66, 127, 130, 16, value: text)]
        return RoomRow(cells: cells)
    }
    static func mine(_ text: String, time: String?, unread: String? = nil, links: [String] = []) -> RoomRow {
        var cells: [RoomNode] = []
        if let time { cells.append(n("AXStaticText", 150, 140, 48, 16, value: time)) }
        if let unread { cells.append(n("AXStaticText", 186, 124, 8, 14, value: unread)) }
        cells += [n("AXImage", 200, 120, 160, 31), n("AXTextArea", 207, 127, 146, 16, value: text, links: links)]
        return RoomRow(cells: cells)
    }

    static func run() throws {
        let date = RoomRow(cells: [n("AXButton", 100, 60, 175, 28)])
        let rows = [date, other(name: "합성 친구", text: "안녕", time: nil), other(name: nil, text: "잘 지내?", time: "오후 3:12"),
                    mine("응 https://a.example/x 봐", time: "오후 3:13", unread: "1", links: ["https://a.example/x"])]
        let all = parseRoom(rows, window: window)
        ParserTests.check(all.count == 4 && all[0].kind == "date" && all[0].imageNodes == [0], "date divider kept as a date message")
        let messages = Array(all.dropFirst())
        ParserTests.check(messages[0].kind == "text" && !messages[0].mine && messages[0].sender == "합성 친구" && messages[0].time == nil, "first message of a group carries the sender")
        ParserTests.check(messages[1].sender == "합성 친구" && messages[1].time == "오후 3:12", "continuation inherits the sender and keeps its time")
        ParserTests.check(messages[2].mine && messages[2].sender == nil && messages[2].unreadCount == 1, "my message with unread count")
        ParserTests.check(messages[2].urls == ["https://a.example/x"], "link URLs collected")
        ParserTests.check(messages.allSatisfy { $0.imageNodes.isEmpty }, "a whole text carries no item")

        // KakaoTalk shows the start of a long text and ends it with an ellipsis; that text gets an item to show it from.
        let cut = parseRoom([other(name: "합성 친구", text: "긴 공지의 앞부분…", time: "오후 3:14"), mine("내 긴 글의 앞부분...", time: "오후 3:15")], window: window)
        ParserTests.check(cut.count == 2 && cut.allSatisfy { $0.kind == "text" }, "a cut text is still a text")
        ParserTests.check(cut[0].imageNodes == [4] && cut[1].imageNodes == [2], "a cut text points at its text area")
        ParserTests.check(messageJSON(cut[0], imageIds: [], itemId: "item-1")["imageId"] is NSNull, "a cut text has no photo")

        let photo = RoomRow(cells: [n("AXStaticText", 150, 400, 49, 16, value: "오후 3:20"), n("AXButton", 110, 380, 32, 32, description: true), n("AXImage", 168, 300, 171, 302)])
        let bundle = RoomRow(cells: [n("AXStaticText", 60, 600, 49, 16, value: "오후 3:21"), n("AXButton", 14, 560, 36, 36, description: true),
                                     n("AXStaticText", 60, 540, 21, 18, value: "합성 친구"), n("AXButton", 290, 600, 32, 32, description: true),
                                     n("AXImage", 58, 560, 127, 253), n("AXImage", 186, 560, 127, 127), n("AXImage", 186, 688, 127, 127)])
        let emoticon = RoomRow(cells: [n("AXStaticText", 200, 900, 49, 16, value: "오후 3:22"), n("AXImage", 58, 800, 122, 122)])
        let emoticonText = RoomRow(cells: [n("AXImage", 58, 950, 122, 122), n("AXImage", 58, 1080, 120, 31), n("AXTextArea", 66, 1087, 100, 16, value: "같이 보내요")])
        let card = RoomRow(cells: [n("AXStaticText", 100, 1200, 54, 16, value: "오후 3:23"), n("AXButton", 110, 1200, 32, 32, description: true),
                                   n("AXButton", 168, 1100, 212, 361, pressable: true), n("AXButton", 168, 1100, 212, 329, pressable: true),
                                   n("AXTextArea", 179, 1300, 190, 15, value: "카드 제목"), n("AXButton", 169, 1340, 210, 38, pressable: true)])
        let strange = RoomRow(cells: [n("AXButton", 14, 1500, 36, 36, description: true), n("AXStaticText", 60, 1500, 21, 18, value: "합성 친구"),
                                      n("AXStaticText", 60, 1520, 60, 18, value: "파일"), n("AXStaticText", 60, 1540, 60, 18, value: "크기"), n("AXButton", 200, 1540, 40, 20, pressable: true)])
        let more = parseRoom([photo, bundle, emoticon, emoticonText, card, strange], window: window)
        ParserTests.check(more.count == 5, "photo, bundle, emoticon, emoticon with text, unknown; card row skipped")
        ParserTests.check(more[0].kind == "photo" && more[0].mine && more[0].imageNodes == [2] && more[0].width == 171 && more[0].height == 302, "photo with share button")
        ParserTests.check(more[1].kind == "photo" && !more[1].mine && more[1].sender == "합성 친구" && more[1].imageNodes == [4, 5, 6] && more[1].width == 255 && more[1].height == 255, "bundle is one photo message sized to its box")
        ParserTests.check(more[2].kind == "emoticon" && more[2].text == nil && more[2].imageNodes == [1], "square image without share is an emoticon")
        let myBundle = RoomRow(cells: [n("AXStaticText", 60, 2000, 49, 16, value: "오후 3:30"), n("AXButton", 72, 2000, 32, 32, description: true),
                                       n("AXImage", 110, 1900, 127, 127), n("AXImage", 238, 1900, 127, 127)])
        ParserTests.check(parseRoom([myBundle], window: window).first?.mine == true, "my bundle stays mine though its first image sits left of the middle")
        ParserTests.check(more[3].kind == "emoticon" && more[3].text == "같이 보내요" && more[3].imageNodes == [0], "emoticon sent with text keeps the text")
        let waiting = { (stamp: String) in RoomRow(cells: [n("AXStaticText", 200, 2140, 48, 30, value: stamp), n("AXButton", 14, 2100, 36, 36, description: true),
                                                           n("AXStaticText", 60, 2100, 21, 18, value: "합성 친구"), n("AXImage", 58, 2120, 143, 31), n("AXTextArea", 66, 2127, 130, 16, value: "아직 안 읽음")]) }
        for stamp in ["1 오후 12:53", "1\n오후 12:53"] {
            let unread = parseRoom([waiting(stamp)], window: window).first
            ParserTests.check(unread?.sender == "합성 친구", "the unread count joined to the time is not taken for the sender")
            ParserTests.check(unread?.time == "오후 12:53" && unread?.unreadCount == 1, "the unread count joined to the time is split into both")
        }
        let myWaiting = RoomRow(cells: [n("AXStaticText", 150, 2240, 48, 30, value: "2 오전 9:05"), n("AXImage", 200, 2220, 160, 31), n("AXTextArea", 207, 2227, 146, 16, value: "내 메시지")])
        let waitingMine = parseRoom([myWaiting], window: window).first
        ParserTests.check(waitingMine?.mine == true && waitingMine?.time == "오전 9:05" && waitingMine?.unreadCount == 2, "my message keeps a time joined to its unread count")
        let numbered = RoomRow(cells: [n("AXButton", 14, 2300, 36, 36, description: true), n("AXStaticText", 60, 2300, 40, 18, value: "3 오후반"),
                                       n("AXImage", 58, 2320, 143, 31), n("AXTextArea", 66, 2327, 130, 16, value: "이름")])
        ParserTests.check(parseRoom([numbered], window: window).first?.sender == "3 오후반", "a name starting with a number stays a name")
        // KakaoTalk 26.9 puts two small pressable buttons under a message that has reactions (measured 2026-11-05). They are
        // not content, and a message with them is still a message, not a link card.
        let reaction = { (x: CGFloat, y: CGFloat) in n("AXButton", x, y, 24, 24, pressable: true) }
        let reacted = RoomRow(cells: [reaction(66, 2490), reaction(94, 2490), n("AXButton", 14, 2400, 36, 36, description: true),
                                      n("AXStaticText", 300, 2460, 46, 30, value: "99 오후 7:16"), n("AXButton", 340, 2440, 32, 32, description: true),
                                      n("AXStaticText", 60, 2400, 89, 18, value: "합성 친구"), n("AXImage", 58, 2420, 216, 538),
                                      n("AXTextArea", 66, 2427, 200, 496, value: "공감이 달린 긴 글...", links: ["https://a.example/r"]), n("AXButton", 58, 2960, 216, 35)])
        let myReacted = RoomRow(cells: [reaction(250, 2600), reaction(278, 2600), n("AXStaticText", 150, 2560, 48, 16, value: "오후 7:20"),
                                        n("AXImage", 200, 2540, 160, 31), n("AXTextArea", 207, 2547, 146, 16, value: "내 글에도 공감")])
        let reactedCard = RoomRow(cells: card.cells + [reaction(168, 1470), reaction(196, 1470)])
        let withReactions = parseRoom([reacted, myReacted, reactedCard], window: window)
        ParserTests.check(withReactions.count == 2, "messages with reactions are kept; a link card with reactions is still skipped")
        ParserTests.check(withReactions.first?.kind == "text" && withReactions.first?.sender == "합성 친구" && withReactions.first?.time == "오후 7:16"
                          && withReactions.first?.unreadCount == 99 && withReactions.first?.urls == ["https://a.example/r"], "a reacted message keeps its sender, time, count and link")
        ParserTests.check(withReactions.first?.imageNodes == [7], "a reacted cut text still points at its text area")
        ParserTests.check(withReactions.last?.mine == true && withReactions.last?.text == "내 글에도 공감", "my reacted message stays mine")

        // KakaoTalk marks where the reader stopped with a text "여기까지 읽었습니다." and no sender, time or count of its own
        // (2026-11-06 user report). It is a divider, not a message; a message someone sends with that text keeps its time.
        let marker = RoomRow(cells: [n("AXTextArea", 130, 2800, 120, 16, value: "여기까지 읽었습니다.")])
        let markerInBubble = RoomRow(cells: [n("AXImage", 58, 2830, 143, 31), n("AXTextArea", 66, 2837, 130, 16, value: "여기까지 읽었습니다")])
        let typed = other(name: nil, text: "여기까지 읽었습니다.", time: "오후 2:41")
        let marked = parseRoom([other(name: "합성 친구", text: "앞", time: nil), marker, other(name: nil, text: "뒤", time: "오후 2:40"), markerInBubble, typed], window: window)
        ParserTests.check(marked.map(\.kind) == ["text", "system", "text", "system", "text"], "the read marker is a divider; a typed message with its text stays a message")
        ParserTests.check(marked[1].text == "여기까지 읽었습니다" && marked[1].sender == nil && !marked[1].mine && marked[1].imageNodes.isEmpty, "the divider carries a fixed text and no sender")
        ParserTests.check(marked[2].sender == "합성 친구" && marked[4].sender == "합성 친구", "the message after the marker keeps the sender before it")

        // With 24-hour time KakaoTalk shows "14:05", and "1 14:05" while one person has yet to read (2026-11-06 user request).
        let day = parseRoom([other(name: "합성 친구", text: "오후 두 시", time: "14:05"), other(name: nil, text: "아침", time: "9:05"),
                             RoomRow(cells: [n("AXStaticText", 150, 2740, 48, 30, value: "1 14:07"), n("AXImage", 200, 2720, 160, 31), n("AXTextArea", 207, 2727, 146, 16, value: "내 글")])], window: window)
        ParserTests.check(day.map(\.time) == ["14:05", "9:05", "14:07"], "24-hour times are read as times")
        ParserTests.check(day.first?.sender == "합성 친구" && day.last?.unreadCount == 1 && day.last?.mine == true, "a 24-hour time with an unread count splits into both")

        let tableBox = CGRect(x: 0, y: -1400, width: 360, height: 2000)
        let viewBox = CGRect(x: 0, y: 100, width: 360, height: 500)
        ParserTests.check(abs(centredScrollValue(element: CGRect(x: 0, y: -400, width: 200, height: 100), table: tableBox, viewport: viewBox) - 800.0 / 1500.0) < 0.0001, "an element is centred by the scroll bar")
        ParserTests.check(centredScrollValue(element: CGRect(x: 0, y: -1390, width: 200, height: 100), table: tableBox, viewport: viewBox) == 0, "an element near the top stops at the top")
        ParserTests.check(centredScrollValue(element: CGRect(x: 0, y: 550, width: 200, height: 40), table: tableBox, viewport: viewBox) == 1, "an element near the bottom stops at the bottom")

        // Rows KakaoTalk has not drawn carry estimated heights: the photo sits 400pt lower than its frame said once the
        // rows around it are drawn (2026-11-06 user report: an earlier photo failed and KakaoTalk showed somewhere else).
        final class Table {
            var value = 1.0, drawn = false
            let viewport = CGRect(x: 0, y: 100, width: 360, height: 500)
            var height: CGFloat { drawn ? 4400 : 4000 }
            var photo: CGRect { CGRect(x: 0, y: viewport.minY - CGFloat(value) * (height - viewport.height) + (drawn ? 2000 : 1600), width: 210, height: 100) }
            var frame: CGRect { CGRect(x: 0, y: viewport.minY - CGFloat(value) * (height - viewport.height), width: 360, height: height) }
        }
        let shifting = Table()
        var centred = 0
        let found = scrollUntilShown(tries: 4, inView: { shifting.viewport.contains(shifting.photo) }, centre: {
            shifting.value = centredScrollValue(element: shifting.photo, table: shifting.frame, viewport: shifting.viewport)
            shifting.drawn = true
            centred += 1
            return true
        }, settle: {})
        ParserTests.check(found.moved && found.shown && centred == 2, "a photo the first jump misses is centred again where it now is")
        let gone = scrollUntilShown(tries: 4, inView: { nil }, centre: { true }, settle: {})
        ParserTests.check(!gone.moved && !gone.shown, "an element with no frame is not scrolled to")
        var stuck = 0
        let never = scrollUntilShown(tries: 3, inView: { false }, centre: { stuck += 1; return true }, settle: {})
        ParserTests.check(never.moved && !never.shown && stuck == 3, "tries stop after the limit")
        ParserTests.check(scrollUntilShown(tries: 4, inView: { true }, centre: { false }, settle: {}) == (false, true), "an element already in view is left alone")
        ParserTests.check(more[4].kind == "unknown" && more[4].sender == "합성 친구", "unknown row is reported, not guessed")
        let box = more[1]
        let json = messageJSON(box, imageIds: ["a", "b", "c"], itemId: "a")
        let images = json["images"] as? [[String: Any]] ?? []
        ParserTests.check(images.count == 3 && images[1]["x"] as? Int == 128 && images[1]["y"] as? Int == 0 && images[2]["y"] as? Int == 128 && json["imageId"] as? String == "a", "bundle images carry their offsets in the box")

        let twins = [Chat(id: "visible-s-0", title: "같은 이름", preview: "하나", time: "오후 2:00", unreadCount: nil, isSelf: false),
                     Chat(id: "visible-s-1", title: "같은 이름", preview: "둘", time: "오후 2:00", unreadCount: nil, isSelf: false, row: 1)]
        check(try roomRows(title: "같은 이름", preview: "둘", time: "오후 2:00", in: twins).exact?.row == 1, "same-named rooms are told apart by preview")
        let changed = try roomRows(title: "같은 이름", preview: "셋", time: "오후 3:00", in: twins)
        check(changed.exact == nil && changed.named.count == 2, "a changed room is only known by name")
        let empty = try roomRows(title: "다른 이름", preview: nil, time: nil, in: twins)
        check(empty.exact == nil && empty.named.isEmpty, "a room not on this screen is not found")
        let clones = [twins[0], Chat(id: "visible-s-1", title: "같은 이름", preview: "하나", time: "오후 2:00", unreadCount: nil, isSelf: false, row: 1)]
        do { _ = try roomRows(title: "같은 이름", preview: "하나", time: "오후 2:00", in: clones); check(false, "rows that look identical are refused") }
        catch let error as HostError { check(error.code == "ROOM_AMBIGUOUS", "rows that look identical are refused") }

        check(safeToPressReturn(focusedRole: "AXTable", inListWindow: true), "Return allowed on the list")
        check(!safeToPressReturn(focusedRole: "AXTextArea", inListWindow: false), "Return refused on a room input")
        check(!safeToPressReturn(focusedRole: "AXSearchField", inListWindow: true), "Return refused on the search field")
        check(!safeToPressReturn(focusedRole: "AXRow", inListWindow: false), "Return refused outside the list window")

        for shown in ["13:05", "PM 1:05", "오후 1:05:30", "1 13:05"] {
            let parsed = parseRoom([other(name: shown, text: "합성", time: nil)], window: window)
            check(parsed.first?.sender == nil, "a time in an unknown format is not a sender")
        }
        check(parseRoom([other(name: "13:05 모임", text: "합성", time: nil)], window: window).first?.sender == "13:05 모임", "a name with a time in it is still a name")
        let stale = parseRoom([other(name: "합성", text: "첫째", time: nil), other(name: "13:05", text: "둘째", time: nil), RoomRow(cells: [n("AXImage", 58, 120, 143, 31), n("AXTextArea", 66, 127, 130, 16, value: "셋째")])], window: window)
        check(stale.last?.sender == nil, "a dropped name does not hand the row after it to the person before")
        check(looksLikeTime("13:05") && looksLikeTime("AM 1:05") && !looksLikeTime("합성 13:05") && !looksLikeTime(nil), "only a bare time looks like one")

        check(windowIsRoom(title: "같은 이름 ", room: "같은 이름"), "spaces at the end of a window title do not make it another room")
        check(windowIsRoom(title: "같은 이름".decomposedStringWithCanonicalMapping, room: "같은 이름"), "decomposed Hangul is the same room")
        check(!windowIsRoom(title: "다른 이름", room: "같은 이름"), "another title is another room")
        check(!windowIsRoom(title: nil, room: "같은 이름"), "a window with no title is not the room")
        check(!windowIsRoom(title: "", room: "같은 이름"), "a window with an empty title is not the room")
        check((try? checkReuse(titleRows: 1)) != nil, "an open window is used when one room has the name")
        do { try checkReuse(titleRows: 2); check(false, "an open window is refused when rooms share the name") }
        catch let error as HostError { check(error.code == "ROOM_AMBIGUOUS", "an open window is refused when rooms share the name") }
        do { try checkReuse(titleRows: nil); check(false, "an open window waits for the whole list") }
        catch let error as HostError { check(error.code == "ROOM_LIST_PENDING", "an open window waits for the whole list") }

        var registry = RoomRegistry<NSObject>()
        let token = registry.add(NSObject(), title: "합성")
        check(token.range(of: "\\A[A-Za-z0-9_-]{16,64}\\z", options: .regularExpression) != nil, "tokens use the request ID alphabet")
        check((try? registry.entry(token))?.title == "합성", "token resolves to the room it was opened for")
        do { _ = try registry.entry("unknown-token-000"); check(false, "unknown token refused") }
        catch let error as HostError { check(error.code == "ROOM_TOKEN_INVALID", "unknown token refused") }

        var inFront = false
        let guardian = FocusGuard(kakaoInFront: { inFront })
        check((try? guardian.run { 1 }) == 1, "the guard passes while KakaoTalk stays behind")
        do { _ = try guardian.run { inFront = true }; check(false, "KakaoTalk coming forward stops") }
        catch let error as HostError { check(error.code == "FOCUS_GUARD", "KakaoTalk coming forward stops") }
        check((try? guardian.run { 2 }) == 2, "KakaoTalk already in front is the user's doing")
        check((try? guardian.run { inFront = false; return 3 }) == 3, "KakaoTalk going behind is the user's doing")
        let top: [[String: Any]] = [["kCGWindowLayer": 25, "kCGWindowOwnerPID": Int32(7)], ["kCGWindowLayer": 0, "kCGWindowOwnerPID": Int32(8)], ["kCGWindowLayer": 0, "kCGWindowOwnerPID": Int32(9)]]
        check(frontWindowOwner(top) == 8, "the front app owns the first normal window")
        check(frontWindowOwner([["kCGWindowLayer": 25, "kCGWindowOwnerPID": Int32(7)]]) == nil, "floating windows name no front app")
    }
    static func check(_ condition: Bool, _ name: String) { ParserTests.check(condition, name) }
}

enum RoomJSONTests {
    static func run() throws {
        let long = RoomMessage(kind: "text", mine: false, sender: String(repeating: "이", count: 600), time: String(repeating: "1", count: 120),
                               text: String(repeating: "가", count: 12_000), unreadCount: 2, imageNodes: [], imageFrames: [], width: 0, height: nil,
                               urls: (0..<25).map { "https://a.example/\($0)" } + ["https://a.example/" + String(repeating: "x", count: 3000)], rowIndex: 0)
        let json = messageJSON(long, imageIds: [], itemId: "item-1")
        ParserTests.check((json["text"] as? String)?.unicodeScalars.count == 10_000, "message text capped at 10,000 code points")
        ParserTests.check((json["sender"] as? String)?.count == 500 && (json["time"] as? String)?.count == 100, "sender and time capped")
        ParserTests.check(json["width"] is NSNull, "zero sizes become null")
        ParserTests.check((json["urls"] as? [String])?.count == 20 && (json["urls"] as? [String])?.allSatisfy { $0.count <= 2048 } == true, "urls capped and long ones dropped")
        ParserTests.check(json["itemId"] as? String == "item-1" && json["imageId"] is NSNull && (json["images"] as? [Any])?.isEmpty == true, "ids passed through")
    }
}
