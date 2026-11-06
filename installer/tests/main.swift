import Foundation

// Synthetic checks for the installer's decisions. Nothing here touches the real home folder.
var checks = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) {
    checks += 1
    if !condition() { fputs("FAILED: \(name)\n", stderr); exit(1) }
}

let good = SupportFacts(bundlePath: "/Applications/Sidechat.app", testMode: false, macOSMajor: 26, appleSilicon: true,
                        preferredLanguage: "ko-KR", chromeInstalled: true, kakaoVersion: "26.9.1")
check(supportChecks(good).allSatisfy { $0.level == .ok }, "a supported Mac passes every check")
check(canContinue(supportChecks(good)), "a supported Mac may continue")
func level(_ facts: SupportFacts, _ title: String) -> CheckLevel? { supportChecks(facts).first { $0.title.contains(title) }?.level }
var f = good; f.bundlePath = "/Users/me/Downloads/Sidechat.app"
check(level(f, "위치") == .stop && !canContinue(supportChecks(f)), "outside Applications stops")
f.bundlePath = "/private/var/folders/x/AppTranslocation/1/d/Sidechat.app"
check(level(f, "위치") == .stop, "a translocated copy stops")
f.testMode = true
check(level(f, "위치") == .ok, "test mode skips the location rule")
f = good; f.macOSMajor = 15; check(level(f, "macOS") == .stop, "an older macOS stops")
f = good; f.appleSilicon = false; check(level(f, "macOS") == .stop, "an Intel Mac stops")
f = good; f.preferredLanguage = "en-US"; check(level(f, "한국어") == .stop, "a non-Korean display stops")
check(supportChecks(good).contains { $0.title == "한국어 표시" } && !supportChecks(good).contains { $0.title.contains("오전") }, "no clock is required, 24-hour time is fine (2026-11-06)")
f = good; f.chromeInstalled = false; check(level(f, "Chrome") == .stop, "no Chrome stops")
f = good; f.kakaoVersion = nil; check(level(f, "카카오톡") == .stop, "no KakaoTalk stops")
f = good; f.kakaoVersion = "26.10.0"; check(level(f, "카카오톡") == .warn && canContinue(supportChecks(f)), "a newer KakaoTalk warns and continues")
f = good; f.kakaoVersion = "26.8.4"; check(level(f, "카카오톡") == .stop, "an older KakaoTalk stops")
f = good; f.kakaoVersion = "beta"; check(level(f, "카카오톡") == .warn, "an unreadable version warns")

let origins = ["chrome-extension://laoedijibnkgoonhaalkmpgleabchfmh/", "chrome-extension://bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb/"]
let host = "/Applications/Sidechat.app/Contents/Library/SidechatHost.app/Contents/MacOS/SidechatHost"
let desired = hostManifest(hostPath: host, origins: origins)
check(Set(desired.keys) == ["name", "description", "path", "type", "allowed_origins"] && desired["description"] as? String == "Sidechat local host", "the manifest matches the development registration's shape")
func json(_ value: Any) -> Data { try! JSONSerialization.data(withJSONObject: value) }
check(registrationDecision(existing: nil, desired: desired, knownOrigins: Set(origins)) == .create, "no file means create")
check(registrationDecision(existing: json(desired), desired: desired, knownOrigins: Set(origins)) == .unchanged, "the same content is left alone")
var dev = desired; dev["path"] = "/Users/me/sidechat/build/SidechatHost.app/Contents/MacOS/SidechatHost"; dev["allowed_origins"] = [origins[0]]
if case .replaceOwn(let changes) = registrationDecision(existing: json(dev), desired: desired, knownOrigins: Set(origins)) {
    check(changes == ["경로", "허용 출처"], "a Sidechat registration elsewhere is replaced after confirmation, naming what changes")
} else { check(false, "a Sidechat registration elsewhere is replaced after confirmation, naming what changes") }
var foreign = desired; foreign["allowed_origins"] = ["chrome-extension://cccccccccccccccccccccccccccccccc/"]
if case .blocked = registrationDecision(existing: json(foreign), desired: desired, knownOrigins: Set(origins)) {} else { check(false, "an unknown origin blocks") }
var renamed = desired; renamed["name"] = "com.other.host"
if case .blocked = registrationDecision(existing: json(renamed), desired: desired, knownOrigins: Set(origins)) {} else { check(false, "another host name blocks") }
if case .blocked = registrationDecision(existing: Data("{broken".utf8), desired: desired, knownOrigins: Set(origins)) {} else { check(false, "an unreadable file blocks") }

