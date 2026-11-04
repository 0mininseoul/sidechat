import Foundation

// The installer's decisions, kept apart from its window so they can be checked on synthetic folders.

enum CheckLevel: Equatable { case ok, warn, stop }

struct SupportCheck: Equatable {
    let title: String
    let detail: String
    let level: CheckLevel
}

struct SupportFacts {
    var bundlePath: String
    var testMode: Bool
    var macOSMajor: Int
    var appleSilicon: Bool
    var preferredLanguage: String
    var twelveHour: Bool
    var chromeInstalled: Bool
    var kakaoVersion: String?
}

let checkedKakaoVersion = [26, 9]

// The beta's support range (beta design, 지원 범위). Anything outside it stops with the reason; a newer KakaoTalk only warns.
func supportChecks(_ f: SupportFacts) -> [SupportCheck] {
    var result: [SupportCheck] = []
    let installed = f.bundlePath.hasPrefix("/Applications/") && !f.bundlePath.contains("/AppTranslocation/")
    result.append(f.testMode ? SupportCheck(title: "설치 위치", detail: "시험 모드라 위치를 보지 않아요.", level: .ok)
        : installed ? SupportCheck(title: "설치 위치", detail: "응용 프로그램 폴더에서 실행 중이에요.", level: .ok)
        : SupportCheck(title: "설치 위치", detail: "Sidechat을 응용 프로그램 폴더로 옮긴 뒤 다시 열어 주세요.", level: .stop))
    result.append(f.macOSMajor >= 26 && f.appleSilicon
        ? SupportCheck(title: "macOS 26, Apple Silicon", detail: "지원하는 Mac이에요.", level: .ok)
        : SupportCheck(title: "macOS 26, Apple Silicon", detail: "macOS 26 이상과 Apple Silicon Mac에서만 쓸 수 있어요.", level: .stop))
    result.append(f.preferredLanguage.hasPrefix("ko") && f.twelveHour
        ? SupportCheck(title: "한국어 표시, 오전/오후 시각", detail: "카카오톡을 읽을 수 있는 설정이에요.", level: .ok)
        : SupportCheck(title: "한국어 표시, 오전/오후 시각",
                       detail: f.preferredLanguage.hasPrefix("ko") ? "시스템 설정 › 일반 › 날짜 및 시간에서 24시간제를 꺼 주세요." : "시스템 설정 › 일반 › 언어 및 지역에서 한국어를 첫 언어로 둬 주세요.",
                       level: .stop))
    result.append(f.chromeInstalled
        ? SupportCheck(title: "Chrome", detail: "설치돼 있어요.", level: .ok)
        : SupportCheck(title: "Chrome", detail: "Chrome을 먼저 설치해 주세요.", level: .stop))
    result.append(kakaoCheck(f.kakaoVersion))
    return result
}

private func kakaoCheck(_ version: String?) -> SupportCheck {
    guard let version else { return SupportCheck(title: "카카오톡", detail: "카카오톡 Mac 앱을 설치해 주세요.", level: .stop) }
    let parts = version.split(separator: ".").compactMap { Int($0) }
    guard parts.count >= 2 else { return SupportCheck(title: "카카오톡 \(version)", detail: "버전을 읽지 못했어요. 구조가 다르면 패널이 멈춰요.", level: .warn) }
    let mine = Array(parts.prefix(2))
    if mine == checkedKakaoVersion { return SupportCheck(title: "카카오톡 \(version)", detail: "확인한 버전이에요.", level: .ok) }
    if mine.lexicographicallyPrecedes(checkedKakaoVersion) {
        return SupportCheck(title: "카카오톡 \(version)", detail: "카카오톡을 26.9 이상으로 업데이트해 주세요.", level: .stop)
    }
    return SupportCheck(title: "카카오톡 \(version)", detail: "확인한 26.9보다 새 버전이에요. 구조가 다르면 패널이 멈춰요.", level: .warn)
}

func canContinue(_ checks: [SupportCheck]) -> Bool { !checks.contains { $0.level == .stop } }

let hostName = "com.sidechat.host"

