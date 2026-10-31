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
        ParserTests.check((try? rowReadPolicy(role: "AXUnknown", mode: .structural)) != nil, "an inline element in a preview can be read past")
        let inline = ChatNode(role: "AXRow", children: [ChatNode(role: "AXCell", children: [
            ChatNode(role: "AXButton", label: "프로필"), ParserTests.text("", "합성 이름"), ParserTests.text("", "오후 2:30"),
            ChatNode(role: "AXScrollArea", children: [ChatNode(role: "AXTextArea", value: "합성 미리보기", children: [ChatNode(role: "AXUnknown")])])])])
        let withInline = try parseRowsSkippingUnknown([inline], sessionID: "s", mode: .structural)
        ParserTests.check(withInline.first?.preview == "합성 미리보기", "a preview with an inline element keeps its text")
        let misplaced = ChatNode(role: "AXRow", children: [ChatNode(role: "AXCell", children: [ChatNode(role: "AXButton", label: "프로필"), ChatNode(role: "AXUnknown")])])
        ParserTests.check((try? parseStructuralVisibleRows([misplaced], sessionID: "s")) == nil, "the same element anywhere else is still unknown")
        for time in ["2025. 10. 31.", "2025. 1. 2.", "2025.10.31."] {
            let old = ParserTests.structural([ParserTests.text("", "합성 이름"), ParserTests.text("", time)])
            ParserTests.check((try? parseStructuralVisibleRows([old], sessionID: "s"))?.first?.time == time, "a room from an earlier year keeps its date")
        }
        let quiet = ParserTests.structural([ParserTests.text("", "합성 이름"), ParserTests.text("", "3"), ParserTests.text("", "")])
        let silent = try parseStructuralVisibleRows([quiet], sessionID: "s")
        ParserTests.check(silent.first?.title == "합성 이름" && silent.first?.time == nil, "a room with no messages has no time")
        let numbered = try parseRowsSkippingUnknown([good, good], sessionID: "s", mode: .structural, rowNumbers: [40, 41])
        ParserTests.check(numbered.map(\.id) == ["visible-s-40", "visible-s-41"] && numbered.map(\.row) == [40, 41], "ids carry the row's place in the whole list")
    }
}
