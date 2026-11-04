import Foundation
import Darwin

// Beta usage numbers (spec 7.10): kept only after consent, and only counts, dates, the app version and the theme.
// Nothing from a conversation is ever written here. The host and the installer share this file.
struct UsageDay: Codable, Equatable {
    var panelOpens = 0
    var roomOpens = 0
    var messagesSent = 0
    var theme: String? = nil
}

struct UsageState: Codable, Equatable {
    var consent: Bool? = nil
    var installId: String? = nil
    var days: [String: UsageDay] = [:]
}

let usageThemes: Set<String> = ["glass", "terminal"]
let usageSendDays = 14
let usageKeepDays = 30

func sidechatSupportFolder(home: String) -> String { home + "/Library/Application Support/Sidechat" }

final class UsageStore {
    let folder: String
    private var path: String { folder + "/usage.json" }

    init(folder: String) { self.folder = folder }

    // A missing or unreadable file is an empty state; the next write replaces it.
    func read() -> UsageState {
        guard let data = FileManager.default.contents(atPath: path) else { return UsageState() }
        return (try? JSONDecoder().decode(UsageState.self, from: data)) ?? UsageState()
    }

    // The host and the installer can both write, so every change reads, edits and replaces the file under one lock.
    @discardableResult
    func update(_ change: (inout UsageState) -> Void) -> UsageState {
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let lock = open(folder + "/usage.lock", O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        if lock >= 0 { flock(lock, LOCK_EX) }
        defer { if lock >= 0 { flock(lock, LOCK_UN); close(lock) } }
        var state = read()
        let before = state
        change(&state)
        // Nothing changed means nothing to write, so a host without consent never leaves a file behind.
        guard state != before else { return state }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(state), (try? data.write(to: URL(fileURLWithPath: path), options: .atomic)) != nil {
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        }
        return state
    }

    // Counts only after consent.
    func count(today: String, _ change: (inout UsageDay) -> Void) {
        update { state in
            guard state.consent == true else { return }
            change(&state.days[today, default: UsageDay()])
        }
    }

    // The first consent makes the install ID. Turning consent off drops the numbers but keeps the ID,
    // which a user needs to ask for numbers already sent to be deleted.
    func settings(consent: Bool?, theme: String?, today: String, newId: () -> String) -> UsageState {
        update { state in
            if let consent {
                state.consent = consent
                if consent, state.installId == nil { state.installId = newId() }
                if !consent { state.days = [:] }
            }
            if let theme, usageThemes.contains(theme), state.consent == true { state.days[today, default: UsageDay()].theme = theme }
        }
    }
}

func usageSettingsValid(_ params: [String: Any]) -> Bool {
    guard Set(params.keys).isSubset(of: ["consent", "theme"]) else { return false }
    if let consent = params["consent"] {
        guard let number = consent as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return false }
    }
    if let theme = params["theme"] { guard let name = theme as? String, usageThemes.contains(name) else { return false } }
    return true
}

// A usage day runs from midnight to midnight in Korea wherever the Mac is set, so every install counts the same day
// and the sheet reads in KST (spec 7.10).
let usageCalendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
    return calendar
}()

func usageDate(_ date: Date = Date(), calendar: Calendar = usageCalendar) -> String {
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
}

private func daysBetween(_ earlier: String, _ later: String) -> Int? {
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    format.timeZone = TimeZone(identifier: "UTC")
    format.dateFormat = "yyyy-MM-dd"
    guard let a = format.date(from: earlier), let b = format.date(from: later) else { return nil }
    return Int((b.timeIntervalSince(a) / 86_400).rounded())
}

func prunedDays(_ days: [String: UsageDay], today: String) -> [String: UsageDay] {
    days.filter { (daysBetween($0.key, today) ?? Int.max) <= usageKeepDays }
}

// Finished days with any numbers, oldest first, at most usageSendDays of the most recent ones.
func daysToSend(_ state: UsageState, today: String) -> [String] {
    guard state.consent == true, state.installId != nil else { return [] }
    let ready = prunedDays(state.days, today: today).filter { day in
        day.key < today && day.value.panelOpens + day.value.roomOpens + day.value.messagesSent > 0
    }
    return Array(ready.keys.sorted().suffix(usageSendDays))
}

func usagePayload(installId: String, date: String, appVersion: String, day: UsageDay) -> [String: Any] {
    ["installId": installId, "date": date, "appVersion": appVersion, "panelOpens": day.panelOpens,
     "roomOpens": day.roomOpens, "messagesSent": day.messagesSent, "theme": day.theme ?? "glass"]
}

// Sends each finished day once; a day leaves the file only after the receiver accepted it, and the first failure stops the run.
func sendPendingUsage(_ store: UsageStore, today: String, appVersion: String, post: ([String: Any]) -> Bool) {
    let state = store.update { $0.days = prunedDays($0.days, today: today) }
    guard let installId = state.installId else { return }
    for date in daysToSend(state, today: today) {
        guard let day = state.days[date], post(usagePayload(installId: installId, date: date, appVersion: appVersion, day: day)) else { return }
        store.update { $0.days[date] = nil }
    }
}

// Posts one day to the Apps Script receiver and accepts only its {"ok": true}.
func postUsage(_ payload: [String: Any], to endpoint: URL, timeout: TimeInterval = 15) -> Bool {
    guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return false }
    var request = URLRequest(url: endpoint, timeoutInterval: timeout)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = body
    let done = DispatchSemaphore(value: 0)
    var accepted = false
    URLSession(configuration: .ephemeral).dataTask(with: request) { data, _, _ in
        if let data, let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { accepted = reply["ok"] as? Bool == true }
        done.signal()
    }.resume()
    _ = done.wait(timeout: .now() + timeout + 1)
    return accepted
}
