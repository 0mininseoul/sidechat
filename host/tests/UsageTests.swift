import Foundation

enum UsageTests {
    static func run() throws {
        // Days follow Korean time whatever zone the Mac is set to: 00:30 KST is already the next day.
        let saved = NSTimeZone.default
        NSTimeZone.default = TimeZone(identifier: "America/Los_Angeles")!
        let midnight = ISO8601DateFormatter().date(from: "2026-11-03T15:30:00Z")!
        ParserTests.check(usageDate(midnight) == "2026-11-04", "a usage day starts at midnight in Korea")
        ParserTests.check(usageDate(midnight.addingTimeInterval(-3_600)) == "2026-11-03", "the hour before still counts for the day before")
        NSTimeZone.default = saved

        let folder = NSTemporaryDirectory() + "sidechat-usage-\(getpid())-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let store = UsageStore(folder: folder)
        ParserTests.check(store.read() == UsageState(), "a missing file is an empty state")

        store.count(today: "2026-11-03") { $0.panelOpens += 1 }
        ParserTests.check(store.read().days.isEmpty, "nothing is counted before consent")
        ParserTests.check(!FileManager.default.fileExists(atPath: folder + "/usage.json"), "nothing is written before consent")

        var ids = 0
        let next = { () -> String in ids += 1; return "00000000-0000-4000-8000-00000000000\(ids)" }
        let on = store.settings(consent: true, theme: "terminal", today: "2026-11-03", newId: next)
        ParserTests.check(on.consent == true && on.installId == "00000000-0000-4000-8000-000000000001", "consent creates one install ID")
        ParserTests.check(on.days["2026-11-03"]?.theme == "terminal", "the theme is kept for the day")
        _ = store.settings(consent: true, theme: nil, today: "2026-11-03", newId: next)
        ParserTests.check(store.read().installId == "00000000-0000-4000-8000-000000000001" && ids == 1, "consent again keeps the install ID")

        store.count(today: "2026-11-03") { $0.panelOpens += 1 }
        store.count(today: "2026-11-03") { $0.roomOpens += 1 }
        store.count(today: "2026-11-03") { $0.messagesSent += 3 }
        let day = store.read().days["2026-11-03"]
        ParserTests.check(day == UsageDay(panelOpens: 1, roomOpens: 1, messagesSent: 3, theme: "terminal"), "events add to today's numbers")

        let text = (try? String(contentsOfFile: folder + "/usage.json", encoding: .utf8)) ?? ""
        ParserTests.check(!text.contains("title") && !text.contains("preview") && text.contains("\"panelOpens\""), "the file holds numbers only")
        let mode = (try? FileManager.default.attributesOfItem(atPath: folder + "/usage.json")[.posixPermissions] as? Int) ?? 0
        ParserTests.check(mode == 0o600, "only the user can read the file")

        try? "{broken".write(toFile: folder + "/usage.json", atomically: true, encoding: .utf8)
        ParserTests.check(store.read() == UsageState(), "a broken file reads as an empty state")

        var state = UsageState(consent: true, installId: "i", days: [
            "2026-09-20": UsageDay(panelOpens: 1), "2026-10-31": UsageDay(panelOpens: 2), "2026-11-01": UsageDay(),
            "2026-11-02": UsageDay(roomOpens: 1), "2026-11-03": UsageDay(messagesSent: 1),
        ])
        ParserTests.check(daysToSend(state, today: "2026-11-03") == ["2026-10-31", "2026-11-02"], "only earlier days with numbers go, oldest first")
        state.days = Dictionary(uniqueKeysWithValues: (1...20).map { (String(format: "2026-10-%02d", $0), UsageDay(panelOpens: 1)) })
        ParserTests.check(daysToSend(state, today: "2026-11-03") == (7...20).map { String(format: "2026-10-%02d", $0) }, "at most fourteen days go at once")
        ParserTests.check(prunedDays(["2026-09-20": UsageDay(panelOpens: 1), "2026-10-05": UsageDay(panelOpens: 1)], today: "2026-11-03").keys.sorted() == ["2026-10-05"], "days older than thirty are dropped")
        ParserTests.check(daysToSend(UsageState(consent: false, installId: "i", days: ["2026-11-01": UsageDay(panelOpens: 1)]), today: "2026-11-03").isEmpty, "nothing goes without consent")

        let payload = usagePayload(installId: "i", date: "2026-11-02", appVersion: "0.1.3", day: UsageDay(panelOpens: 4, roomOpens: 2, messagesSent: 1, theme: nil))
        ParserTests.check(Set(payload.keys) == ["installId", "date", "appVersion", "panelOpens", "roomOpens", "messagesSent", "theme"], "the payload carries exactly the items in spec 7.10")
        ParserTests.check(payload["theme"] as? String == "glass" && payload["panelOpens"] as? Int == 4, "a day without a reported theme goes as the default theme")

        let sending = UsageStore(folder: folder + "-send")
        defer { try? FileManager.default.removeItem(atPath: folder + "-send") }
        _ = sending.settings(consent: true, theme: nil, today: "2026-11-01", newId: { "id-1" })
        sending.count(today: "2026-11-01") { $0.panelOpens += 1 }
        sending.count(today: "2026-11-02") { $0.roomOpens += 1 }
        sending.count(today: "2026-11-03") { $0.messagesSent += 1 }
        var posted: [String] = []
        sendPendingUsage(sending, today: "2026-11-03", appVersion: "0.1.3") { posted.append($0["date"] as! String); return posted.count < 2 }
        ParserTests.check(posted == ["2026-11-01", "2026-11-02"], "days go in order and sending stops at the first failure")
        ParserTests.check(sending.read().days.keys.sorted() == ["2026-11-02", "2026-11-03"], "only the day that went through is removed")

        let off = sending.settings(consent: false, theme: "glass", today: "2026-11-03", newId: { "unused" })
        ParserTests.check(off.consent == false && off.days.isEmpty && off.installId == "id-1", "turning consent off drops the numbers and keeps the ID for deletion requests")
        ParserTests.check(usageSettingsValid(["consent": true, "theme": "glass"]) && usageSettingsValid([:]), "known settings pass")
        ParserTests.check(!usageSettingsValid(["consent": 1]) && !usageSettingsValid(["theme": "dark"]) && !usageSettingsValid(["name": "x"]), "numbers for consent, unknown themes and unknown keys fail")
    }
}
