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

// KakaoTalk's list window shows one of three panes, picked with the side bar's buttons (identifiers friends,
// chatrooms, more). The buttons look the same whichever pane shows, so the pane is told by its contents: the chats pane
// has the 채팅 and 오픈채팅 buttons, the others a heading of their own (measured 2026-11-04). Only the chats pane has the
// chat list, and KakaoTalk opens on the friends pane, so reads switch to the chats pane first (spec 7.16).
enum KakaoPane: String {
    case friends, chatrooms, more, unknown
}

// The chats pane's two shapes: the list split from open chats, with 채팅 and 오픈채팅 buttons, or one list with a 채팅
// text over it when the user keeps open chats in it (KakaoTalk setting; measured 2026-11-04, spec 7.17).
enum ChatLists: String {
    case split, single
}

// One element straight under the list window: its role, identifier, description (or title) and, for text, its value.
// Only compared with KakaoTalk's own words; nothing here leaves the host.
struct PaneItem {
    let role: String
    let identifier: String
    let label: String
    let value: String
}

// The pane showing, or unknown when the side bar is not exactly one of each button (a locked or logged-out KakaoTalk)
// or when not exactly one pane's marks are there.
func kakaoPane(_ items: [PaneItem]) -> KakaoPane {
    let buttons = items.filter { $0.role == kAXButtonRole }
    for pane in [KakaoPane.friends, .chatrooms, .more] where buttons.filter({ $0.identifier == pane.rawValue }).count != 1 { return .unknown }
    let heading = { (value: String) in items.filter { $0.role == kAXStaticTextRole && $0.value == value }.count }
    let marks: [(KakaoPane, Bool)] = [(.chatrooms, chatLists(items) != nil), (.friends, heading("친구") == 1), (.more, heading("더보기") == 1)]
    let shown = marks.filter(\.1)
    return shown.count == 1 ? shown[0].0 : .unknown
}

