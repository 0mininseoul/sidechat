import Foundation
import ApplicationServices

// Each accessibility call into a KakaoTalk room window costs about 5 ms however many attributes it asks for
// (measured 2026-10-30), so a message part is read with one multi-attribute call and a room read is bounded.
// Never ask for titles: a channel card's buttons take seconds to answer (measured 2026-11-07, spec 7.27).
let partAttributes = [kAXRoleAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXChildrenAttribute] as CFArray
let bottomRows = 30
let olderBatch = 40
let olderOverlap = 3

struct PartValues {
    let role: String
    let frame: CGRect
    let description: String?
    let value: String?
    let children: [AXUIElement]
}

// Decodes the reply to one partAttributes call. A missing attribute comes back as an AXValue error placeholder.
func decodePart(_ values: [AnyObject]) -> PartValues? {
    guard values.count == 6 else { return nil }
    func axValue<T>(_ object: AnyObject, _ type: AXValueType, _ empty: T) -> T {
        guard CFGetTypeID(object) == AXValueGetTypeID(), AXValueGetType(object as! AXValue) == type else { return empty }
        var result = empty
        return AXValueGetValue(object as! AXValue, type, &result) ? result : empty
    }
    let origin = axValue(values[1], .cgPoint, CGPoint.zero)
    let size = axValue(values[2], .cgSize, CGSize.zero)
    let children = (values[5] as? [AnyObject] ?? []).compactMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil }
    return PartValues(role: values[0] as? String ?? "", frame: CGRect(origin: origin, size: size),
                      description: values[3] as? String, value: values[4] as? String, children: children)
}

func bottomRowRange(count: Int) -> Range<Int> { max(0, count - bottomRows)..<count }

// Where the scroll bar has to sit for an element to end up in the middle of the viewport.
func centredScrollValue(element: CGRect, table: CGRect, viewport: CGRect) -> Double {
    let top = element.minY - table.minY - (viewport.height - element.height) / 2
    return Double(min(max(top / (table.height - viewport.height), 0), 1))
}

// KakaoTalk gives rows it has not drawn yet an estimated height, so one jump to a far element can land short or long
// and draw the rows on the way, which moves it (2026-11-06 user report). Each try centres the element where it is now,
// until it is wholly in view or the tries run out. `inView` is nil when the element has no frame.
func scrollUntilShown(tries: Int, inView: () -> Bool?, centre: () -> Bool, settle: () -> Void) -> (moved: Bool, shown: Bool) {
    var moved = false
    for _ in 0..<tries {
        guard let shown = inView() else { return (moved, false) }
        if shown { return (moved, true) }
        guard centre() else { return (moved, false) }
        moved = true
        settle()
    }
    return (moved, inView() == true)
}

// Rows for an 'older' read: the batch above the oldest row already delivered, plus a few delivered rows so the
// extension can line the two reads up. Without a known oldest row every loaded row is read.
func olderRowRange(oldest: Int?, count: Int) -> Range<Int> {
    guard let oldest else { return 0..<count }
    return max(0, oldest - olderBatch)..<min(count, oldest + olderOverlap)
}

func needsOlderRows(oldest: Int?) -> Bool { (oldest ?? 0) < olderBatch }

// A room window that just opened fills its message table over a few hundred milliseconds. Returns once two reads
// in a row agree on a non-zero count, or the last count after `attempts` reads.
func waitUntilSteady(attempts: Int, interval: TimeInterval, read: () -> Int) -> Int {
    var last = -1
    for attempt in 0..<attempts {
        let count = read()
        if count > 0 && count == last { return count }
        last = count
        if attempt < attempts - 1 { Thread.sleep(forTimeInterval: interval) }
    }
    return last
}
