import Foundation

enum ChatListTests {
    static func check(_ condition: Bool, _ name: String) { ParserTests.check(condition, name) }

    private static func rows(_ range: ClosedRange<Int>, odd: Set<Int> = []) -> [ListedRow] {
        range.map { ListedRow(row: $0, chat: odd.contains($0) ? nil : Chat(id: "visible-s-\($0)", title: "합성 \($0)", preview: nil, time: nil, unreadCount: 0, isSelf: false, row: $0)) }
    }

    static func run() throws {
        check(listScrollValue(toRow: 0, rowCount: 100, contentHeight: 7200, viewportHeight: 720) == 0, "the first row is the top of the bar")
        check(abs(listScrollValue(toRow: 50, rowCount: 100, contentHeight: 7200, viewportHeight: 720) - 3600.0 / 6480.0) < 0.0001, "a row maps to its share of the scrollable height")
        check(listScrollValue(toRow: 99, rowCount: 100, contentHeight: 7200, viewportHeight: 720) == 1, "rows past the last screen stop at the end of the bar")
        check(listScrollValue(toRow: 3, rowCount: 5, contentHeight: 360, viewportHeight: 720) == 0, "a list that fits on screen never scrolls")

        // 13 rows fit on a screen, as on the user's KakaoTalk window.
        var shows: [Int] = []
        let screen: (Int) throws -> [ListedRow] = { row in shows.append(row); return rows(row...(row + 12)) }
        let first = try collectPage(offset: 0, limit: 16, rowCount: 1975, show: screen)
        check(first.chats.map(\.row) == Array(0..<16), "the first page returns the first 16 rows")
        check(first.nextRow == 16, "the first page ends after row 15")
        check(shows == [0, 13], "16 rows take two screens")
        shows = []
        let later = try collectPage(offset: 36, limit: 20, rowCount: 1975, show: screen)
        check(later.chats.map(\.row) == Array(36..<56), "a later page returns exactly its 20 rows")
        check(shows == [36, 49], "20 rows take two screens")
        let lastPage = try collectPage(offset: 1970, limit: 20, rowCount: 1975) { row in rows(row...1974) }
        check(lastPage.chats.count == 5 && lastPage.nextRow == 1975, "the last page ends at the list's end")
        let odd = try collectPage(offset: 0, limit: 5, rowCount: 100) { _ in rows(0...4, odd: [2]) }
        check(odd.chats.map(\.row) == [0, 1, 3, 4] && odd.nextRow == 5, "an unreadable row is skipped without stalling")
        let offscreen = try collectPage(offset: 0, limit: 5, rowCount: 100) { row in rows(max(row - 1, 0)...(row + 1)) }
        check(offscreen.chats.map(\.row) == Array(0..<5), "rows above the wanted one are ignored")
        do { _ = try collectPage(offset: 5, limit: 5, rowCount: 100) { _ in rows(0...4) }; check(false, "a screen without the wanted rows fails") }
        catch let error as HostError { check(error.code == "LIST_UNAVAILABLE", "a screen without the wanted rows fails") }

        var allowed = 1
        let stopped = try collectPage(offset: 0, limit: 20, rowCount: 100, mayContinue: { defer { allowed -= 1 }; return allowed > 0 }) { row in rows(row...(row + 12)) }
        check(stopped.nextRow == 13 && stopped.chats.count == 13, "the page stops when the user comes to KakaoTalk")
        let refused = try collectPage(offset: 7, limit: 20, rowCount: 100, mayContinue: { false }) { _ in check(false, "nothing scrolls"); return [] }
        check(refused.nextRow == 7 && refused.chats.isEmpty, "nothing is read while the user is in KakaoTalk")

        check(roomSearchRows(wanted: 500, screen: 13, rowCount: 1975) == [500, 0, 513, 526, 487], "a room is looked for around its last row and at the top")
        check(roomSearchRows(wanted: 3, screen: 13, rowCount: 1975) == [3, 0, 16, 29], "rows above the list are skipped")
        check(roomSearchRows(wanted: 1974, screen: 13, rowCount: 1975) == [1974, 0, 1961], "rows below the list are skipped")
        check(roomSearchRows(wanted: 0, screen: 13, rowCount: 5) == [0], "a short list has one place to look")

        let page = ChatSnapshot(source: "kakao-visible", chats: (0..<20).map {
            Chat(id: "visible-s-\($0)", title: "합성", preview: String(repeating: "나", count: 4000), time: nil, unreadCount: 0, isSelf: false, row: 40 + $0)
        }, observedAt: "2026-10-31T00:00:00Z", firstRow: 40, rowCount: 1975, nextRow: 60)
        let data = boundedListResponse(id: "page", snapshot: page)["data"] as! [String: Any]
        let kept = (data["chats"] as! [[String: Any]]).count
        check(kept < 20, "an oversized page is shortened")
        check(data["nextRow"] as? Int == 40 + kept, "the next page starts with the first room that did not fit")
        check(data["rowCount"] as? Int == 1975 && data["firstRow"] as? Int == 40, "a shortened page keeps its place in the list")
    }
}
