import Foundation
import ApplicationServices

enum RoomReadTests {
    static func check(_ condition: Bool, _ name: String) { ParserTests.check(condition, name) }

    static func run() throws {
        var point = CGPoint(x: 10, y: 20), size = CGSize(width: 30, height: 40)
        var missing = AXError.noValue
        let absent = AXValueCreate(.axError, &missing)!
        let full: [AnyObject] = ["AXTextArea" as NSString, AXValueCreate(.cgPoint, &point)!, AXValueCreate(.cgSize, &size)!, "설명" as NSString, "합성 본문" as NSString, [] as NSArray]
        let part = decodePart(full)
        check(part?.role == "AXTextArea" && part?.frame == CGRect(x: 10, y: 20, width: 30, height: 40), "one multi read gives role and frame")
        check(part?.description == "설명" && part?.value == "합성 본문" && part?.children.isEmpty == true, "one multi read gives description, value and children")
        let bare = decodePart(["AXImage" as NSString, absent, absent, absent, absent, absent])
        check(bare?.role == "AXImage" && bare?.frame == .zero && bare?.description == nil && bare?.value == nil, "missing attributes decode as empty")
        check(decodePart(["AXImage" as NSString]) == nil, "a short reply is refused")

        check(bottomRowRange(count: 100) == 70..<100, "the bottom read takes the last 30 rows")
        check(bottomRowRange(count: 12) == 0..<12, "a short room is read whole")
        check(olderRowRange(oldest: 70, count: 100) == 30..<73, "older reads 40 rows above the oldest delivered row plus 3 of overlap")
        check(olderRowRange(oldest: 10, count: 100) == 0..<13, "older stops at the first row")
        check(olderRowRange(oldest: nil, count: 100) == 0..<100, "an unknown oldest row reads every loaded row")
        var counts = [0, 3, 28, 28, 40].makeIterator()
        var reads = 0
        check(waitUntilSteady(attempts: 10, interval: 0) { reads += 1; return counts.next() ?? 0 } == 28 && reads == 4, "a new room waits until its row count holds")
        reads = 0
        check(waitUntilSteady(attempts: 5, interval: 0) { reads += 1; return reads } == 5 && reads == 5, "the wait gives up after its attempts")
        // Centring corrects from where the photo is now, so a table that changed height while scrolling still converges.
        check(abs(nextScrollValue(current: 1, elementMidY: 100, viewportMidY: 600, tableHeight: 3470, viewportHeight: 876) - (1 - 500.0 / 2594)) < 0.0001, "a photo above the middle scrolls up by its distance")
        check(abs(nextScrollValue(current: 0.5, elementMidY: 900, viewportMidY: 600, tableHeight: 3470, viewportHeight: 876) - (0.5 + 300.0 / 2594)) < 0.0001, "a photo below the middle scrolls down")
        check(nextScrollValue(current: 0.05, elementMidY: -5000, viewportMidY: 600, tableHeight: 3470, viewportHeight: 876) == 0, "the value stops at the top")
        check(nextScrollValue(current: 0.99, elementMidY: 9000, viewportMidY: 600, tableHeight: 3470, viewportHeight: 876) == 1, "the value stops at the bottom")
        check(needsOlderRows(oldest: 39) && needsOlderRows(oldest: nil) && !needsOlderRows(oldest: 40), "KakaoTalk is asked for older rows only when fewer than 40 are loaded above")
    }
}
