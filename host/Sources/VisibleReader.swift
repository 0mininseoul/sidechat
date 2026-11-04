import Foundation
import AppKit
import ApplicationServices

// All OS interaction in this file is read-only. There are no AX actions, attribute
// writes, activation calls, prompts, window changes, or conversation selection.
final class KakaoVisibleReader {
    private let started = DispatchTime.now().uptimeNanoseconds
    private var reads = 0
    private func budget() throws {
        reads += 1
        guard reads <= 1_200, DispatchTime.now().uptimeNanoseconds - started < 1_500_000_000 else { throw HostError.axTimeout }
    }
    private func copy(_ element: AXUIElement, _ attribute: String) throws -> CFTypeRef? {
        try budget()
        var result: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &result)
        if error == .noValue || error == .attributeUnsupported { return nil }
        guard error == .success else { throw HostError.structure }
        return result
    }
    private func string(_ element: AXUIElement, _ attribute: String) throws -> String {
        guard let value = try copy(element, attribute) else { return "" }
        guard let string = value as? String, string.utf8.count <= 32_768 else { throw HostError.structure }
        return string
    }
    private func element(_ value: CFTypeRef?) throws -> AXUIElement? {
        guard let value else { return nil }
        guard CFGetTypeID(value) == AXUIElementGetTypeID() else { throw HostError.structure }
        return (value as! AXUIElement)
    }
    private func elements(_ element: AXUIElement, _ attribute: String, limit: Int) throws -> [AXUIElement]? {
        guard let value = try copy(element, attribute) else { return nil }
        guard let array = value as? [AnyObject], array.count <= limit else { throw HostError.structure }
        return try array.map { item in
            guard CFGetTypeID(item) == AXUIElementGetTypeID() else { throw HostError.structure }
            return item as! AXUIElement
        }
    }
    func snapshot(sessionID: String) throws -> ChatSnapshot {
        try read(locateList(), sessionID: sessionID).snapshot
    }

    func rowCount(_ table: AXUIElement) throws -> Int {
        try budget()
        var count: CFIndex = 0
        guard AXUIElementGetAttributeValueCount(table, kAXRowsAttribute as CFString, &count) == .success else { throw HostError.list }
        return count
    }

    // The range of list rows on screen right now, without reading any of them.
    func visibleRange(_ table: AXUIElement) throws -> ClosedRange<Int>? {
        let visible = try requireVisibleRows(elements(table, "AXVisibleRows", limit: 50))
        guard let first = visible.first, let last = visible.last else { return nil }
        return try number(of: first)...number(of: last)
    }

    private func number(of row: AXUIElement) throws -> Int {
        guard let number = try copy(row, "AXIndex") as? Int, number >= 0 else { throw HostError.structure }
        return number
    }

    func locateList(shape: ((VisibleListNode) throws -> Void)? = nil) throws -> (table: AXUIElement, mode: VisibleListMode) {
        let application = try KakaoApp.locate()
        let app = KakaoApp.element(application)
        let window = try KakaoApp.listWindow(app)
        var tables: [[Int]: AXUIElement] = [:]
        var visited = 0
        func inspect(_ node: AXUIElement, path: [Int]) throws -> VisibleListNode {
            visited += 1
            guard visited <= 180, path.count <= 5 else { throw HostError.structure }
            let role = try string(node, kAXRoleAttribute)
            let identifier = try string(node, kAXIdentifierAttribute)
            let label = try string(node, kAXDescriptionAttribute)
            let title = try string(node, kAXTitleAttribute)
            // A text straight under the window may be the list's heading (spec 7.17); any other value is dropped here.
            let heading = role == "AXStaticText" && path.count == 1 ? (try? string(node, kAXValueAttribute)) ?? "" : ""
            if ["AXTable", "AXOutline", "AXList"].contains(role) {
                tables[path] = node
                // No table/list children are read during discovery, including
                // the separate folder list in the structural layout.
                return VisibleListNode(role: role, identifier: identifier, label: label, title: title)
            }
            var children: [VisibleListNode] = []
            if ["AXWindow", "AXGroup", "AXSplitGroup", "AXScrollArea", "AXTabGroup", "AXToolbar"].contains(role) {
                for (index, child) in (try elements(node, kAXChildrenAttribute, limit: 80) ?? []).enumerated() {
                    children.append(try inspect(child, path: path + [index]))
                }
            }
            return VisibleListNode(role: role, identifier: identifier, label: label, title: title,
                                   value: listHeadingWords.contains(heading) ? heading : "",
                                   minimized: path.isEmpty ? false : nil, children: children)
        }
        let node = try inspect(window, path: [])
        if let shape { try shape(node) }
        let selection = try discoverVisibleList(node)
        guard let table = tables[selection.path] else { throw HostError.list }
        return (table, selection.mode)
    }

    // Where the list check stops on KakaoTalk's window right now, for the diagnostics: ok, a fixed word, or nil when
    // the window cannot be read at all.
    static func shapeNow() -> String? {
        var found: String?
        do {
            _ = try KakaoVisibleReader().locateList { window in
                do { _ = try visibleListShape(window); found = "ok" } catch let problem as ListShapeProblem { found = problem.reason }
            }
        } catch let error as HostError where error.code == HostError.structure.code {
            return "structure"
        } catch {}
        return found
    }

    // Also returns the row elements on screen, keyed by their place in the list, for openRoom.
    func read(_ list: (table: AXUIElement, mode: VisibleListMode), sessionID: String) throws -> (snapshot: ChatSnapshot, rows: [Int: AXUIElement]) {
        let visible = try requireVisibleRows(elements(list.table, "AXVisibleRows", limit: 50))
        let numbers = try visible.map(number)
        func rowNode(_ element: AXUIElement, depth: Int, count: inout Int) throws -> ChatNode {
            count += 1
            guard count <= 40, depth <= 4 else { throw HostError.structure }
            let role = try string(element, kAXRoleAttribute)
            let policy = try rowReadPolicy(role: role, mode: list.mode)
            // Structural text/container nodes do not expose reliable semantic
            // metadata. Query only fields the selected parser actually uses.
            let identifier = policy.identifier ? try string(element, kAXIdentifierAttribute) : ""
            let label = policy.description ? try string(element, kAXDescriptionAttribute) : ""
            let raw = policy.value ? try copy(element, kAXValueAttribute) : nil
            let value: String?
            if raw == nil { value = nil }
            else if let string = raw as? String, string.utf8.count <= 32_768 { value = string }
            else { throw HostError.structure }
            var children: [ChatNode] = []
            for child in try elements(element, kAXChildrenAttribute, limit: 30) ?? [] {
                children.append(try rowNode(child, depth: depth + 1, count: &count))
            }
            return ChatNode(role: role, identifier: identifier, label: label, value: value, children: children)
        }
        var rows: [ChatNode] = []
        var readable: [Int] = []
        for (row, number) in zip(visible, numbers) {
            var count = 0
            // A row of an unknown shape is left out, like one the parser does not recognize.
            do { rows.append(try rowNode(row, depth: 0, count: &count)); readable.append(number) }
            catch let error as HostError where error.code == HostError.structure.code { continue }
        }
        guard visible.isEmpty || !rows.isEmpty else { throw HostError.structure }
        let chats = try parseRowsSkippingUnknown(rows, sessionID: sessionID, mode: list.mode, rowNumbers: readable)
        let snapshot = ChatSnapshot(source: "kakao-visible", chats: chats, observedAt: ISO8601DateFormatter().string(from: Date()),
                                    firstRow: numbers.first ?? 0, rowCount: try rowCount(list.table))
        return (snapshot, Dictionary(zip(numbers, visible), uniquingKeysWith: { first, _ in first }))
    }
}

// One read at a time. A read that outlives its deadline is reported as AX_TIMEOUT and keeps running until its own
// read budget stops it; reads requested meanwhile are refused instead of piling up. The process never exits over it,
// so open room windows are still closed when the extension disconnects.
final class DeadlineReader<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var busy = false
    private var stored: Result<Value, HostError>?

    func run(timeout: TimeInterval, _ body: @escaping () throws -> Value) -> Result<Value, HostError> {
        lock.lock()
        guard !busy else { lock.unlock(); return .failure(.axTimeout) }
        busy = true
        stored = nil
        lock.unlock()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            let result: Result<Value, HostError>
            do { result = .success(try body()) }
            catch let error as HostError { result = .failure(error) }
            catch { result = .failure(.structure) }
            self.lock.lock(); self.stored = result; self.busy = false; self.lock.unlock()
            done.signal()
        }
        guard done.wait(timeout: .now() + timeout) == .success else { return .failure(.axTimeout) }
        lock.lock(); defer { lock.unlock() }
        return stored ?? .failure(.axTimeout)
    }
}
