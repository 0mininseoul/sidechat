import Foundation

enum StabilityTests {
    static func check(_ condition: Bool, _ name: String) { ParserTests.check(condition, name) }

    static func run() throws {
        check(missingListError(frontmostFullScreen: true).code == "KAKAO_FULL_SCREEN", "a full-screen front window explains the missing list")
        check(missingListError(frontmostFullScreen: false).code == "WINDOW_UNAVAILABLE", "otherwise the list window is reported unavailable")
        let reader = DeadlineReader<Int>()
        check((try? reader.run(timeout: 1) { 7 }.get()) == 7, "a quick read returns its value")
        do { _ = try reader.run(timeout: 1) { throw HostError.structure }.get(); check(false, "a read error is passed through") }
        catch let error as HostError { check(error.code == "STRUCTURE_UNEXPECTED", "a read error is passed through") }

        var calls = 0
        let slow = reader.run(timeout: 0.05) { Thread.sleep(forTimeInterval: 0.4); return 1 }
        if case .failure(let error) = slow { check(error.code == "AX_TIMEOUT", "a late read reports AX_TIMEOUT") } else { check(false, "a late read reports AX_TIMEOUT") }
        let meanwhile = reader.run(timeout: 1) { calls += 1; return 2 }
        if case .failure(let error) = meanwhile { check(error.code == "AX_TIMEOUT", "a read while the late one runs is refused") } else { check(false, "a read while the late one runs is refused") }
        check(calls == 0, "the refused read never starts")
        Thread.sleep(forTimeInterval: 0.5)
        check((try? reader.run(timeout: 1) { 3 }.get()) == 3, "reads resume once the late read ends")
    }
}