// The chats pane's shape, or nil when the items are not exactly one of the two.
func chatLists(_ items: [PaneItem]) -> ChatLists? {
    let named = { (label: String) in items.filter { $0.role == kAXButtonRole && $0.identifier.isEmpty && $0.label == label }.count }
    let heading = items.filter { $0.role == kAXStaticTextRole && $0.value == "채팅" }.count
    if named("채팅") == 1, named("오픈채팅") == 1, heading == 0 { return .split }
    if heading == 1, named("채팅") == 0, named("오픈채팅") == 0 { return .single }
    return nil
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
    // The user's pane from before Sidechat first switched to the chats pane; nil while Sidechat has not switched it.
    private var originalPane: KakaoPane?
    private let look: () throws -> (look: ListLook, rows: Int)?
    private let press: (ChatTab) throws -> Void
    private let userInKakao: () -> Bool
    private let settle: TimeInterval
    private let pane: () throws -> KakaoPane
    private let lists: () throws -> ChatLists?
    private let pressPane: (KakaoPane) throws -> Void
    private let paneSettle: TimeInterval

    init(look: @escaping () throws -> (look: ListLook, rows: Int)?, press: @escaping (ChatTab) throws -> Void,
         userInKakao: @escaping () -> Bool, settle: TimeInterval = 0.8,
         pane: @escaping () throws -> KakaoPane, lists: @escaping () throws -> ChatLists?,
         pressPane: @escaping (KakaoPane) throws -> Void, paneSettle: TimeInterval = 1.5) {
        self.look = look; self.press = press; self.userInKakao = userInKakao; self.settle = settle
        self.pane = pane; self.lists = lists; self.pressPane = pressPane; self.paneSettle = paneSettle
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
        // One list holds both, so it is neither (spec 7.17).
        guard (try? lists()) == .split else { return .some(nil) }
        return .some((try? look()).flatMap { $0.map { tab(for: $0.look) } } ?? nil)
    }

    // The chats pane's shape right now, for getChatLists; nil off the chats pane or when it cannot be told.
    func listsNow() throws -> ChatLists? {
        lock.lock(); defer { lock.unlock() }
        return try lists()
    }

    // The panel picked `tab`, or let go with nil. `prepare` puts the list back at its top before any switch.
    func select(_ tab: ChatTab?, prepare: () -> Void) throws -> ChatTab? {
        lock.lock(); defer { lock.unlock() }
        if let tab {
            wanted = tab
            // A pane that cannot be switched yet is not the panel's error: its reads say why.
            try? showChatsPane()
            try switchToWanted(prepare: prepare)
        } else {
            try putBack(prepare: prepare)
        }
        guard try lists() == .split else { return nil }
        return try look().flatMap { self.tab(for: $0.look) }
    }

    // Before every list read, so the panel reads its own list once the user has left KakaoTalk. The chats pane comes
    // first, whether or not a panel picked a list.
    func showWanted(prepare: () -> Void) throws {
        lock.lock(); defer { lock.unlock() }
        try showChatsPane()
        // List buttons that cannot be pressed leave the list showing; reads say which one it is.
        do { try switchToWanted(prepare: prepare) } catch let error as HostError where error.code == HostError.list.code {}
    }

    // From the friends or more pane to the chats pane. The press's own result is not trusted: a busy KakaoTalk reports
    // a failed press that still switched (measured 2026-11-04), so the pane is watched instead.
    private func showChatsPane() throws {
        let before = try pane()
        guard before == .friends || before == .more else { return }
        guard !userInKakao() else { throw HostError.otherPane }
        try pressPane(.chatrooms)
        let deadline = Date().addingTimeInterval(paneSettle)
        while try pane() != .chatrooms {
            guard Date() < deadline else { throw HostError.otherPane }
            Thread.sleep(forTimeInterval: 0.03)
        }
        if originalPane == nil { originalPane = before }
    }

    private func switchToWanted(prepare: () -> Void) throws {
        guard let wanted, !userInKakao(), try lists() == .split, let now = try look() else { return }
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

    // Only the list and pane Sidechat chose are switched back, the list first; ones the user picked themselves stay.
    private func putBack(prepare: () -> Void) throws {
        defer { wanted = nil; chosen = nil; original = nil; originalPane = nil }
        if let original, let chosen, original != chosen, !userInKakao(), try lists() == .split, let now = try look(), tab(for: now.look) == chosen {
            prepare()
            try press(original)
        }
        guard let originalPane, !userInKakao(), try pane() == .chatrooms else { return }
        prepare()
        try pressPane(originalPane)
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

    static func paneNow() throws -> KakaoPane { try currentPane() }
    static func chatListsNow() throws -> ChatLists? { try shownLists() }

    private static func shownLists() throws -> ChatLists? {
        let items = try paneItems()
        return kakaoPane(items) == .chatrooms ? chatLists(items) : nil
    }

    private static func currentPane() throws -> KakaoPane { kakaoPane(try paneItems()) }

    private static func paneItems() throws -> [PaneItem] {
        KakaoApp.children(try listWindow()).map { child in
            let role = KakaoApp.role(child)
            let description = KakaoApp.string(child, kAXDescriptionAttribute) ?? ""
            return PaneItem(role: role, identifier: KakaoApp.string(child, kAXIdentifierAttribute) ?? "",
                            label: description.isEmpty ? KakaoApp.string(child, kAXTitleAttribute) ?? "" : description,
                            value: role == kAXStaticTextRole ? KakaoApp.string(child, kAXValueAttribute) ?? "" : "")
        }
    }

    // The side bar button for a pane, pressed only when there is exactly one. Its result code is not checked (see
    // showChatsPane); a press that brought KakaoTalk forward stops here.
    private static func pressPaneButton(_ pane: KakaoPane) throws {
        let buttons = KakaoApp.children(try listWindow()).filter {
            KakaoApp.role($0) == kAXButtonRole && KakaoApp.string($0, kAXIdentifierAttribute) == pane.rawValue
        }
        guard pane != .unknown, buttons.count == 1 else { throw HostError.list }
        try FocusGuard(kakaoInFront: { KakaoApp.isFrontmost }).run {
            _ = AXUIElementPerformAction(buttons[0], kAXPressAction as CFString)
        }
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
        ChatTabs(look: { try currentLook() }, press: { try pressButton($0) }, userInKakao: { KakaoApp.isFrontmost },
                 pane: { try currentPane() }, lists: { try shownLists() },
                 pressPane: { try pressPaneButton($0) })
    }
}
