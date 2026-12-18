import AppKit
import SwiftUI
import SQLite3

@main struct Checks {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        var prefs = Preferences()
        prefs.mode = .demo
        let rows = prefs.accounts(feed: Feed())
        precondition(rows.map(\.name) == ["Codex", "Claude", "Antigravity"])
        precondition(rows.map(\.percent) == ["21%", "73%", "52%"])
        precondition(rows.map { Format.euro($0.spent) } == ["€0.58", "€2.44", "€2.60"])
        precondition(rows.map { Format.euro($0.left) } == ["€2.19", "€0.89", "€2.39"])
        precondition(Format.compact(999_960) == "1M")
        var legacy = try JSONSerialization.jsonObject(with: JSONEncoder().encode(prefs)) as! [String:Any]
        for key in ["demo", "manual", "livePlans"] {
            var rows = legacy[key] as! [[String:Any]]
            var other = rows[0]
            other["logo"] = 3
            rows.append(other)
            legacy[key] = rows
        }
        legacy["linked"] = [1,3]
        let migrated = try JSONDecoder().decode(Preferences.self, from: Preferences.migrate(JSONSerialization.data(withJSONObject: legacy)))
        precondition(migrated.demo.count == 3 && migrated.livePlans.count == 3 && migrated.linked == [.claude])
        var other = prefs
        other.period = .week
        precondition(other.accounts(feed: Feed())[1].percent == "55%")
        other.mode = .manual
        other.manual[0].plan.budget = 1
        other.manual[0].tokens = Tokens(input: 2_000_000)
        let loaded = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(other))
        let over = loaded.accounts(feed: Feed())[0]
        precondition(over.used == 2 && over.left == 0)
        other.mode = .live
        precondition(other.accounts(feed: Feed()).allSatisfy { $0.percent == "—" })
        print("PASS · three providers, budgets, demo periods, overages, serialization and missing data")
        try checkQuotas()
        try await checkFeed()
        checkWidget()
        if CommandLine.arguments.contains("--local") {
            let reader = LiveFeed()
            let local = await reader.read()
            print("Local sources found:", local.sources.values.sorted(), local.message)
            for logo in [Logo.codex, .antigravity] {
                let result = QuotaCommand.read(logo)
                print(logo.title, result?.windows.map { $0.period + " left " + $0.percent } ?? ["unavailable"])
            }
        }
    }

    static func checkFeed() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        for dir in [".t3/userdata", ".codex/sessions/2026", ".claude/projects/local"] {
            try fm.createDirectory(at: root.appendingPathComponent(dir), withIntermediateDirectories: true)
        }
        let codex = root.appendingPathComponent(".codex/sessions/2026/test.jsonl")
        let claude = root.appendingPathComponent(".claude/projects/local/test.jsonl")
        let date = ISO8601DateFormatter()
        date.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let now = Calendar.current.startOfDay(for: Date()).addingTimeInterval(3600)
        let time = date.string(from: now.addingTimeInterval(-1))
        func tokenEvent(_ total: Int) -> String {
            """
            {"timestamp":"\(time)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":\(total)},"last_token_usage":{"input_tokens":123,"cached_input_tokens":23,"output_tokens":44}}}}
            """ + "\n"
        }
        let next = tokenEvent(246)
        try (tokenEvent(123)+tokenEvent(123)+"invalid\n"+next.prefix(60)).write(to: codex, atomically: true, encoding: .utf8)
        let message = """
        {"timestamp":"\(time)","type":"assistant","message":{"id":"msg1","usage":{"input_tokens":30,"cache_creation_input_tokens":5,"cache_read_input_tokens":100,"output_tokens":10}}}
        """ + "\n"
        let yesterday = message.replacingOccurrences(of: time, with: date.string(from: now.addingTimeInterval(-86400))).replacingOccurrences(of: "msg1", with: "other")
        try (message+message+yesterday).write(to: claude, atomically: true, encoding: .utf8)
        var db: OpaquePointer?
        precondition(sqlite3_open(root.appendingPathComponent(".t3/userdata/statev2.sqlite").path, &db) == SQLITE_OK)
        let sql = """
        CREATE TABLE orchestration_v2_projection_provider_threads(provider_thread_id TEXT,payload_json TEXT);
        CREATE TABLE orchestration_v2_projection_provider_turns(provider_thread_id TEXT,completed_at TEXT,payload_json TEXT);
        INSERT INTO orchestration_v2_projection_provider_threads VALUES ('g','{"driver":"antigravity"}'),('x','{"driver":"cursor"}'),('c','{"driver":"codex"}');
        INSERT INTO orchestration_v2_projection_provider_turns VALUES
        ('g','\(time)','{"model":"gemini-4-neon","turnTokenUsage":{"inputTokens":900,"cachedInputTokens":500,"outputTokens":80}}'),
        ('x','\(time)','{"model":"other","turnTokenUsage":{"inputTokens":10,"outputTokens":20}}'),
        ('x','\(time)','{"model":"other","tokenUsage":{"inputTokens":1000}}'),
        ('c','\(time)','{"model":"gpt","turnTokenUsage":{"inputTokens":100}}');
        """
        precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(db)
        let reader = LiveFeed(home: root)
        let feed = await reader.read(now: now)
        precondition(feed.usage[.codex] == Tokens(input: 100, cached: 23, output: 44), "Test counts: \(feed.usage)")
        precondition(feed.usage[.claude] == Tokens(input: 35, cached: 100, output: 10))
        precondition(feed.usage[.antigravity] == Tokens(input: 400, cached: 500, output: 80))
        precondition(feed.usage.count == 3)
        let handle = try FileHandle(forWritingTo: codex)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(next.dropFirst(60).utf8))
        try handle.close()
        let more = await reader.read(now: now)
        precondition(more.usage[.codex]?.total == 334)
        let unchanged = await reader.read(now: now)
        precondition(unchanged.usage == more.usage)
        let tomorrow = await reader.read(now: Calendar.current.date(byAdding: .day, value: 1, to: now)!)
        precondition(tomorrow.usage.isEmpty)
        print("PASS · incremental logs, cache counts, duplicates, partial writes, midnight, T3 and CLI overlap")
    }

    @MainActor static func checkWidget() {
        let rect = CGRect(x: 0, y: 0, width: 410, height: 672)
        let panel = EdgePanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let view = WidgetView(frame: rect)
        panel.contentView = view
        func render(_ name: String, overlay: NSView? = nil) {
            snapshot(".build/\(name).png", widget: view, timestamp: CACurrentMediaTime()+1, overlay: overlay)
        }
        render("dot")
        precondition(!panel.canBecomeKey)
        view.updatePointer(CGPoint(x: 100, y: 336))
        precondition(!view.expanded && panel.ignoresMouseEvents)
        view.updatePointer(CGPoint(x: 407, y: 336))
        precondition(view.expanded && !panel.ignoresMouseEvents)
        render("rail")
        for i in Logo.allCases.indices {
            let y = 230 + i*106
            view.updatePointer(CGPoint(x: 376, y: y))
            precondition(view.selection == i)
            if i == 2 { view.togglePin(i) }
            let path = view.shape(at: CACurrentMediaTime()+1)
            precondition(path.contains(CGPoint(x: 215, y: y)) && !path.contains(CGPoint(x: 90, y: y)))
            for j in Logo.allCases.indices where j != i { precondition(!path.contains(CGPoint(x: 215, y: 230+j*106))) }
            render("model-\(i)")
        }
        precondition(view.pinned == 2)
        view.togglePin(2)
        precondition(view.pinned == nil)
        panel.editing = true
        precondition(panel.canBecomeKey)
        var prefs = Preferences()
        prefs.meter = .tokens
        prefs.mode = .demo
        prefs.label = .percent
        let draft = Draft(prefs, feed: Feed())
        let host = NSHostingView(rootView: SettingsView(draft: draft))
        host.sizingOptions = []
        view.showSettings(host)
        host.alphaValue = 1
        host.layoutSubtreeIfNeeded()
        render("sidebar", overlay: host)
        draft.costs = true
        host.layoutSubtreeIfNeeded()
        render("costs", overlay: host)
        view.dismiss()
        let end = Date().addingTimeInterval(13200)
        let short = Allowance(fraction: 0.56, minutes: 300, reset: end)
        let week = Allowance(fraction: 0.91, minutes: 10080, reset: end.addingTimeInterval(172800))
        let plans: [Logo: Limits] = [.codex: Limits(source: "Codex", windows: [short,week]),
                                     .antigravity: Limits(source: "Antigravity", windows: [week])]
        view.limitsMode = true
        view.accounts = Preferences().subscribedRows(plans)
        view.setExpanded(true)
        view.select(0)
        render("remaining")
        let planDraft = Draft(Preferences(), feed: Feed())
        planDraft.readings = plans
        let planHost = NSHostingView(rootView: SettingsView(draft: planDraft))
        planHost.sizingOptions = []
        view.showSettings(planHost)
        planHost.alphaValue = 1
        planHost.layoutSubtreeIfNeeded()
        render("limits", overlay: planHost)
        view.dismiss()
        precondition(!view.expanded && !view.showingSettings)
        print("PASS · hover, click-through state, selection, pin, all three silhouettes, drawer, dismiss")
    }
}
