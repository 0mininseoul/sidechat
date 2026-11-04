import Foundation
import ApplicationServices

// KakaoTalk's list window shows one of two lists, 채팅 or 오픈채팅, picked with two buttons above it (spec 7.15). The
// buttons look the same whichever list shows, so the list showing is learned by pressing: pressing the list already
// showing changes nothing, and a real switch changes the list within about 0.2 s (measured 2026-11-04). Each list's
// layout is remembered from those presses (the chats list has a folder bar above it, so it sits lower), and that
// layout tells the lists apart afterwards. Sidechat switches only while the user is not in KakaoTalk, and puts the
// user's own list back when the panel lets go.
enum ChatTab: String, CaseIterable {
    case chats, openChats
    var label: String { self == .chats ? "채팅" : "오픈채팅" }
    var other: ChatTab { self == .chats ? .openChats : .chats }
}

// Where the list sits in its window and how many scroll areas the window has. Row counts change with every new room,
// so they only show that a press did something.
struct ListLook: Equatable {
    let top: Int
    let areas: Int
}

final class ChatTabs: @unchecked Sendable {
    private let lock = NSLock()
    // The panel's list; nil while no panel has picked one, and then nothing is ever switched.
    private var wanted: ChatTab?
    // The user's list from before Sidechat first switched, and the list Sidechat switched to last.
    private var original: ChatTab?
    private var chosen: ChatTab?
    private var looks: [ChatTab: ListLook] = [:]
    private let look: () throws -> (look: ListLook, rows: Int)?
    private let press: (ChatTab) throws -> Void
    private let userInKakao: () -> Bool
    private let settle: TimeInterval

    init(look: @escaping () throws -> (look: ListLook, rows: Int)?, press: @escaping (ChatTab) throws -> Void,
         userInKakao: @escaping () -> Bool, settle: TimeInterval = 0.8) {
        self.look = look; self.press = press; self.userInKakao = userInKakao; self.settle = settle
    }

    // The list a layout belongs to, from what the presses so far have shown; nil before any press.
    private func tab(for now: ListLook) -> ChatTab? {
        if let chats = looks[.chats], let open = looks[.openChats], chats != open {
            return now == chats ? .chats : now == open ? .openChats : nil
        }
        guard let chosen, let known = looks[chosen] else { return nil }
        return now == known ? chosen : chosen.other
    }

    // What a list read says it shows: nothing for a panel that never picked a list, otherwise the list showing
    // (nil inside when it cannot be told).
    var reported: ChatTab?? {
        lock.lock(); defer { lock.unlock() }
        guard wanted != nil else { return nil }
        return .some((try? look()).flatMap { $0.map { tab(for: $0.look) } } ?? nil)
    }

    // The panel picked `tab`, or let go with nil. `prepare` puts the list back at its top before any switch.
    func select(_ tab: ChatTab?, prepare: () -> Void) throws -> ChatTab? {
        lock.lock(); defer { lock.unlock() }
        if let tab {
            wanted = tab
            try switchToWanted(prepare: prepare)
        } else {
            try putBack(prepare: prepare)
        }
        return try look().flatMap { self.tab(for: $0.look) }
    }

    // Before every list read, so the panel reads its own list once the user has left KakaoTalk.
    func showWanted(prepare: () -> Void) throws {
        lock.lock(); defer { lock.unlock() }
        try switchToWanted(prepare: prepare)
    }

    private func switchToWanted(prepare: () -> Void) throws {
        guard let wanted, !userInKakao(), let now = try look() else { return }
        if chosen == wanted, tab(for: now.look) == wanted { return }
        prepare()
        try pressAndLearn(wanted)
    }

    // A press that changed the list means the other list was showing; one that changed nothing means `tab` already was.
    private func pressAndLearn(_ tab: ChatTab) throws {
        guard let before = try look() else { throw HostError.list }
        try press(tab)
        var after = before
        let deadline = Date().addingTimeInterval(settle)
        while Date() < deadline {
            if let now = try look(), now != before { after = now; break }
            Thread.sleep(forTimeInterval: 0.03)
        }
        if after != before {
            // The list may still be settling, so the layout is read once more.
            looks[tab.other] = before.look
            looks[tab] = (try look())?.look ?? after.look
            if original == nil { original = tab.other }
        } else {
            looks[tab] = before.look
            if original == nil { original = tab }
        }
        chosen = tab
    }

    // Only the list Sidechat chose is switched back; one the user picked themselves stays.
    private func putBack(prepare: () -> Void) throws {
        defer { wanted = nil; chosen = nil; original = nil }
        guard let original, let chosen, original != chosen, !userInKakao(), let now = try look(), tab(for: now.look) == chosen else { return }
        prepare()
        try press(original)
    }
}

extension ChatTabs {
    private static func listWindow() throws -> AXUIElement { try KakaoApp.listWindow(KakaoApp.element(try KakaoApp.locate())) }

    private static func currentLook() throws -> (look: ListLook, rows: Int)? {
        let window = try listWindow()
        let areas = KakaoApp.children(window).filter { KakaoApp.role($0) == kAXScrollAreaRole }
        let lists = areas.compactMap { area in KakaoApp.children(area).first { KakaoApp.role($0) == kAXTableRole }.map { (area, $0) } }
        guard lists.count == 1, let (area, table) = lists.first, let windowFrame = KakaoApp.frame(window), let frame = KakaoApp.frame(area) else { return nil }
        var rows: CFIndex = 0
        guard AXUIElementGetAttributeValueCount(table, kAXRowsAttribute as CFString, &rows) == .success else { return nil }
        return (ListLook(top: Int((frame.minY - windowFrame.minY).rounded()), areas: areas.count), rows)
    }

    // Exactly one button of each name straight under the list window, or nothing is pressed.
    private static func pressButton(_ tab: ChatTab) throws {
        // The side bar's buttons carry identifiers (friends, chatrooms, more); these two do not.
        let buttons = KakaoApp.children(try listWindow()).filter { child in
            guard KakaoApp.role(child) == kAXButtonRole, (KakaoApp.string(child, kAXIdentifierAttribute) ?? "").isEmpty else { return false }
            let description = KakaoApp.string(child, kAXDescriptionAttribute) ?? ""
            return ChatTab.allCases.contains { $0.label == (description.isEmpty ? KakaoApp.string(child, kAXTitleAttribute) ?? "" : description) }
        }
        let named = { (tab: ChatTab) in buttons.filter { (KakaoApp.string($0, kAXDescriptionAttribute) ?? KakaoApp.string($0, kAXTitleAttribute)) == tab.label } }
        guard ChatTab.allCases.allSatisfy({ named($0).count == 1 }), let target = named(tab).first else { throw HostError.list }
        // A press that brought KakaoTalk forward stops here.
        try FocusGuard(kakaoInFront: { KakaoApp.isFrontmost }).run {
            guard AXUIElementPerformAction(target, kAXPressAction as CFString) == .success else { throw HostError.list }
        }
    }

    static func live() -> ChatTabs {
        ChatTabs(look: { try currentLook() }, press: { try pressButton($0) }, userInKakao: { KakaoApp.isFrontmost })
    }
}
