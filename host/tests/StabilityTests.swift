import Foundation
import ImageIO

enum StabilityTests {
    static func check(_ condition: Bool, _ name: String) { ParserTests.check(condition, name) }

    private final class Scan {
        var count = 0
        func run() -> [Int] { count += 1; return [2, 7, 9] }
    }

    private static func windowFinding() {
        let isList = { (window: Int) -> Bool in window == 7 }
        let same = { (a: Int, b: Int) -> Bool in a == b }
        let scan = Scan()
        check(allWindows(listed: [7, 3], current: [3], isList: isList, same: same, otherSpaces: scan.run) == [7, 3] && scan.count == 0, "windows on this Space are enough while the list is among them")
        check(allWindows(listed: [2, 3], current: [], isList: isList, same: same, otherSpaces: scan.run) == [2, 3, 7, 9] && scan.count == 1, "a list on another Space brings in the other Spaces' windows once each")
        check(allWindows(listed: [], current: [5, 2], isList: isList, same: same, otherSpaces: scan.run) == [5, 2, 7, 9], "a new window the scan cannot see yet still counts, from KakaoTalk's main window")
        let finding = Scan()
        check(findList(listed: [7], remembered: nil, scan: finding.run, isUsableList: isList) == 7 && finding.count == 0, "a list on this Space needs no scan")
        check(findList(listed: [3], remembered: 7, scan: finding.run, isUsableList: isList) == 7 && finding.count == 0, "the remembered list saves a scan on every page of a sync")
        check(findList(listed: [], remembered: 3, scan: finding.run, isUsableList: isList) == 7 && finding.count == 1, "a remembered window that stopped being the list is replaced by a scan")
        check(findList(listed: [7, 7], remembered: nil, scan: finding.run, isUsableList: isList) == nil, "two list windows on this Space are not guessed between")
        let twoLists = { () -> [Int] in [7, 7] }
        let none = { () -> [Int] in [] }
        check(findList(listed: [], remembered: nil, scan: twoLists, isUsableList: isList) == nil, "two list windows found by a scan are not guessed between")
        check(findList(listed: [], remembered: nil, scan: none, isUsableList: isList) == nil, "no list window anywhere stays an error")
    }

    private static func wallpaper() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sidechat-test-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        let canvas = CGContext(data: nil, width: 1600, height: 900, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        canvas.setFillColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 0, width: 1600, height: 900))
        let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, canvas.makeImage()!, nil)
        check(CGImageDestinationFinalize(destination), "the synthetic picture is written")
        let image = try wallpaperImage(url: url)
        check(image["mime"] as? String == "image/jpeg", "the picture is sent as a JPEG")
        check(image["width"] as? Int == wallpaperPixels && image["height"] as? Int == wallpaperPixels * 9 / 16, "the picture shrinks to the panel's size and keeps its shape")
        check(((image["base64"] as? String)?.count ?? .max) < 200_000, "the picture stays under its reply limit")
        do { _ = try wallpaperImage(url: url.appendingPathExtension("missing")); check(false, "a missing picture is reported") }
        catch { check((error as? HostError)?.code == "WALLPAPER_UNAVAILABLE", "a missing picture is reported") }
    }

    static func run() throws {
        try wallpaper()
        check(missingListError(frontmostFullScreen: true).code == "KAKAO_FULL_SCREEN", "a full-screen front window explains the missing list")
        check(missingListError(frontmostFullScreen: false).code == "WINDOW_UNAVAILABLE", "otherwise the list window is reported unavailable")
        check(liveApplications(found: [] as [Int], remembered: 7, isAlive: { _ in true }) == [7], "a lookup that comes back empty for a moment keeps the running app")
        check(liveApplications(found: [] as [Int], remembered: 7, isAlive: { _ in false }).isEmpty, "an app that really quit is reported as gone")
        check(liveApplications(found: [8], remembered: 7, isAlive: { _ in true }) == [8], "a fresh lookup always wins")
        check(liveApplications(found: [] as [Int], remembered: nil, isAlive: { _ in true }).isEmpty, "with nothing remembered an empty lookup stays empty")
        let token = remoteToken(pid: 0x01020304, element: 0x0506)
        check(token.count == 20, "the window token is 20 bytes")
        check(Array(token[0..<4]) == [4, 3, 2, 1], "the token starts with the process id")
        check(Array(token[4..<8]) == [0, 0, 0, 0], "the token's second field is zero")
        check(Array(token[8..<12]) == [0x6f, 0x63, 0x6f, 0x63], "the token carries the 'coco' mark")
        check(Array(token[12..<20]) == [6, 5, 0, 0, 0, 0, 0, 0], "the token ends with the element number")

        windowFinding()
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
