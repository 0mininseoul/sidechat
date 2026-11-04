import Foundation
import CoreGraphics
import CoreText
import AppKit

enum CaptureTests {
    static func run() throws {
        // KakaoTalk keeps a closed room window, ordered out, at the same frame as the reopened one (measured 2026-10-30).
        let room = CGRect(x: 1317, y: 39, width: 380, height: 804)
        let reopened = [WindowCandidate(pid: 7, frame: room, onScreen: false), WindowCandidate(pid: 9, frame: room, onScreen: true),
                        WindowCandidate(pid: 7, frame: room, onScreen: true), WindowCandidate(pid: 7, frame: CGRect(x: 0, y: 0, width: 1800, height: 39), onScreen: true)]
        ParserTests.check(matchingWindow(reopened, pid: 7, frame: room) == 2, "the on-screen room window wins over a closed one at the same frame")
        ParserTests.check(matchingWindow([WindowCandidate(pid: 7, frame: room, onScreen: false)], pid: 7, frame: room) == 0, "a single match is used even when it is off screen")
        ParserTests.check(matchingWindow([WindowCandidate(pid: 7, frame: room, onScreen: true), WindowCandidate(pid: 7, frame: room, onScreen: true)], pid: 7, frame: room) == nil, "two visible windows at one frame are refused")
        ParserTests.check(matchingWindow([], pid: 7, frame: room) == nil, "no window means no match")
        // The room's own window number settles what frames cannot: two windows of KakaoTalk at one frame.
        let twins = [WindowCandidate(pid: 7, frame: room, onScreen: true, number: 41), WindowCandidate(pid: 7, frame: room, onScreen: true, number: 42)]
        ParserTests.check(matchingWindow(twins, pid: 7, frame: room, number: 42) == 1, "the window with the room's number is taken")
        let hidden = [WindowCandidate(pid: 7, frame: room, onScreen: false, number: 41), WindowCandidate(pid: 7, frame: room, onScreen: false, number: 42)]
        ParserTests.check(matchingWindow(hidden, pid: 7, frame: room, number: 41) == 0, "a room on another desktop is found by its number")
        ParserTests.check(matchingWindow(twins, pid: 9, frame: room, number: 42) == nil, "a number from another app is not taken")
        ParserTests.check(matchingWindow(reopened, pid: 7, frame: room, number: 99) == 2, "an unknown number falls back to the frame")
        // 200x200 px capture of a 100x100 pt window (scale 2), photo drawn 1 pt inside its AX frame.
        let ctx = ImageCropTests.context(200, 200)
        ctx.setFillColor(CGColor(red: 0xB2 / 255.0, green: 0xC7 / 255.0, blue: 0xD9 / 255.0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
        ctx.setFillColor(CGColor(red: 0.9, green: 0.2, blue: 0.1, alpha: 1))
        ctx.fill(CGRect(x: 40, y: 80, width: 100, height: 80))
        let shot = ctx.makeImage()!
        let window = CGRect(x: 100, y: 100, width: 100, height: 100)
        let photo = try photoJPEG(capture: shot, scale: 2, window: window, element: CGRect(x: 119, y: 119, width: 52, height: 42))
        ParserTests.check(photo.width == 100 && photo.height == 80 && photo.jpeg.count <= 690_000, "photo cropped 1 pt inside its frame")
        do { _ = try photoJPEG(capture: shot, scale: 2, window: window, element: CGRect(x: 400, y: 400, width: 50, height: 50)); ParserTests.check(false, "element outside the capture fails") }
        catch let error as HostError { ParserTests.check(error.code == "CAPTURE_FAILED", "element outside the capture fails") }
        do { try ensureCaptureAllowed(preflight: { false }); ParserTests.check(false, "missing permission is reported") }
        catch let error as HostError { ParserTests.check(error.code == "CAPTURE_DENIED", "missing permission is reported") }
        ParserTests.check((try? ensureCaptureAllowed(preflight: { true })) != nil, "granted permission passes")
    }
}

enum DateOCRTests {
    static func run() throws {
        // A synthetic date pill rendered with Core Text, read back with on-device Vision text recognition.
        let ctx = ImageCropTests.context(560, 64)
        ctx.setFillColor(CGColor(red: 0.85, green: 0.88, blue: 0.92, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 560, height: 64))
        let font = CTFontCreateWithName("Apple SD Gothic Neo" as CFString, 30, nil)
        let text = NSAttributedString(string: "2026년 10월 30일 목요일", attributes: [.font: font, .foregroundColor: CGColor(gray: 0.2, alpha: 1)])
        ctx.textPosition = CGPoint(x: 40, y: 20)
        CTLineDraw(CTLineCreateWithAttributedString(text), ctx)
        let recognized = recognizeText(ctx.makeImage()!)
        ParserTests.check(recognized?.contains("10월 30일") == true, "date text read from a capture")
        ParserTests.check(recognizeText(ImageCropTests.context(40, 20).makeImage()!) == nil, "blank capture yields no text")
        ParserTests.check(dateLabel("目 2026년 10월 29일 수요일") == "2026년 10월 29일 수요일", "icon misread before the date is dropped")
        ParserTests.check(dateLabel("2026년 1월 2일 금요일 >") == "2026년 1월 2일 금요일", "trailing marks dropped")
        ParserTests.check(dateLabel("날짜가 아닌 글") == nil, "non-date text is not shown as a date")
    }
}