struct InstallPaths {
    let home: String
    var supportFolder: String { home + "/Library/Application Support/Sidechat" }
    var extensionFolder: String { supportFolder + "/extension" }
    var chromeHosts: String { home + "/Library/Application Support/Google/Chrome/NativeMessagingHosts" }
    var chromeRegistration: String { chromeHosts + "/\(hostName).json" }
}

// Same shape as scripts/install_host.py writes for the development build.
func hostManifest(hostPath: String, origins: [String]) -> [String: Any] {
    ["name": hostName, "description": "Sidechat local host", "path": hostPath, "type": "stdio", "allowed_origins": origins]
}

enum RegistrationDecision: Equatable {
    case create
    case unchanged
    case replaceOwn(changes: [String])
    case blocked(String)
}

// The beta design's step 3: create when missing, keep when equal, replace Sidechat's own after the user agrees,
// and leave anything else alone.
func registrationDecision(existing: Data?, desired: [String: Any], knownOrigins: Set<String>) -> RegistrationDecision {
    guard let existing else { return .create }
    guard let current = try? JSONSerialization.jsonObject(with: existing) as? [String: Any] else {
        return .blocked("등록 파일을 읽을 수 없어서 건드리지 않았어요.")
    }
    if NSDictionary(dictionary: current).isEqual(to: desired) { return .unchanged }
    let origins = current["allowed_origins"] as? [String] ?? []
    guard current["name"] as? String == hostName, !origins.isEmpty, origins.allSatisfy(knownOrigins.contains) else {
        return .blocked("같은 이름의 등록 파일이 다른 확장을 가리키고 있어서 건드리지 않았어요.")
    }
    var changes: [String] = []
    if current["path"] as? String != desired["path"] as? String { changes.append("경로") }
    if origins != desired["allowed_origins"] as? [String] { changes.append("허용 출처") }
    if current["description"] as? String != desired["description"] as? String || current["type"] as? String != desired["type"] as? String { changes.append("설명") }
    return .replaceOwn(changes: changes)
}

enum InstallError: Error { case symlink(String), write(String) }

func writeRegistration(_ manifest: [String: Any], to path: String) throws {
    let folder = (path as NSString).deletingLastPathComponent
    let manager = FileManager.default
    for item in [folder, path] where (try? manager.destinationOfSymbolicLink(atPath: item)) != nil { throw InstallError.symlink(item) }
    try manager.createDirectory(atPath: folder, withIntermediateDirectories: true)
    let data = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    try (data + Data("\n".utf8)).write(to: URL(fileURLWithPath: path), options: .atomic)
    try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
}

// Unpacks the extension next to Sidechat's other files, replacing an earlier copy in one move.
func installExtension(from source: String, to destination: String) throws {
    let manager = FileManager.default
    let staging = destination + ".new"
    try? manager.removeItem(atPath: staging)
    try manager.createDirectory(atPath: (destination as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try manager.copyItem(atPath: source, toPath: staging)
    if manager.fileExists(atPath: destination) {
        _ = try manager.replaceItemAt(URL(fileURLWithPath: destination), withItemAt: URL(fileURLWithPath: staging))
    } else {
        try manager.moveItem(atPath: staging, toPath: destination)
    }
}

// What 제거 deletes: the Chrome registration only when it points at this app's host, and Sidechat's own folder.
func uninstallTargets(paths: InstallPaths, hostPath: String) -> [String] {
    var targets: [String] = []
    if let data = FileManager.default.contents(atPath: paths.chromeRegistration),
       let current = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
       current["name"] as? String == hostName, current["path"] as? String == hostPath {
        targets.append(paths.chromeRegistration)
    }
    if FileManager.default.fileExists(atPath: paths.supportFolder) { targets.append(paths.supportFolder) }
    return targets
}

// Usage is chosen while installing and changed later from the app menu, not the panel (2026-11-04 user decision).
func usageStatus(_ consent: Bool?) -> String {
    switch consent {
    case true?: return "지금은 사용량을 보내고 있어요."
    case false?: return "지금은 사용량을 보내지 않아요."
    case nil: return "아직 고르지 않았어요."
    }
}

func saveUsageChoice(_ consent: Bool, folder: String, today: String) {
    _ = UsageStore(folder: folder).settings(consent: consent, theme: nil, today: today, newId: { UUID().uuidString.lowercased() })
}
