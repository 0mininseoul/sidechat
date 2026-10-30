import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// URLProtocol stand-in: serves canned pages, records every request it sees.
final class StubProtocol: URLProtocol {
    enum Reply { case page(String, String), redirect(String), image(Data), file(String, Data), silent }
    nonisolated(unsafe) static var replies: [String: Reply] = [:]
    nonisolated(unsafe) static var seen: [URLRequest] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        StubProtocol.seen.append(request)
        guard let url = request.url, let reply = StubProtocol.replies[url.absoluteString] else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost)); return
        }
        switch reply {
        case .silent: return
        case .redirect(let target):
            let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil, headerFields: ["Location": target])!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: URL(string: target)!), redirectResponse: response)
        case .page(let type, let body): finish(url, type, Data(body.utf8))
        case .image(let data): finish(url, "image/png", data)
        case .file(let type, let data): finish(url, type, data)
        }
    }
    private func finish(_ url: URL, _ type: String, _ data: Data) {
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": type])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

enum LinkPreviewTests {
    static func expectError(_ code: String, _ name: String, _ body: () throws -> Void) {
        do { try body(); ParserTests.check(false, name) }
        catch let error as HostError { ParserTests.check(error.code == code, name) }
        catch { ParserTests.check(false, name) }
    }

    static func run() throws {
        let blocked: [[UInt8]] = [[10, 0, 0, 1], [172, 16, 0, 1], [192, 168, 1, 1], [127, 0, 0, 1], [169, 254, 1, 1], [100, 64, 0, 1], [224, 0, 0, 1], [0, 0, 0, 0],
                                  [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1], [0xfc] + Array(repeating: 0, count: 14) + [1],
                                  [0xfe, 0x80] + Array(repeating: 0, count: 13) + [1], [0xff, 0x02] + Array(repeating: 0, count: 13) + [1],
                                  Array(repeating: 0, count: 10) + [0xff, 0xff, 192, 168, 0, 1]]
        for address in blocked { ParserTests.check(!isPublicAddress(address), "blocks \(address.count)-byte private address") }
        ParserTests.check(isPublicAddress([93, 184, 216, 34]), "allows public IPv4")
        ParserTests.check(isPublicAddress([0x26, 0x06, 0x28, 0x00, 0x02, 0x20, 0, 1, 0, 0, 0, 0, 0, 0, 0, 1]), "allows public IPv6")

        let decisions: [(String, LinkDecision)] = [("ftp://a.example/x", .reject), ("file:///etc/hosts", .reject),
            ("https://a.example/x?token=1", .skipOneTime), ("https://a.example/mail/unsubscribe", .skipOneTime),
            ("https://a.example/cb?code=abc", .skipOneTime), ("https://a.example/f?signature=s", .skipOneTime),
            ("https://a.example/post", .fetch), ("https://user:pw@a.example/", .reject)]
        for (text, expected) in decisions { ParserTests.check(linkDecision(URL(string: text)!) == expected, "decision \(expected)") }

        let base = URL(string: "https://a.example/posts/1")!
        let html = #"<html><head><title> 대체 &amp; 제목 </title><meta property="og:title" content="합성 &quot;제목&quot;"><meta content='설명' property='og:description'><meta property="og:image" content="/img/c.png"><meta property="og:site_name" content="예시"></head></html>"#
        let graph = parseOpenGraph(Data(html.utf8), base: base)
        ParserTests.check(graph.title == "합성 \"제목\"", "og:title with entities")
        ParserTests.check(graph.description == "설명", "og:description single quotes")
        ParserTests.check(graph.imageURL?.absoluteString == "https://a.example/img/c.png", "og:image resolved")
        ParserTests.check(graph.siteName == "예시", "og:site_name")
        let fallback = parseOpenGraph(Data(#"<title>대체 &amp; 제목</title><meta name="description" content="요약">"#.utf8), base: base)
        ParserTests.check(fallback.title == "대체 & 제목" && fallback.description == "요약", "title and description fallback")
        let twitter = parseOpenGraph(Data(#"<meta name="twitter:image" content="/t.png"><meta property="og:image:secure_url" content="https://cdn.example/s.png">"#.utf8), base: base)
        ParserTests.check(twitter.imageURL?.absoluteString == "https://cdn.example/s.png", "og:image:secure_url stands in for a missing og:image")
        let onlyTwitter = parseOpenGraph(Data(#"<meta name="twitter:image" content="/t.png">"#.utf8), base: base)
        ParserTests.check(onlyTwitter.imageURL?.absoluteString == "https://a.example/t.png", "twitter:image is the last fallback")
        let late = Data((String(repeating: " ", count: 1_100_000) + #"<meta property="og:title" content="늦음">"#).utf8)
        ParserTests.check(parseOpenGraph(late, base: base).title == nil, "reads only the first 1MB")

        let config = LinkPreviewFetcher.ephemeralConfiguration()
        config.protocolClasses = [StubProtocol.self]
        let resolve: (String) -> [[UInt8]] = { $0 == "private.example" ? [[192, 168, 0, 1]] : [[93, 184, 216, 34]] }
        let fetcher = LinkPreviewFetcher(configuration: config, resolve: resolve, timeout: 0.5)
        let png: Data = {
            let ctx = CGContext(data: nil, width: 1200, height: 900, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.setFillColor(CGColor(red: 0.3, green: 0.6, blue: 0.2, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 1200, height: 900))
            let data = NSMutableData(); let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
            CGImageDestinationAddImage(dest, ctx.makeImage()!, nil); CGImageDestinationFinalize(dest); return data as Data
        }()
        HTTPCookieStorage.shared.setCookie(HTTPCookie(properties: [.domain: "a.example", .path: "/", .name: "sid", .value: "secret"])!)
        StubProtocol.replies = ["https://a.example/posts/1": .page("text/html; charset=utf-8", html), "https://a.example/img/c.png": .image(png)]
        let preview = try fetcher.preview(base)
        ParserTests.check(preview.graph.title == "합성 \"제목\"", "fetch returns the graph")
        ParserTests.check(preview.image != nil && preview.image!.jpeg.count <= 300_000 && preview.image!.width <= 600, "preview image shrunk to 300KB and 600px")
        ParserTests.check(StubProtocol.seen.allSatisfy { $0.value(forHTTPHeaderField: "Cookie") == nil }, "no cookie header is sent")
        ParserTests.check(StubProtocol.seen.allSatisfy { ($0.value(forHTTPHeaderField: "User-Agent") ?? "").contains("Sidechat") }, "requests name Sidechat in a browser-compatible user agent")
        let octetPage = URL(string: "https://a.example/posts/2")!
        StubProtocol.replies[octetPage.absoluteString] = .page("text/html", #"<meta property="og:image" content="/img/raw">"#)
        StubProtocol.replies["https://a.example/img/raw"] = .file("application/octet-stream", png)
        let octet = try fetcher.preview(octetPage)
        ParserTests.check(octet.image != nil, "an image served as octet-stream is still shown")
        let htmlImagePage = URL(string: "https://a.example/posts/3")!
        StubProtocol.replies[htmlImagePage.absoluteString] = .page("text/html", #"<meta property="og:image" content="/img/page">"#)
        StubProtocol.replies["https://a.example/img/page"] = .file("text/html", Data("<html></html>".utf8))
        let htmlImage = try fetcher.preview(htmlImagePage)
        ParserTests.check(htmlImage.image == nil, "a page served in place of an image is ignored")
        let before = StubProtocol.seen.count
        _ = try fetcher.preview(base)
        ParserTests.check(StubProtocol.seen.count == before, "same URL is served from the cache")

        var chain: [String: StubProtocol.Reply] = [:]
        for hop in 0..<6 { chain["https://a.example/r\(hop)"] = .redirect("https://a.example/r\(hop + 1)") }
        chain["https://a.example/r6"] = .page("text/html", "<title>끝</title>")
        chain["https://a.example/to-private"] = .redirect("https://private.example/admin")
        chain["https://a.example/slow"] = .silent
        StubProtocol.replies = chain
        expectError("LINK_FAILED", "sixth redirect fails") { _ = try fetcher.preview(URL(string: "https://a.example/r0")!) }
        expectError("LINK_BLOCKED", "redirect to a private address is blocked") { _ = try fetcher.preview(URL(string: "https://a.example/to-private")!) }
        expectError("LINK_FAILED", "slow page times out") { _ = try fetcher.preview(URL(string: "https://a.example/slow")!) }
        expectError("LINK_BLOCKED", "private host is blocked before connecting") { _ = try fetcher.preview(URL(string: "https://private.example/")!) }
        expectError("LINK_SKIPPED", "one-time link is skipped") { _ = try fetcher.preview(URL(string: "https://a.example/x?token=1")!) }
    }
}
