import Foundation
import AppKit
import ApplicationServices

// Reads KakaoTalk's whole chat list by moving its scroll bar (spec 7.12). Rows below the screen cost 70–150 ms each to
// read directly but almost nothing once scrolled into view. The list goes back to its top before anything reads the
// top again and on every exit, and it is left alone while the user is working in KakaoTalk.

struct ListedRow {
    let row: Int
    let chat: Chat?
}

func listScrollValue(toRow row: Int, rowCount: Int, contentHeight: CGFloat, viewportHeight: CGFloat) -> Double {
    guard rowCount > 0, contentHeight > viewportHeight else { return 0 }
    let top = CGFloat(row) / CGFloat(rowCount) * contentHeight
    return Double(min(max(top / (contentHeight - viewportHeight), 0), 1))
}

// Gathers rows offset..<offset+limit from the screens `show` brings up, stopping early when `mayContinue` turns false.
// A row that could not be parsed still counts as read, so one odd row cannot stall the sync.
func collectPage(offset: Int, limit: Int, rowCount: Int, mayContinue: () -> Bool = { true },
                 show: (Int) throws -> [ListedRow]) throws -> (chats: [Chat], nextRow: Int) {
    let end = min(offset + limit, rowCount)
    var nextRow = offset
    var chats: [Chat] = []
    while nextRow < end && mayContinue() {
        let wanted = try show(nextRow).filter { (nextRow..<end).contains($0.row) }
        guard let last = wanted.last else { throw HostError.list }
        chats += wanted.compactMap(\.chat)
        nextRow = last.row + 1
    }
    return (chats, nextRow)
}

// Where to look for a room, in order: its last known row, the top (a new message moves it there), then the screens
// around that row (rooms moving to the top push the others down).
func roomSearchRows(wanted: Int, screen: Int, rowCount: Int) -> [Int] {
    var rows: [Int] = []
    for row in [wanted, 0, wanted + screen, wanted + 2 * screen, wanted - screen] where (0..<rowCount).contains(row) && !rows.contains(row) {
        rows.append(row)
    }
    return rows
}

final class ChatListWalker: @unchecked Sendable {
    private let lock = NSLock()
    let tabs: ChatTabs
    init(tabs: ChatTabs = .live()) { self.tabs = tabs }
    private var scrolled = false
    private func noteScrolled(_ value: Bool) { lock.lock(); scrolled = value; lock.unlock() }
    private var isScrolled: Bool { lock.lock(); defer { lock.unlock() }; return scrolled }

