import Foundation

enum ChatTabTests {
    static func check(_ condition: Bool, _ name: String) { ParserTests.check(condition, name) }

    // A KakaoTalk with two lists. The chats list sits lower under a folder bar; pressing a button shows its list.
    final class FakeKakao {
        var shown: ChatTab = .chats
        var front = false
        var presses: [ChatTab] = []
        var layouts: [ChatTab: ListLook] = [.chats: ListLook(top: 95, areas: 2), .openChats: ListLook(top: 55, areas: 1)]
        var rows: [ChatTab: Int] = [.chats: 1978, .openChats: 50]
        lazy var tabs = ChatTabs(look: { (self.layouts[self.shown]!, self.rows[self.shown]!) },
                                 press: { self.presses.append($0); self.shown = $0 }, userInKakao: { self.front }, settle: 0.01)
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

        let unreadable = ChatTabs(look: { nil }, press: { _ in }, userInKakao: { false }, settle: 0.01)
        check(try unreadable.select(.openChats) {} == nil, "a list that cannot be read is never pressed")
    }
}
