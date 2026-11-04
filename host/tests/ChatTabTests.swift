import Foundation

enum ChatTabTests {
    static func check(_ condition: Bool, _ name: String) { ParserTests.check(condition, name) }

    // A KakaoTalk with three panes and, on the chats pane, two lists. The chats list sits lower under a folder bar;
    // pressing a button shows its list. A pane press can take a few reads to show, or never show.
    final class FakeKakao {
        var shown: ChatTab = .chats
        var pane: KakaoPane = .chatrooms
        var lists: ChatLists = .split
        var pressFails = false
        var paneLag = 0
        var paneStuck = false
        private var pendingPane: KakaoPane?
        var front = false
        var presses: [ChatTab] = []
        var panePresses: [KakaoPane] = []
        var log: [String] = []
        var layouts: [ChatTab: ListLook] = [.chats: ListLook(top: 95, areas: 2), .openChats: ListLook(top: 55, areas: 1)]
        var rows: [ChatTab: Int] = [.chats: 1978, .openChats: 50]
        func readPane() -> KakaoPane {
            if let pending = pendingPane {
                if paneLag > 0 { paneLag -= 1 } else { pane = pending; pendingPane = nil }
            }
            return pane
        }
        lazy var tabs = ChatTabs(look: { () -> (look: ListLook, rows: Int)? in self.pane == .chatrooms ? (self.layouts[self.shown]!, self.rows[self.shown]!) : nil },
                                 press: { self.presses.append($0); self.log.append($0.rawValue); if self.pressFails { throw HostError.list }; self.shown = $0 },
                                 userInKakao: { self.front }, settle: 0.01,
                                 pane: { self.readPane() }, lists: { self.pane == .chatrooms ? self.lists : nil },
                                 pressPane: { self.panePresses.append($0); self.log.append($0.rawValue); if self.paneStuck { return }; if self.paneLag == 0 { self.pane = $0 } else { self.pendingPane = $0 } },
                                 paneSettle: 0.2)
    }

    static func code(_ body: () throws -> Void) -> String? {
        do { try body(); return nil } catch let error as HostError { return error.code } catch { return "other" }
    }

    static func run() throws {
        let kakao = FakeKakao()
        check(kakao.tabs.reported == nil, "a panel that never picked a list gets no tab in its reads")
        try kakao.tabs.showWanted {}
        check(kakao.presses.isEmpty, "nothing is pressed until the panel picks a list")
        var putBack = 0
        check(try kakao.tabs.select(.openChats) { putBack += 1 } == .openChats && kakao.presses == [.openChats], "picking open chats switches KakaoTalk")
        check(putBack == 1, "the list goes back to its top before the switch")
        check(kakao.tabs.reported == .some(.openChats), "reads then say which list they show")
        check(try kakao.tabs.select(.openChats) {} == .openChats && kakao.presses.count == 1, "the list showing is not pressed again")

        kakao.front = true
        kakao.shown = .chats
        try kakao.tabs.showWanted {}
        check(kakao.presses.count == 1, "while the user is in KakaoTalk their list is left alone")
        check(kakao.tabs.reported == .some(.chats), "and reads say it shows the other list, told by its layout")
        kakao.front = false
        try kakao.tabs.showWanted {}
        check(kakao.presses == [.openChats, .openChats], "once they leave, the panel's list comes back")

        check(try kakao.tabs.select(nil) {} == .chats && kakao.presses.last == .chats, "letting go puts the user's own list back")
        check(kakao.tabs.reported == nil, "after letting go reads carry no tab again")
        try kakao.tabs.showWanted {}
        check(kakao.presses.count == 3, "and nothing is switched any more")

        let changed = FakeKakao()
        _ = try changed.tabs.select(.openChats) {}
        changed.shown = .chats
        changed.front = true
        _ = try changed.tabs.select(nil) {}
        check(changed.presses == [.openChats], "a list the user picked in KakaoTalk is not changed when letting go")

        // A press that changes nothing means the list was already showing.
        let same = FakeKakao()
        check(try same.tabs.select(.chats) {} == .chats && same.presses == [.chats], "a panel on the user's own list learns it with one press")
        _ = try same.tabs.select(nil) {}
        check(same.presses == [.chats], "and has nothing to put back")

        let opened = FakeKakao()
        opened.shown = .openChats
        _ = try opened.tabs.select(.chats) {}
        check(opened.tabs.reported == .some(.chats), "a switch away from open chats is learned as well")
        _ = try opened.tabs.select(nil) {}
        check(opened.presses == [.chats, .openChats], "and the user's open chats come back")

        // Two lists with one layout cannot be told apart; the panel's list is pressed only when it is picked.
        let alike = FakeKakao()
        alike.layouts = [.chats: ListLook(top: 55, areas: 1), .openChats: ListLook(top: 55, areas: 1)]
        _ = try alike.tabs.select(.openChats) {}
        try alike.tabs.showWanted {}
        check(alike.presses == [.openChats] && alike.tabs.reported == .some(.openChats), "alike lists rely on the last press")

        let unreadable = ChatTabs(look: { nil }, press: { _ in }, userInKakao: { false }, settle: 0.01, pane: { .chatrooms }, lists: { .split }, pressPane: { _ in })
        check(try unreadable.select(.openChats) {} == nil, "a list that cannot be read is never pressed")
        try runPanes()
    }