    private func scroll(_ list: (table: AXUIElement, mode: VisibleListMode), toRow row: Int, rowCount: Int) throws {
        guard let parent = KakaoApp.copy(list.table, kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID(),
              let bar = KakaoApp.copy(parent as! AXUIElement, kAXVerticalScrollBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID(),
              let content = KakaoApp.frame(list.table), let viewport = KakaoApp.frame(parent as! AXUIElement) else { throw HostError.list }
        let value = listScrollValue(toRow: row, rowCount: rowCount, contentHeight: content.height, viewportHeight: viewport.height)
        guard AXUIElementSetAttributeValue(bar as! AXUIElement, kAXValueAttribute as CFString, value as CFNumber) == .success else { throw HostError.list }
        noteScrolled(true)
    }

    // KakaoTalk moves the list before the scroll call returns, so the row is normally there on the first read.
    private func show(row: Int, list: (table: AXUIElement, mode: VisibleListMode), rowCount: Int, onScreen: ClosedRange<Int>?,
                      sessionID: String) throws -> (snapshot: ChatSnapshot, rows: [Int: AXUIElement]) {
        if onScreen?.contains(row) != true { try scroll(list, toRow: row, rowCount: rowCount) }
        for attempt in 0..<5 {
            let shown = try KakaoVisibleReader().read(list, sessionID: sessionID)
            if shown.rows[row] != nil { return shown }
            if attempt < 4 { Thread.sleep(forTimeInterval: 0.02) }
        }
        throw HostError.axTimeout
    }

    // What a live read shows: the top of the list, unless the user has scrolled it themselves.
    func top(sessionID: String) throws -> ChatSnapshot {
        try tabs.showWanted(prepare: putBack)
        if isScrolled { putBack() }
        return marked(try KakaoVisibleReader().snapshot(sessionID: sessionID))
    }

    // The panel's pick of KakaoTalk's two lists; nil lets go and puts the user's own list back (spec 7.15).
    func selectTab(_ tab: ChatTab?) throws -> ChatTab? {
        let shown = try tabs.select(tab, prepare: putBack)
        if tab == nil { putBack() }
        return shown
    }

    private func marked(_ snapshot: ChatSnapshot) -> ChatSnapshot {
        var snapshot = snapshot
        snapshot.tab = tabs.reported
        return snapshot
    }

    func page(offset: Int, limit: Int, sessionID: String) throws -> ChatSnapshot {
        try tabs.showWanted(prepare: putBack)
        let reader = KakaoVisibleReader()
        let list = try reader.locateList()
        let rowCount = try reader.rowCount(list.table)
        var onScreen = try reader.visibleRange(list.table)
        let page = try collectPage(offset: offset, limit: limit, rowCount: rowCount, mayContinue: { !KakaoApp.isFrontmost }) { row in
            let shown = try show(row: row, list: list, rowCount: rowCount, onScreen: onScreen, sessionID: sessionID)
            let numbers = shown.rows.keys.sorted()
            onScreen = numbers.first.flatMap { first in numbers.last.map { first...$0 } }
            let chats = Dictionary(shown.snapshot.chats.map { ($0.row, $0) }, uniquingKeysWith: { first, _ in first })
            return numbers.map { ListedRow(row: $0, chat: chats[$0]) }
        }
        if page.nextRow == offset && offset < rowCount {
            // Nothing was read: show the top instead, and let the next page start from the same row.
            var shown = try top(sessionID: sessionID)
            shown.nextRow = offset
            return shown
        }
        return marked(ChatSnapshot(source: "kakao-visible", chats: page.chats, observedAt: ISO8601DateFormatter().string(from: Date()),
                                   firstRow: offset, rowCount: rowCount, nextRow: page.nextRow))
    }

    // Brings a room's row on screen and returns it. The list is not put back here: the row must stay on screen
    // until the caller has opened it.
    func reveal(chatId: String, title: String, preview: String?, time: String?, sessionID: String) throws -> AXUIElement {
        guard let wanted = Int(chatId.split(separator: "-").last ?? "") else { throw HostError.roomChanged }
        try tabs.showWanted(prepare: putBack)
        let reader = KakaoVisibleReader()
        let list = try reader.locateList()
        let rowCount = try reader.rowCount(list.table)
        var onScreen = try reader.visibleRange(list.table)
        var sameName = Set<Int>()
        for row in roomSearchRows(wanted: wanted, screen: onScreen?.count ?? 1, rowCount: rowCount) {
            let shown = try show(row: row, list: list, rowCount: rowCount, onScreen: onScreen, sessionID: sessionID)
            onScreen = nil
            let found = try roomRows(title: title, preview: preview, time: time, in: shown.snapshot.chats)
            if let exact = found.exact, let element = shown.rows[exact.row] { return element }
            sameName.formUnion(found.named.map(\.row))
        }
        guard sameName.count <= 1 else { throw HostError.roomAmbiguous }
        guard let row = sameName.first,
              let element = try show(row: row, list: list, rowCount: rowCount, onScreen: nil, sessionID: sessionID).rows[row] else { throw HostError.roomChanged }
        return element
    }

    func putBack() {
        guard isScrolled, let list = try? KakaoVisibleReader().locateList(),
              let parent = KakaoApp.copy(list.table, kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID(),
              let bar = KakaoApp.copy(parent as! AXUIElement, kAXVerticalScrollBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID() else { return }
        guard AXUIElementSetAttributeValue(bar as! AXUIElement, kAXValueAttribute as CFString, 0.0 as CFNumber) == .success else { return }
        noteScrolled(false)
        for _ in 0..<30 {
            Thread.sleep(forTimeInterval: 0.01)
            if let range = try? KakaoVisibleReader().visibleRange(list.table), range.lowerBound == 0 { return }
        }
    }
}
