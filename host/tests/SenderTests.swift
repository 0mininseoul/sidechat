import Foundation
import AppKit

enum SenderTests {
    static func run() throws {
        ParserTests.check(normalizeForConfirm("a \r\n") == "a", "trailing space and CRLF trimmed")
        ParserTests.check(normalizeForConfirm("한글".decomposedStringWithCanonicalMapping) == normalizeForConfirm("한글"), "NFD and NFC compare equal")
        ParserTests.check(normalizeForConfirm("a\r\nb") == "a\nb", "inner CRLF becomes LF")

        ParserTests.check(draftUnchanged(current: "쓰던 글 ", draftAtOpen: "쓰던 글"), "draft unchanged ignores trailing space")
        ParserTests.check(!draftUnchanged(current: "카카오톡에서 고친 글", draftAtOpen: "쓰던 글"), "edited draft detected")

        let t = { (text: String, time: String?) in SentCheckItem(kind: "text", mine: true, time: time, text: text) }
        let p = { (time: String?) in SentCheckItem(kind: "photo", mine: true, time: time) }
        var reads = 0
        let seen = confirmSent(text: "안녕", before: [t("이전", "1")], timeout: 0.3, interval: 0.05) { reads += 1; return reads < 3 ? [t("이전", "1")] : [t("이전", "1"), t("안녕 ", "2")] }
        ParserTests.check(seen && reads == 3, "new matching message confirms the send")
        let never = confirmSent(text: "안녕", before: [t("안녕", "1")], timeout: 0.2, interval: 0.05) { [t("안녕", "1")] }
        ParserTests.check(!never, "an earlier identical message does not count; unconfirmed after the timeout")

        // The bottom read keeps a fixed number of rows, so a new message can push an equal one of mine out at the top.
        // The last one in a minute also hands its time to the newer one.
        let window = [p("오후 2:58"), t("가", "오후 2:59"), p("오후 3:00")]
        let shifted = [t("가", "오후 2:59"), p(nil), p("오후 3:00")]
        ParserTests.check(messagesBelow(window, in: shifted)?.count == 1, "only the new photo lies below the earlier read")
        ParserTests.check(sentSeen(before: window, after: shifted, matches: { $0.kind == "photo" }), "a photo that pushed an earlier one out is seen")
        ParserTests.check(!sentSeen(before: window, after: window, matches: { $0.kind == "photo" }), "an unchanged room shows no send")
        ParserTests.check(messagesBelow([t("가", "1")], in: [t("나", "2")]) == nil, "reads that share nothing give no answer")
        ParserTests.check(!sentSeen(before: [t("가", "1"), p("1")], after: [t("나", "2"), p("2")], matches: { $0.kind == "photo" }), "without overlap an equal count is no send")
        ParserTests.check(messagesBelow([t("가", "오후 2:59")], in: [t("가", "오후 3:01")]) == nil, "two shown times that differ are different messages")
        let pushed = confirmSent(text: "안녕", before: [t("안녕", "오후 2:58"), t("다른 글", "오후 2:59")], timeout: 0.2, interval: 0.05) { [t("다른 글", "오후 2:59"), t("안녕 ", "오후 3:00")] }
        ParserTests.check(pushed, "a text that pushed an identical one out is confirmed")

        let board = NSPasteboard(name: NSPasteboard.Name("sidechat-test-\(UUID().uuidString)"))
        board.clearContents()
        let first = NSPasteboardItem(); first.setString("원래 글", forType: .string); first.setData(Data([1, 2, 3]), forType: NSPasteboard.PasteboardType("public.data"))
        let second = NSPasteboardItem(); second.setString("두 번째", forType: .string)
        board.writeObjects([first, second])
        do {
            try withTemporaryPasteboard(board, items: [Data([0x89, 0x50, 0x4E, 0x47])], type: .png) {
                ParserTests.check(board.data(forType: .png) != nil, "temporary photo is on the pasteboard")
                throw HostError.captureFailed
            }
        } catch {}
        let restored = board.pasteboardItems ?? []
        ParserTests.check(restored.count == 2 && restored[0].string(forType: .string) == "원래 글" && restored[0].data(forType: NSPasteboard.PasteboardType("public.data")) == Data([1, 2, 3])
                          && restored[1].string(forType: .string) == "두 번째", "pasteboard restored even when pasting fails")
        board.releaseGlobally()

        var pressed: [String] = [], closed = 0
        func paste(_ items: [String], enabled: Bool) -> Bool {
            pressPaste(items: items, title: { $0 }, isEnabled: { _ in enabled }, press: { pressed.append($0) }, close: { closed += 1 })
        }
        ParserTests.check(paste(["복사하기", "붙여넣고 스타일 일치", "붙여넣기"], enabled: true) && pressed == ["붙여넣기"] && closed == 0, "only the plain paste item is pressed")
        pressed = []
        ParserTests.check(paste(["Copy", "Paste and Match Style", "Paste"], enabled: true) && pressed == ["Paste"] && closed == 0, "an English menu pastes too")
        pressed = []
        ParserTests.check(!paste(["붙여넣기"], enabled: false) && pressed.isEmpty && closed == 1, "a disabled paste closes the menu instead")
        ParserTests.check(!paste(["복사하기"], enabled: true) && pressed.isEmpty && closed == 2, "a menu without paste is closed again")

        ParserTests.check(photoSendButton(["취소", "전송"], title: { $0 }) == "전송", "the sheet's send button is found")
        ParserTests.check(photoSendButton(["취소", "2개 전송"], title: { $0 }) == "2개 전송", "several photos show their number on the button")
        ParserTests.check(photoSendButton(["취소", "닫기"], title: { $0 }) == nil, "cancel is never taken for send")

        var polls = 0
        ParserTests.check(whenAppears(timeout: 0.5, interval: 0.01) { () -> String? in polls += 1; return polls < 3 ? nil : "시트" } == "시트" && polls == 3, "waits for a late sheet")
        ParserTests.check(whenAppears(timeout: 0.05, interval: 0.01) { () -> String? in nil } == nil, "gives up once the time is over")

        var stage = PhotoStage()
        let ok = try stage.add(token: "t", format: "png", base64: Data([1, 2, 3]).base64EncodedString())
        ParserTests.check((try? stage.photos(token: "t", ids: [ok]))?.count == 1, "staged photo can be taken")
        for (format, base64, code, name) in [("png", "%%%", "PHOTO_INVALID", "invalid base64 refused")] {
            do { _ = try stage.add(token: "t", format: format, base64: base64); ParserTests.check(false, name) }
            catch let error as HostError { ParserTests.check(error.code == code, name) }
        }
        do { _ = try stage.add(token: "t", format: "jpeg", base64: Data(count: 20 * 1024 * 1024 + 1).base64EncodedString()); ParserTests.check(false, "over 20MB refused") }
        catch let error as HostError { ParserTests.check(error.code == "PHOTO_TOO_LARGE", "over 20MB refused") }
        for _ in 0..<9 { _ = try stage.add(token: "t", format: "gif", base64: "AA==") }
        do { _ = try stage.add(token: "t", format: "gif", base64: "AA=="); ParserTests.check(false, "11th photo refused") }
        catch let error as HostError { ParserTests.check(error.code == "PHOTO_INVALID", "11th photo refused") }
        do { _ = try stage.photos(token: "other", ids: [ok]); ParserTests.check(false, "photos stay with their room") }
        catch let error as HostError { ParserTests.check(error.code == "PHOTO_INVALID", "photos stay with their room") }
    }
}
