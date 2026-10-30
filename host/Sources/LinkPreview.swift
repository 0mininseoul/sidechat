import Foundation
import Darwin
import CoreGraphics
import ImageIO

// Link previews are fetched from the link itself, never from KakaoTalk. The fetch carries no cookies,
// stays off private networks, skips single-use links, and keeps results in memory only.

enum LinkDecision: Equatable { case fetch, skipOneTime, reject }

func linkDecision(_ url: URL) -> LinkDecision {
    guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
          let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return .reject }
    if url.absoluteString.lowercased().contains("unsubscribe") { return .skipOneTime }
    let names = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.map { $0.name.lowercased() } ?? []
    if names.contains(where: { $0.contains("token") || $0 == "code" || $0.contains("signature") }) { return .skipOneTime }
    return .fetch
}

private func isPublicV4(_ a: [UInt8]) -> Bool {
    switch (a[0], a[1]) {
    case (0, _), (10, _), (127, _), (100, 64...127), (169, 254), (172, 16...31), (192, 168), (198, 18...19): return false
    case (192, 0) where a[2] == 0 || a[2] == 2: return false
    case (198, 51) where a[2] == 100: return false
    case (203, 0) where a[2] == 113: return false
    default: return a[0] < 224
    }
}

func isPublicAddress(_ a: [UInt8]) -> Bool {
    if a.count == 4 { return isPublicV4(a) }
    guard a.count == 16 else { return false }
    if a[0..<10].allSatisfy({ $0 == 0 }) && a[10] == 0xff && a[11] == 0xff { return isPublicV4(Array(a[12...])) }
    if a[0..<12].allSatisfy({ $0 == 0 }) { return false }
    if a[0..<4] == [0x00, 0x64, 0xff, 0x9b] && a[4..<12].allSatisfy({ $0 == 0 }) { return isPublicV4(Array(a[12...])) }
    if a[0] & 0xfe == 0xfc || a[0] == 0xff || (a[0] == 0xfe && a[1] & 0xc0 == 0x80) { return false }
    if a[0..<4] == [0x20, 0x01, 0x0d, 0xb8] { return false }
    return true
}

func resolveAddresses(_ host: String) -> [[UInt8]] {
    var hints = addrinfo(ai_flags: 0, ai_family: AF_UNSPEC, ai_socktype: SOCK_STREAM, ai_protocol: 0, ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
    var list: UnsafeMutablePointer<addrinfo>?
    guard getaddrinfo(host, nil, &hints, &list) == 0, let first = list else { return [] }
    defer { freeaddrinfo(list) }
    var result: [[UInt8]] = []
    for entry in sequence(first: first, next: { $0.pointee.ai_next }) {
        guard let address = entry.pointee.ai_addr else { continue }
        if entry.pointee.ai_family == AF_INET {
            var v4 = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            result.append(withUnsafeBytes(of: &v4) { Array($0) })
        } else if entry.pointee.ai_family == AF_INET6 {
            var v6 = address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee.sin6_addr }
            result.append(withUnsafeBytes(of: &v6) { Array($0) })
        }
    }
    return result
}

struct OpenGraph: Equatable {
    var title: String?
    var description: String?
    var imageURL: URL?
    var siteName: String?
}

