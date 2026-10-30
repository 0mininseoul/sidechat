import Foundation

// One unrecognized row must not hide the rest of the list; ids keep their visible-row position.
enum ListToleranceTests {
    static func run() throws {
        let good = ParserTests.structural([ParserTests.text("opaque-1", "합성 이름"), ParserTests.text("opaque-2", "오후 2:30")])
        let odd = ChatNode(role: "AXRow", children: [ChatNode(role: "AXCell", children: [ChatNode(role: "AXSlider")])])
        let chats = try parseRowsSkippingUnknown([odd, good], sessionID: "s", mode: .structural)
        ParserTests.check(chats.count == 1 && chats[0].id == "visible-s-1" && chats[0].title == "합성 이름", "unknown row skipped, id keeps its row index")
        do { _ = try parseRowsSkippingUnknown([odd, odd], sessionID: "s", mode: .structural); ParserTests.check(false, "all unknown rows still fail") }
        catch let error as HostError { ParserTests.check(error.code == "STRUCTURE_UNEXPECTED", "all unknown rows still fail") }
        ParserTests.check((try? parseRowsSkippingUnknown([], sessionID: "s", mode: .structural))?.isEmpty == true, "empty list stays empty")
    }
}
