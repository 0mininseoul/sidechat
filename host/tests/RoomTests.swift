import Foundation
import CoreGraphics

// Synthetic room rows shaped like the stage-0 findings (spec 12a). No real content.
enum RoomTests {
    static let window = CGRect(x: 1000, y: 40, width: 380, height: 760)
    static func n(_ role: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, value: String? = nil, description: Bool = false, pressable: Bool = false, links: [String] = [],
                  nested: Bool = false, label: String? = nil) -> RoomNode {
        RoomNode(role: role, frame: CGRect(x: window.minX + x, y: y, width: w, height: h), value: value, hasDescription: description || label != nil, pressable: pressable, links: links,
                 nested: nested, label: label)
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

        // A reply draws "…에게 답장" and the quoted text inside its bubble, above the text, and exposes neither (measured
        // 2026-11-07: bubble 81pt, text 16pt starting 57pt below the bubble's top; a plain text starts 8pt below it).
        let reply = RoomRow(cells: [n("AXButton", 14, 3000, 36, 36, description: true), n("AXStaticText", 60, 3000, 21, 18, value: "합성 친구"),
                                    n("AXStaticText", 290, 3060, 53, 30, value: "오후 12:50"), n("AXImage", 58, 3024, 213, 81), n("AXTextArea", 66, 3081, 200, 16, value: "답장 본문")])
        let longText = RoomRow(cells: [n("AXImage", 58, 3200, 288, 458), n("AXTextArea", 66, 3208, 275, 416, value: "긴 글..."), n("AXButton", 60, 3624, 287, 35)])
        let myReply = RoomRow(cells: [n("AXStaticText", 150, 3360, 48, 16, value: "오후 12:52"), n("AXImage", 200, 3300, 160, 70), n("AXTextArea", 207, 3346, 146, 16, value: "내 답장")])
        let replies = parseRoom([reply, longText, myReply], window: window)
        ParserTests.check(replies.map(\.kind) == ["text", "text", "text"] && replies[0].text == "답장 본문" && replies[0].sender == "합성 친구", "a reply is still a text from its sender")
        ParserTests.check(replies[0].replyNode == 3 && replies[2].replyNode == 1 && replies[2].mine, "a reply points at its bubble, mine too")
        ParserTests.check(replies[1].replyNode == nil, "a long text with a show-all button is not a reply")
        ParserTests.check(messageJSON(replies[0], imageIds: [], itemId: nil, replyId: "item-9")["replyId"] as? String == "item-9"
                          && messageJSON(replies[1], imageIds: [], itemId: nil, replyId: nil)["replyId"] is NSNull, "the reply id goes out, or null")
        let quote = replyQuoteRect(bubble: CGRect(x: 58, y: 3024, width: 269, height: 81), text: CGRect(x: 66, y: 3081, width: 256, height: 16))
        ParserTests.check(quote == CGRect(x: 58, y: 3024, width: 269, height: 55), "the quote is the bubble above the text")
        ParserTests.check(replyQuoteRect(bubble: CGRect(x: 0, y: 0, width: 100, height: 31), text: CGRect(x: 8, y: 8, width: 80, height: 16)) == nil, "no quote above a plain text")
        let label = replyLabel(lines: ["합성 친구에게 답장", "합성 인용의 앞줄", "합성 인용의 뒷줄..."])
        ParserTests.check(label?.to == "합성 친구" && label?.quote == "합성 인용의 앞줄 합성 인용의 뒷줄...", "the reply label names whom it answers and what")
        ParserTests.check(replyLabel(lines: ["사진"])?.to == nil && replyLabel(lines: ["사진"])?.quote == "사진", "a quote without a readable label keeps the quote")
        ParserTests.check(replyLabel(lines: ["  "]) == nil && replyLabel(lines: []) == nil, "nothing read is nothing")
        ParserTests.check(replyLabel(lines: ["나에게 답장"])?.to == "나" && replyLabel(lines: ["나에게 답장"])?.quote == nil, "a label alone is kept")
        // KakaoTalk 26.10 draws no bubble: a reply's text starts far below its row's top (measured 2026-11-27: 67pt, a plain
        // text 13-18pt) and the quote is drawn in between. The reply then points at the row itself, one past its parts.
        let myReply26 = RoomRow(cells: [n("AXTextArea", 165, 3467, 197, 14, value: "합성 답")], top: 3400)
        let plain26 = RoomRow(cells: [n("AXTextArea", 80, 3613, 282, 16, value: "합성 글")], top: 3600)
        let otherFirst26 = RoomRow(cells: [n("AXButton", 14, 3700, 36, 36, description: true), n("AXStaticText", 60, 3700, 40, 18, value: "합성 친구"),
                                           n("AXTextArea", 60, 3722, 200, 16, value: "합성 첫 글")], top: 3700)
        let otherReply26 = RoomRow(cells: [n("AXButton", 14, 3800, 36, 36, description: true), n("AXStaticText", 60, 3800, 40, 18, value: "합성 친구"),
                                           n("AXTextArea", 60, 3870, 200, 16, value: "합성 남의 답")], top: 3800)
        let untold = RoomRow(cells: [n("AXTextArea", 165, 3967, 197, 14, value: "합성 답")])
        let replies26 = parseRoom([myReply26, plain26, otherFirst26, otherReply26, untold], window: window)
        ParserTests.check(replies26.map(\.kind) == ["text", "text", "text", "text", "text"] && replies26[0].mine && replies26[3].sender == "합성 친구", "26.10 replies stay texts")
        ParserTests.check(replies26[0].replyNode == 1 && replies26[3].replyNode == 3, "a 26.10 reply points at its row")
        ParserTests.check(replies26[1].replyNode == nil && replies26[2].replyNode == nil, "a plain 26.10 text, or one under its sender's name, is no reply")
        ParserTests.check(replies26[4].replyNode == nil, "a row without its top is never a 26.10 reply")
        ParserTests.check(replyQuoteAbove(text: CGRect(x: 165, y: 386, width: 197, height: 14), top: 319) == CGRect(x: 157, y: 321, width: 213, height: 63),
                          "the 26.10 quote is the space above the text")
        ParserTests.check(replyQuoteAbove(text: CGRect(x: 80, y: 421, width: 282, height: 16), top: 408) == nil, "no 26.10 quote above a plain text")
        ParserTests.check(quoteTop(row: 3800, text: CGRect(x: 60, y: 3870, width: 200, height: 16),
                                   others: [CGRect(x: 14, y: 3800, width: 36, height: 36), CGRect(x: 60, y: 3800, width: 40, height: 18), CGRect(x: 60, y: 3890, width: 48, height: 16)]) == 3818,
                          "the quote starts under the sender's name, not under the picture beside the text")

        // KakaoTalk's notices (someone joined or left, the read marker) are a text area with no bubble, name or time.
        let joined = RoomRow(cells: [n("AXTextArea", 124, 3500, 132, 15, value: "합성 친구님이 들어왔습니다.")])
        let notices = parseRoom([other(name: "합성 친구", text: "앞", time: nil), joined, other(name: nil, text: "뒤", time: "오후 3:00")], window: window)
        ParserTests.check(notices.map(\.kind) == ["text", "system", "text"] && notices[1].text == "합성 친구님이 들어왔습니다." && notices[1].sender == nil, "a bare text area is a notice")
        ParserTests.check(notices[2].sender == "합성 친구", "the message after a notice keeps the sender before it")

        // Business messages from KakaoTalk channels (measured 2026-11-07 in three channel rooms, structure only). A card has
        // two pressable buttons of one frame as its bubble, an image, a body and its buttons, whose labels are not exposed.
        let b = { (x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat) in n("AXButton", x, y, w, h, pressable: true) }
        let channelCard = RoomRow(cells: [n("AXButton", 14, 4000, 36, 36, description: true), n("AXStaticText", 60, 4000, 60, 18, value: "합성 채널"),
                                   n("AXStaticText", 280, 4400, 52, 16, value: "오후 2:10"), b(58, 4020, 212, 410), b(58, 4020, 212, 410), b(58, 4020, 212, 160),
                                   n("AXImage", 58, 4020, 212, 160), n("AXTextArea", 69, 4190, 190, 120, value: "주문이 접수됐어요."), b(59, 4320, 210, 78),
                                   n("AXStaticText", 58, 4410, 212, 16, value: "알림톡 안내 문구")])
        let above = RoomRow(cells: [n("AXTextArea", 18, 3950, 344, 45, value: "채널 안내 문구"), n("AXButton", 9, 3944, 362, 58, pressable: true)])
        let business = parseRoom([above, channelCard], window: window)
        // The card's image is back now that a capture leaves out the channel's menu panel (2026-11-27, spec 7.35).
        ParserTests.check(business.map(\.kind) == ["system", "photo", "text"], "a channel card is a photo and its text, under a notice line")
        ParserTests.check(business[1].sender == "합성 채널" && business[1].imageNodes == [6] && business[2].time == "오후 2:10", "the card keeps its channel, time and image")
        ParserTests.check(business[2].text == "주문이 접수됐어요." && business[2].buttons && business[2].imageNodes == [8], "the card's text points at its buttons; its footer is left out")
        // Labels and values side by side in a card are one line, as KakaoTalk shows them.
        let fields = RoomRow(cells: [n("AXButton", 14, 6000, 36, 36, description: true), n("AXStaticText", 59, 5999, 53, 18, value: "합성 채널"),
                                     n("AXStaticText", 273, 6435, 46, 16, value: "오전 9:00"), b(58, 6023, 212, 428), b(58, 6023, 212, 428),
                                     n("AXStaticText", 68, 6033, 192, 17, value: "알림 머리"), b(58, 6058, 212, 107), n("AXImage", 58, 6058, 212, 107),
                                     n("AXStaticText", 68, 6183, 134, 18, value: "상품 이름"), n("AXStaticText", 68, 6247, 47, 17, value: "이름표 1"),
                                     n("AXStaticText", 119, 6247, 141, 17, value: "값 1"), n("AXStaticText", 68, 6265, 47, 17, value: "이름표 2"),
                                     n("AXStaticText", 119, 6265, 141, 17, value: "값 2"), n("AXTextArea", 69, 6309, 190, 45, value: "본문"), b(59, 6363, 210, 78),
                                     n("AXImage", 247, 6012, 34, 34, description: true)])
        let fieldCard = parseRoom([fields], window: window)
        ParserTests.check(fieldCard.map(\.kind) == ["photo", "text"] && fieldCard[0].imageNodes == [7] && fieldCard[1].text == "알림 머리\n상품 이름\n이름표 1  값 1\n이름표 2  값 2\n본문", "fields read as label and value on one line")
        ParserTests.check(messageJSON(business[2], imageIds: [], itemId: "item-4")["buttons"] as? Bool == true
                          && messageJSON(business[0], imageIds: [], itemId: nil)["buttons"] as? Bool == false, "buttons go out as a flag")
        let linkCard = RoomRow(cells: [n("AXButton", 168, 1100, 212, 361, pressable: true), n("AXButton", 168, 1100, 212, 329, pressable: true),
                                       n("AXTextArea", 179, 1300, 190, 15, value: "카드 제목"), n("AXButton", 169, 1340, 210, 38, pressable: true)])
        ParserTests.check(parseRoom([linkCard], window: window).isEmpty, "a link card whose two buttons differ is still skipped")

        // An item alert: a title, fields and a small badge image with a description, which is not a photo.
        let alert = RoomRow(cells: [n("AXButton", 14, 4500, 36, 36, description: true), n("AXStaticText", 280, 4700, 48, 16, value: "오후 2:12"),
                                    n("AXStaticText", 60, 4500, 58, 18, value: "합성 채널"), n("AXStaticText", 68, 4522, 192, 17, value: "알림 제목"),
                                    n("AXTextArea", 66, 4545, 200, 60, value: "항목 내용"), n("AXStaticText", 68, 4610, 192, 17, value: "아래 안내"),
                                    n("AXImage", 230, 4500, 34, 34, description: true)])
        let alertParsed = parseRoom([alert], window: window)
        ParserTests.check(alertParsed.map(\.kind) == ["text"] && alertParsed[0].text == "알림 제목\n항목 내용" && alertParsed[0].sender == "합성 채널", "an item alert is its title and fields, without the badge or footer")

        // A carousel: cards side by side in a scroll area, read as nested parts. Only a card wholly inside the window
        // can be captured.
        var strip: [RoomNode] = [n("AXButton", 14, 5000, 36, 36, description: true), n("AXStaticText", 60, 5000, 83, 18, value: "(광고) 합성 채널"),
                                 n("AXStaticText", 280, 5500, 54, 16, value: "오후 2:20"), n("AXScrollArea", 0, 5020, 380, 495),
                                 n("AXButton", 330, 5250, 37, 40, pressable: true), n("AXStaticText", 60, 5520, 113, 16, value: "아래 안내")]
        for (i, x) in [CGFloat(58), 280].enumerated() {
            strip += [n("AXButton", x, 5020, 212, 497, pressable: true, nested: true), n("AXButton", x, 5020, 212, 497, pressable: true, nested: true),
                      n("AXButton", x, 5020, 212, 282, pressable: true, nested: true), n("AXImage", x, 5020, 212, 282, nested: true),
                      n("AXButton", x, 5302, 212, 42, pressable: true, nested: true), n("AXStaticText", x + 10, 5312, 192, 18, value: "카드 \(i + 1) 제목", nested: true),
                      n("AXTextArea", x + 11, 5340, 190, 100, value: "카드 \(i + 1) 설명", nested: true), n("AXButton", x + 1, 5450, 210, 34, pressable: true, nested: true),
                      n("AXStaticText", x + 11, 5490, 190, 17, value: "카드 \(i + 1) 끝", nested: true)]
        }
        let carousel = parseRoom([RoomRow(cells: strip)], window: window)
        ParserTests.check(carousel.map(\.kind) == ["photo", "text", "text"], "a carousel is its cards; only the card in view brings its image")
        ParserTests.check(carousel[0].imageNodes == [9] && carousel[1].text == "카드 1 제목\n카드 1 설명\n카드 1 끝" && carousel[1].imageNodes == [13] && carousel[1].buttons, "a card is its title, text and buttons")
        ParserTests.check(carousel[2].text == "카드 2 제목\n카드 2 설명\n카드 2 끝" && carousel.allSatisfy { $0.sender == "(광고) 합성 채널" && $0.time == "오후 2:20" }, "every card keeps the channel and time")
        // The host reads only a carousel's first card; that alone is a photo and a text with buttons.
        let firstCard = parseRoom([RoomRow(cells: Array(strip.prefix(15)))], window: window)
        ParserTests.check(firstCard.map(\.kind) == ["photo", "text"] && firstCard[1].buttons, "a carousel read to its first card shows that card")
        let unread = parseRoom([RoomRow(cells: Array(strip.prefix(6)))], window: window)
        ParserTests.check(unread.map(\.kind) == ["unknown"] && unread[0].sender == "(광고) 합성 채널", "a carousel not read yet is shown as one to see in KakaoTalk")

        // After a scroll KakaoTalk can still show the old position (2026-11-18: a card photo showed the input bar), so a
        // capture after a scroll is taken again until two in a row agree.
        var shots = [1, 2, 2, 3].makeIterator()
        var waits = 0
        ParserTests.check(try settledCapture(attempts: 4, take: { shots.next()! }, same: ==, wait: { waits += 1 }) == 2 && waits == 2, "a capture is kept once two in a row agree")
        var moving = [1, 2, 3, 4, 5].makeIterator()
        ParserTests.check(try settledCapture(attempts: 4, take: { moving.next()! }, same: ==, wait: {}) == 4, "a capture that never settles is the last of the tries")
        ParserTests.check(similarShots([10, 20, 30], [12, 18, 30]) && !similarShots([10, 20, 30], [10, 60, 30]) && !similarShots([1], [1, 2]), "shots agree when every sample is close")

        // Opening a room: windows on other desktops can show up beside the new one (2026-11-18: three channel rooms
        // stopped with ROOM_AMBIGUOUS and stayed open). The new window is the one with the room's name.
        ParserTests.check(openedWindow(added: ["방"], named: { $0 == "방" }) == .found("방"), "one new window is the room")
        ParserTests.check(openedWindow(added: ["다른 데스크탑 1", "방", "다른 데스크탑 2"], named: { $0 == "방" }) == .found("방"), "of several new windows the named one is the room")
        ParserTests.check(openedWindow(added: ["제목 없음", "또 제목 없음"], named: { _ in false }) == .wait, "new windows still without a name are waited for")
        ParserTests.check(openedWindow(added: [String](), named: { _ in true }) == .wait, "no new window yet is waited for")
        ParserTests.check(openedWindow(added: ["방", "방"], named: { $0 == "방" }) == .ambiguous, "two new windows with the room's name are refused")

        // KakaoTalk 26.10 (measured 2026-11-26): messages are a text area without a bubble image, others' starting 60pt
        // from the window's left edge; a date divider is a button that names the date in its description.
        let date26 = RoomRow(cells: [n("AXButton", 103, 7000, 174, 28, label: "2026년 11월 25일 수요일")])
        let first26 = RoomRow(cells: [n("AXButton", 10, 7040, 36, 36, description: true), n("AXStaticText", 55, 7039, 21, 18, value: "합성"),
                                      n("AXTextArea", 60, 7074, 55, 14, value: "첫 글")])
        let next26 = RoomRow(cells: [n("AXTextArea", 60, 7108, 70, 16, value: "이어서")])
        let long26 = RoomRow(cells: [n("AXTextArea", 60, 7140, 260, 16, value: "가운데까지 오는 긴 글")])
        let mine26 = RoomRow(cells: [n("AXTextArea", 314, 7180, 48, 16, value: "내 글"), n("AXStaticText", 255, 7174, 50, 30, value: "오후 4:00")])
        let notice26 = RoomRow(cells: [n("AXTextArea", 124, 7220, 132, 15, value: "합성님이 나갔습니다.")])
        let read26 = parseRoom([date26, first26, next26, long26, mine26, notice26], window: window)
        ParserTests.check(read26.map(\.kind) == ["date", "text", "text", "text", "text", "system"], "26.10 rows: a date, messages without bubbles, a centred notice")
        ParserTests.check(read26[0].text == "2026년 11월 25일 수요일" && read26[0].imageNodes.isEmpty, "the date comes from the divider's description, with nothing to capture")
        ParserTests.check(read26[2].sender == "합성" && read26[3].sender == "합성" && read26[4].mine, "a message in the others' column stays theirs, however wide")
        let undated = parseRoom([RoomRow(cells: [n("AXButton", 100, 60, 175, 28)])], window: window)
        ParserTests.check(undated.first?.kind == "date" && undated.first?.text == nil, "a divider without a description is still read from a capture")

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
        // A window not drawn on any screen captures as clear pixels (2026-11-27); a white card or a mostly clear one with
        // something drawn is still a picture.
        func picture(_ fill: CGColor?, mark: CGRect? = nil) -> CGImage {
            let context = CGContext(data: nil, width: 100, height: 50, bitsPerComponent: 8, bytesPerRow: 400, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            if let fill { context.setFillColor(fill); context.fill(CGRect(x: 0, y: 0, width: 100, height: 50)) }
            if let mark { context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1)); context.fill(mark) }
            return context.makeImage()!
        }
        check(looksEmpty(picture(nil)), "a clear capture is empty")
        check(!looksEmpty(picture(CGColor(red: 1, green: 1, blue: 1, alpha: 1))), "a white card is a picture")
        check(!looksEmpty(picture(nil, mark: CGRect(x: 0, y: 0, width: 40, height: 50))), "a partly drawn capture is a picture")
        // A channel room's bar across the top of the messages (measured 2026-11-27: two buttons 181×42 from 1 pt above).
        let area = CGRect(x: 0, y: 88, width: 380, height: 876)
        let clear = uncoveredViewport(area, covers: [CGRect(x: 10, y: 87, width: 181, height: 42), CGRect(x: 189, y: 87, width: 181, height: 42),
                                                     CGRect(x: 56, y: 95, width: 26, height: 26), CGRect(x: 14, y: 973, width: 367, height: 19), CGRect(x: 14, y: 38, width: 40, height: 40)])
        check(clear == CGRect(x: 0, y: 129, width: 380, height: 835), "the bar's strip is not part of what can be captured")
        check(uncoveredViewport(area, covers: [CGRect(x: 0, y: 900, width: 380, height: 64)]) == CGRect(x: 0, y: 88, width: 380, height: 812), "a bar on the bottom edge too")
        check(uncoveredViewport(area, covers: [CGRect(x: 0, y: 400, width: 380, height: 40), CGRect(x: 0, y: 88, width: 380, height: 876)]) == area, "a part inside, or the whole area, is not a bar")
        check(mayMoveFocusToList(focusedRole: "AXTextField", inListWindow: true, kakaoFrontmost: false), "focus leaves the list's search field while the user is elsewhere")
        check(!mayMoveFocusToList(focusedRole: "AXTextField", inListWindow: true, kakaoFrontmost: true), "not while the user is in KakaoTalk")
        check(!mayMoveFocusToList(focusedRole: "AXTextArea", inListWindow: false, kakaoFrontmost: false), "a room window's input keeps its focus")
        check(!mayMoveFocusToList(focusedRole: nil, inListWindow: true, kakaoFrontmost: false), "no focus, no move")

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