private func decodeEntities(_ text: String) -> String {
    var result = text
    for (entity, value) in [("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " ")] {
        result = result.replacingOccurrences(of: entity, with: value)
    }
    let numeric = try! NSRegularExpression(pattern: "&#(x?)([0-9a-fA-F]{1,6});")
    for match in numeric.matches(in: result, range: NSRange(result.startIndex..., in: result)).reversed() {
        let hex = (result as NSString).substring(with: match.range(at: 1)) == "x"
        let digits = (result as NSString).substring(with: match.range(at: 2))
        if let code = UInt32(digits, radix: hex ? 16 : 10), let scalar = Unicode.Scalar(code), let range = Range(match.range, in: result) {
            result.replaceSubrange(range, with: String(Character(scalar)))
        }
    }
    return result.replacingOccurrences(of: "&amp;", with: "&")
}

private func clean(_ text: String?, max: Int) -> String? {
    guard let text else { return nil }
    let collapsed = decodeEntities(text).split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    guard !collapsed.isEmpty else { return nil }
    return String(String.UnicodeScalarView(collapsed.unicodeScalars.prefix(max)))
}

func parseOpenGraph(_ html: Data, base: URL) -> OpenGraph {
    let text = String(decoding: html.prefix(1_048_576), as: UTF8.self)
    let range = NSRange(text.startIndex..., in: text)
    let metaPattern = try! NSRegularExpression(pattern: "<meta\\b[^>]*>", options: [.caseInsensitive])
    let attributePattern = try! NSRegularExpression(pattern: "([a-zA-Z:_-]+)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s\"'>]+))")
    var properties: [String: String] = [:]
    for meta in metaPattern.matches(in: text, range: range) {
        let tag = (text as NSString).substring(with: meta.range)
        var attributes: [String: String] = [:]
        for attribute in attributePattern.matches(in: tag, range: NSRange(tag.startIndex..., in: tag)) {
            let name = (tag as NSString).substring(with: attribute.range(at: 1)).lowercased()
            let value = (2...4).compactMap { index -> String? in
                let r = attribute.range(at: index)
                return r.location == NSNotFound ? nil : (tag as NSString).substring(with: r)
            }.first ?? ""
            attributes[name] = value
        }
        guard let key = (attributes["property"] ?? attributes["name"])?.lowercased(), let content = attributes["content"], properties[key] == nil else { continue }
        properties[key] = content
    }
    let titlePattern = try! NSRegularExpression(pattern: "<title[^>]*>([\\s\\S]*?)</title>", options: [.caseInsensitive])
    let titleTag = titlePattern.firstMatch(in: text, range: range).map { (text as NSString).substring(with: $0.range(at: 1)) }
    let imageKeys = ["og:image", "og:image:secure_url", "og:image:url", "twitter:image", "twitter:image:src"]
    let image = imageKeys.lazy.compactMap { properties[$0] }.first.flatMap { URL(string: decodeEntities($0), relativeTo: base)?.absoluteURL }
    return OpenGraph(title: clean(properties["og:title"] ?? titleTag, max: 500),
                     description: clean(properties["og:description"] ?? properties["description"], max: 2000),
                     imageURL: image.flatMap { linkDecision($0) == .reject ? nil : $0 },
                     siteName: clean(properties["og:site_name"], max: 200))
}

struct LinkPreview {
    let url: URL
    let graph: OpenGraph
    let image: (jpeg: Data, width: Int, height: Int)?

    var json: [String: Any] {
        ["url": url.absoluteString, "title": graph.title as Any? ?? NSNull(), "description": graph.description as Any? ?? NSNull(),
         "siteName": graph.siteName as Any? ?? NSNull(),
         "image": image.map { ["mime": "image/jpeg", "base64": $0.jpeg.base64EncodedString(), "width": $0.width, "height": $0.height] as [String: Any] } as Any? ?? NSNull()]
    }
}

private final class Transfer {
    var data = Data()
    var limit: Int
    var truncateOK: Bool
    var redirects = 0
    var failure: HostError?
    var truncated = false
    var contentType = ""
    var status = 0
    var finalURL: URL
    let done = DispatchSemaphore(value: 0)
    init(limit: Int, truncateOK: Bool, url: URL) { self.limit = limit; self.truncateOK = truncateOK; finalURL = url }
}

final class LinkPreviewFetcher: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    static func ephemeralConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 5
        configuration.timeoutIntervalForResource = 5
        return configuration
    }

    private let resolve: (String) -> [[UInt8]]
    private let timeout: TimeInterval
    private let imageTimeout: TimeInterval
    private let gate = DispatchSemaphore(value: 2)
    private let lock = NSLock()
    private var cache: [String: LinkPreview] = [:]
    private var transfers: [Int: Transfer] = [:]
    private var session: URLSession!

    // Page and image together stay under the extension's 8 s window for a preview.
    init(configuration: URLSessionConfiguration = ephemeralConfiguration(), resolve: @escaping (String) -> [[UInt8]] = resolveAddresses, timeout: TimeInterval = 5, imageTimeout: TimeInterval = 2) {
        self.resolve = resolve
        self.timeout = timeout
        self.imageTimeout = imageTimeout
        super.init()
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    private func allowed(_ url: URL) -> HostError? {
        switch linkDecision(url) {
        case .reject: return .linkBlocked
        case .skipOneTime: return .linkSkipped
        case .fetch:
            let addresses = resolve(url.host ?? "")
            if addresses.isEmpty { return .linkFailed }
            return addresses.allSatisfy(isPublicAddress) ? nil : .linkBlocked
        }
    }

    func preview(_ url: URL) throws -> LinkPreview {
        if let cached = lock.withLock({ cache[url.absoluteString] }) { return cached }
        if let error = allowed(url) { throw error }
        gate.wait()
        defer { gate.signal() }
        let deadline = Date().addingTimeInterval(timeout)
        let page = try fetch(url, limit: 1_048_576, truncateOK: true, deadline: deadline)
        guard (200..<300).contains(page.status) else { throw HostError.linkFailed }
        let graph = page.contentType.contains("html") ? parseOpenGraph(page.data, base: page.finalURL) : OpenGraph()
        var image: (jpeg: Data, width: Int, height: Int)?
        // The image gets its own short window after the page, so a slow page still leaves time to fetch it. Some
        // servers label images loosely (octet-stream), so anything but a page is decoded and kept if it decodes.
        if let imageURL = graph.imageURL, allowed(imageURL) == nil,
           let picture = try? fetch(imageURL, limit: 5_242_880, truncateOK: false, deadline: Date().addingTimeInterval(imageTimeout)),
           (200..<300).contains(picture.status), !picture.contentType.contains("html"), !picture.contentType.hasPrefix("text/") {
            image = shrink(picture.data)
        }
        let result = LinkPreview(url: url, graph: graph, image: image)
        lock.withLock { cache[url.absoluteString] = result }
        return result
    }

    private func shrink(_ data: Data) -> (jpeg: Data, width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                               kCGImageSourceThumbnailMaxPixelSize: 600,
                                                                               kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary),
              let jpeg = encodeJPEG(thumbnail, maxBytes: 300_000) else { return nil }
        return (jpeg, thumbnail.width, thumbnail.height)
    }

    private func fetch(_ url: URL, limit: Int, truncateOK: Bool, deadline: Date) throws -> Transfer {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        request.setValue("text/html,application/xhtml+xml,image/*;q=0.8", forHTTPHeaderField: "Accept")
        // Many sites refuse or strip previews for unknown clients; the agent stays browser-compatible and names Sidechat.
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Sidechat/0.1 (link preview)", forHTTPHeaderField: "User-Agent")
        let task = session.dataTask(with: request)
        let transfer = Transfer(limit: limit, truncateOK: truncateOK, url: url)
        lock.withLock { transfers[task.taskIdentifier] = transfer }
        defer { lock.withLock { _ = transfers.removeValue(forKey: task.taskIdentifier) } }
        task.resume()
        let wait = deadline.timeIntervalSinceNow
        guard wait > 0, transfer.done.wait(timeout: .now() + wait) == .success else {
            task.cancel()
            throw HostError.linkFailed
        }
        if let failure = transfer.failure { throw failure }
        return transfer
    }

    private func transfer(_ task: URLSessionTask) -> Transfer? { lock.withLock { transfers[task.taskIdentifier] } }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let state = transfer(task), let target = request.url else { completionHandler(nil); return }
        state.redirects += 1
        // A refused redirect ends the transfer at once; waiting for completion would turn it into a timeout.
        func refuse(_ error: HostError) { state.failure = error; completionHandler(nil); task.cancel(); state.done.signal() }
        if state.redirects > 5 { refuse(.linkFailed); return }
        if let error = allowed(target) { refuse(error); return }
        state.finalURL = target
        completionHandler(request)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if let state = transfer(dataTask), let http = response as? HTTPURLResponse {
            state.status = http.statusCode
            state.contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
            if let url = http.url { state.finalURL = url }
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let state = transfer(dataTask) else { return }
        state.data.append(data)
        if state.data.count > state.limit {
            if state.truncateOK { state.data = state.data.prefix(state.limit); state.truncated = true }
            else { state.failure = .linkFailed }
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let state = transfer(task) else { return }
        if error != nil && !state.truncated && state.failure == nil { state.failure = .linkFailed }
        if state.redirects > 0 && state.failure == nil && (300..<400).contains(state.status) { state.failure = .linkFailed }
        state.done.signal()
    }
}
