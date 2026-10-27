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
        guard AXIsProcessTrusted() else { throw HostError.notTrusted }
        let applications = NSRunningApplication.runningApplications(withBundleIdentifier: "com.kakao.KakaoTalkMac")
        guard !applications.isEmpty else { throw HostError.notRunning }
        guard applications.count == 1, let application = applications.first, !application.isTerminated else { throw HostError.appAmbiguous }
        guard !application.isHidden else { throw HostError.window }
        let app = AXUIElementCreateApplication(application.processIdentifier)
        guard let window = try element(copy(app, kAXMainWindowAttribute)),
              try string(window, kAXRoleAttribute) == kAXWindowRole,
              (try copy(window, kAXMinimizedAttribute)) as? Bool == false,
              ["KakaoTalk", "카카오톡"].contains(try string(window, kAXTitleAttribute)) else { throw HostError.window }
        var tables: [[Int]: AXUIElement] = [:]
        var visited = 0
        func inspect(_ node: AXUIElement, path: [Int]) throws -> VisibleListNode {
            visited += 1
            guard visited <= 180, path.count <= 5 else { throw HostError.structure }
            let role = try string(node, kAXRoleAttribute)
            let identifier = try string(node, kAXIdentifierAttribute)
            let label = try string(node, kAXDescriptionAttribute)
            let title = try string(node, kAXTitleAttribute)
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
                                   minimized: path.isEmpty ? false : nil, children: children)
        }
        let selection = try discoverVisibleList(inspect(window, path: []))
        guard let table = tables[selection.path] else { throw HostError.list }
        let visible = try requireVisibleRows(elements(table, "AXVisibleRows", limit: 50))
        func rowNode(_ element: AXUIElement, depth: Int, count: inout Int) throws -> ChatNode {
            count += 1
            guard count <= 40, depth <= 4 else { throw HostError.structure }
            let role = try string(element, kAXRoleAttribute)
            let policy = try rowReadPolicy(role: role, mode: selection.mode)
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
        for row in visible { var count = 0; rows.append(try rowNode(row, depth: 0, count: &count)) }
        let chats = try selection.mode == .semantic
            ? parseVisibleRows(rows, sessionID: sessionID)
            : parseStructuralVisibleRows(rows, sessionID: sessionID)
        try budget()
        return ChatSnapshot(source: "kakao-visible", chats: chats, observedAt: ISO8601DateFormatter().string(from: Date()))
    }
}

private final class ResultBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Result<ChatSnapshot, HostError>?
    func set(_ result: Result<ChatSnapshot, HostError>) { lock.lock(); stored = result; lock.unlock() }
    func get() -> Result<ChatSnapshot, HostError>? { lock.lock(); defer { lock.unlock() }; return stored }
}
func readVisibleWithDeadline(sessionID: String) -> (Result<ChatSnapshot, HostError>, Bool) {
    let done = DispatchSemaphore(value: 0)
    let box = ResultBox()
    DispatchQueue.global(qos: .userInitiated).async {
        do { box.set(.success(try KakaoVisibleReader().snapshot(sessionID: sessionID))) }
        catch let error as HostError { box.set(.failure(error)) }
        catch { box.set(.failure(.structure)) }
        done.signal()
    }
    guard done.wait(timeout: .now() + 2) == .success, let result = box.get() else { return (.failure(.axTimeout), true) }
    return (result, false)
}