    // KakaoTalk's friends and more panes have no chat list; reads switch to the chats pane first (spec 7.16).
    static func runPanes() throws {
        let item = { (role: String, identifier: String, label: String, value: String) in PaneItem(role: role, identifier: identifier, label: label, value: value) }
        let sidebar = ["friends", "chatrooms", "more"].map { item("AXButton", $0, "", "") }
        let chatsMarks = [item("AXButton", "", "채팅", ""), item("AXButton", "", "오픈채팅", ""), item("AXScrollArea", "", "", "")]
        let friendsMark = item("AXStaticText", "", "", "친구")
        check(kakaoPane(sidebar + chatsMarks) == .chatrooms, "the chats pane is told by its 채팅 and 오픈채팅 buttons")
        check(kakaoPane(sidebar + [friendsMark, item("AXButton", "", "친구 추가", "")]) == .friends, "the friends pane by its 친구 heading")
        check(kakaoPane(sidebar + [item("AXStaticText", "", "", "더보기")]) == .more, "the more pane by its 더보기 heading")
        check(kakaoPane([friendsMark]) == .unknown, "without the side bar (locked, logged out) the pane is unknown")
        check(kakaoPane(sidebar + [sidebar[0], friendsMark]) == .unknown, "a doubled side bar button is unknown")
        check(kakaoPane(sidebar + chatsMarks + [friendsMark]) == .unknown, "two panes' marks at once are unknown")
        check(kakaoPane(sidebar + [item("AXStaticText", "", "", "쇼핑")]) == .unknown, "an unseen pane is unknown")
        check(kakaoPane(sidebar + [item("AXButton", "", "채팅", "")]) == .unknown, "half of the chats pane's buttons is unknown")

        let kakao = FakeKakao()
        kakao.pane = .friends
        try kakao.tabs.showWanted {}
        check(kakao.panePresses == [.chatrooms] && kakao.pane == .chatrooms, "a read on the friends pane switches KakaoTalk to the chats pane")
        check(kakao.presses.isEmpty, "without a picked list only the pane is switched")
        try kakao.tabs.showWanted {}
        check(kakao.panePresses.count == 1, "the chats pane is not pressed again")
        var putBack = 0
        _ = try kakao.tabs.select(nil) { putBack += 1 }
        check(kakao.panePresses == [.chatrooms, .friends] && kakao.pane == .friends, "letting go puts the friends pane back")
        check(putBack == 1, "the list goes back to its top before the pane changes")
        _ = try kakao.tabs.select(nil) {}
        check(kakao.panePresses.count == 2, "and only once")

        let busy = FakeKakao()
        busy.pane = .more
        busy.front = true
        check(code { try busy.tabs.showWanted {} } == "KAKAO_OTHER_PANE" && busy.panePresses.isEmpty, "while the user is in KakaoTalk its pane is left alone and the read says why")
        check(code { _ = try busy.tabs.select(.chats) {} } == nil && busy.panePresses.isEmpty, "picking a list then does not fail")
        busy.front = false
        try busy.tabs.showWanted {}
        check(busy.panePresses == [.chatrooms] && busy.presses == [.chats], "once the user leaves, the pane and then the list are switched")
        _ = try busy.tabs.select(nil) {}
        check(busy.log == ["chatrooms", "chats", "more"], "letting go puts the more pane back")

        let both = FakeKakao()
        both.pane = .friends
        _ = try both.tabs.select(.openChats) {}
        check(both.log == ["chatrooms", "openChats"], "a picked list is switched after the pane")
        _ = try both.tabs.select(nil) {}
        check(both.log == ["chatrooms", "openChats", "chats", "friends"], "letting go puts the list back before the pane")

        let moved = FakeKakao()
        moved.pane = .friends
        try moved.tabs.showWanted {}
        moved.pane = .more
        _ = try moved.tabs.select(nil) {}
        check(moved.panePresses == [.chatrooms], "a pane the user picked in KakaoTalk is not changed when letting go")

        let inKakao = FakeKakao()
        inKakao.pane = .friends
        try inKakao.tabs.showWanted {}
        inKakao.front = true
        _ = try inKakao.tabs.select(nil) {}
        check(inKakao.panePresses == [.chatrooms] && inKakao.pane == .chatrooms, "nothing is put back while the user is in KakaoTalk")

        let slow = FakeKakao()
        slow.pane = .friends
        slow.paneLag = 3
        try slow.tabs.showWanted {}
        check(slow.pane == .chatrooms && slow.panePresses.count == 1, "a pane that takes a few reads to change is waited for")

        let stuck = FakeKakao()
        stuck.pane = .friends
        stuck.paneStuck = true
        check(code { try stuck.tabs.showWanted {} } == "KAKAO_OTHER_PANE" && stuck.panePresses.count == 1, "a pane that never changes stops the read")
        _ = try stuck.tabs.select(nil) {}
        check(stuck.panePresses.count == 1, "and leaves nothing to put back")

        // Open chats not split out: one list, no list buttons to press (spec 7.17).
        let singleMarks = [item("AXStaticText", "", "", "채팅"), item("AXButton", "", "검색", ""), item("AXScrollArea", "", "", "")]
        check(chatLists(sidebar + chatsMarks) == .split && chatLists(sidebar + singleMarks) == .single, "the chats pane's two shapes are told apart")
        check(kakaoPane(sidebar + singleMarks) == .chatrooms, "one list is still the chats pane")
        check(chatLists(sidebar + [item("AXButton", "", "채팅", "")]) == nil && chatLists(sidebar + chatsMarks + [singleMarks[0]]) == nil, "half or mixed shapes are unknown")
        check(chatLists(sidebar + [friendsMark]) == nil, "the friends pane has no chat list shape")

        let one = FakeKakao()
        one.lists = .single
        check(try one.tabs.select(.openChats) {} == nil && one.presses.isEmpty, "with one list no list button is pressed")
        try one.tabs.showWanted {}
        check(one.presses.isEmpty && one.tabs.reported == .some(nil), "and reads carry no list")
        check(try one.tabs.listsNow() == .single, "the shape is told on request")
        _ = try one.tabs.select(nil) {}
        check(one.log.isEmpty, "and nothing is put back")

        let oneFromFriends = FakeKakao()
        oneFromFriends.lists = .single
        oneFromFriends.pane = .friends
        check(try oneFromFriends.tabs.listsNow() == nil, "off the chats pane the shape is unknown")
        _ = try oneFromFriends.tabs.select(.chats) {}
        try oneFromFriends.tabs.showWanted {}
        _ = try oneFromFriends.tabs.select(nil) {}
        check(oneFromFriends.log == ["chatrooms", "friends"], "one list from the friends pane: only the pane switches and comes back")

        let failing = FakeKakao()
        failing.pressFails = true
        check(code { _ = try failing.tabs.select(.openChats) {} } == "LIST_UNAVAILABLE", "a list button that cannot be pressed is reported when picking")
        check(code { try failing.tabs.showWanted {} } == nil && failing.presses.count == 2, "but reads go on with the list showing")

        let locked = FakeKakao()
        locked.pane = .unknown
        try locked.tabs.showWanted {}
        check(code { _ = try locked.tabs.select(.chats) {} } == nil && locked.panePresses.isEmpty && locked.presses.isEmpty,
              "an unknown screen (locked, logged out) is never pressed")
    }
}