let home = NSTemporaryDirectory() + "sidechat-installer-\(getpid())"
defer { try? FileManager.default.removeItem(atPath: home) }
let paths = InstallPaths(home: home)
check(paths.chromeRegistration.hasSuffix("/Library/Application Support/Google/Chrome/NativeMessagingHosts/com.sidechat.host.json"), "the Chrome registration path")
check(paths.extensionFolder.hasSuffix("/Library/Application Support/Sidechat/extension"), "the unpacked extension lives in Sidechat's folder")
try writeRegistration(desired, to: paths.chromeRegistration)
let written = FileManager.default.contents(atPath: paths.chromeRegistration)!
check(registrationDecision(existing: written, desired: desired, knownOrigins: Set(origins)) == .unchanged, "a written registration reads back unchanged")
check((try! FileManager.default.attributesOfItem(atPath: paths.chromeRegistration)[.posixPermissions] as? Int) == 0o600, "the registration is private")

let source = home + "/bundle-extension"
try FileManager.default.createDirectory(atPath: source + "/src", withIntermediateDirectories: true)
try Data("{}".utf8).write(to: URL(fileURLWithPath: source + "/manifest.json"))
try Data("x".utf8).write(to: URL(fileURLWithPath: source + "/src/a.mjs"))
try installExtension(from: source, to: paths.extensionFolder)
try installExtension(from: source, to: paths.extensionFolder)
check(FileManager.default.fileExists(atPath: paths.extensionFolder + "/src/a.mjs"), "the extension is unpacked and can be unpacked again")

let other = home + "/Library/Application Support/Google/Chrome/NativeMessagingHosts/com.dropbox.nmh.json"
try Data("{}".utf8).write(to: URL(fileURLWithPath: other))
var plan = uninstallTargets(paths: paths, hostPath: host)
check(plan == [paths.chromeRegistration, paths.supportFolder], "removal takes this app's registration and Sidechat's folder")
try writeRegistration(dev, to: paths.chromeRegistration)
plan = uninstallTargets(paths: paths, hostPath: host)
check(plan == [paths.supportFolder], "a registration that points at another build is left for its owner")
check(FileManager.default.fileExists(atPath: other), "other programs' registrations are never touched")
// Usage is turned on or off from the app menu, so the dialog first says what is set now (2026-11-04 user decision).
check(usageStatus(true).contains("보내고 있어요"), "the usage dialog says usage is on")
check(usageStatus(false).contains("보내지 않아요"), "the usage dialog says usage is off")
check(usageStatus(nil).contains("고르지 않았어요"), "the usage dialog says nothing was chosen yet")
let usageHome = home + "/usage-menu"
saveUsageChoice(true, folder: usageHome, today: "2026-11-04")
check(UsageStore(folder: usageHome).read().consent == true && UsageStore(folder: usageHome).read().installId != nil, "turning usage on keeps the choice and makes an install ID")
UsageStore(folder: usageHome).count(today: "2026-11-04") { $0.panelOpens += 1 }
saveUsageChoice(false, folder: usageHome, today: "2026-11-04")
check(UsageStore(folder: usageHome).read().consent == false && UsageStore(folder: usageHome).read().days.isEmpty, "turning usage off drops the numbers not yet sent")
print("\(checks) installer checks passed")
