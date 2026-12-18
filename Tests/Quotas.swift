import Foundation

func checkQuotas() throws {
    let now = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
    let seconds = now.addingTimeInterval(3600).timeIntervalSince1970
    let primary: [String: Any] = ["usedPercent": 22.0, "windowDurationMins": 300, "resetsAt": seconds]
    let weekly: [String: Any] = ["usedPercent": 65.0, "windowDurationMins": 10080, "resetsAt": seconds+80000]
    let codex = QuotaParser.codex(["rateLimitsByLimitId": ["codex": ["primary": primary, "secondary": weekly]]])!
    precondition(codex.lowest?.percent == "35%")
    precondition(codex.windows[0].countdown(at: now) == "1h 0m")
    precondition(codex.current(at: now.addingTimeInterval(901)) == nil)
    precondition(QuotaParser.codex(["rateLimits": ["limitId": "another", "primary": primary]]) == nil)
    let buckets: [[String: Any]] = [
        ["id": "gemini-weekly", "remaining_fraction": 0.82, "window": "weekly"],
        ["id": "gemini-5h", "remaining_fraction": 0.14, "window": "5h"],
        ["id": "3p-5h", "remaining_fraction": 0.02, "window": "5h"]
    ]
    let gemini = QuotaParser.antigravity(["command": ["data": ["groups": [["buckets": buckets]]]]])!
    precondition(gemini.windows.map(\.percent) == ["14%", "82%"])
    let claude = DashboardParser.parse(["Current session", "25% used", "Weekly limits", "All models", "15% used",
                                        "Extra usage", "100% used"], for: .claude)!
    precondition(claude.windows.map(\.percent) == ["75%", "85%"])
    precondition(DashboardParser.isUsagePage(URL(string: "https://claude.ai/new#settings/usage")))
    precondition(!DashboardParser.isUsagePage(URL(string: "https://claude.ai/login#settings/usage")))
    precondition(!DashboardParser.isUsagePage(URL(string: "https://example.com/new#settings/usage")))
    let currentClaude = DashboardParser.parse(["Current session 4% used", "This week 1% used",
                                               "Claude Duet credit", "99% used"], for: .claude)
    precondition(currentClaude?.windows.map(\.percent) == ["96%", "99%"])
    let prefixed = DashboardParser.parse(["Weekly pool", "Remaining: 88%"], for: .claude)!
    precondition(prefixed.lowest?.percent == "88%")
    precondition(DashboardParser.parse(["Weekly usage","Prepaid credit","95% left"], for: .claude) == nil)
    precondition(DashboardParser.parse(["Weekly usage", "110% used"], for: .claude) == nil)
    precondition(DashboardParser.parse(["Welcome", "30% used"], for: .claude) == nil)
    let mixed = Limits(source: "Test", windows: [
        Allowance(fraction: 0.01, minutes: 300, reset: now),
        Allowance(fraction: 0.62, minutes: 10080, reset: now.addingTimeInterval(10000))
    ])
    precondition(mixed.current(at: now)?.lowest?.percent == "62%")
    let extra = [["id": "gemini-subgroup", "remaining_fraction": 0.12, "window": "5h"]] as [[String: Any]]
    let groups = [["buckets": buckets], ["buckets": extra]]
    let aggregate = QuotaParser.antigravity(["command": ["data": ["groups": groups]]])
    precondition(aggregate?.windows.map(\.percent) == ["12%", "82%"])
    let old = try JSONDecoder().decode(Preferences.self, from: Data(#"{"label":"Percent","mode":"Manual"}"#.utf8))
    precondition(old.mode == .manual && old.label == .percent && old.meter == .limits)
    var prefs = Preferences()
    precondition(prefs.meter == .limits && prefs.label == .tokens)
    let readings: [Logo: Limits] = [.codex: codex, .antigravity: gemini]
    let rows = prefs.subscribedRows(readings)
    precondition(rows.map(\.percent) == ["35%", "—", "14%"])
    precondition(rows[0].ringFraction == 0.35 && rows[1].ringFraction == 0)
    prefs.manualLimits[.claude] = Limits(source: "Manual", windows: [
        Allowance(fraction: 0.65, minutes: 10080, reset: now.addingTimeInterval(30))
    ])
    let copy = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(prefs))
    precondition(copy.subscribedRows(readings, at: now)[1].percent == "65%")
    precondition(copy.subscribedRows(readings, at: now.addingTimeInterval(31))[1].percent == "—")
    print("PASS · remaining quota, minimum window, timer, scope, manual expiry, Claude dashboard fixtures")
}
