import Foundation
import SQLite3

// All reads happen off the main actor. Only aggregate counts and
// source names cross back to the UI. No credentials or network access needed.
actor LiveFeed {
    private let home: URL
    private var files: [URL: Session] = [:]
    private var day: Date?
    private let dates = ISO8601DateFormatter()
    private let seconds = ISO8601DateFormatter()

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home
        dates.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    }
    private struct Session {
        var offset: UInt64 = 0
        var length = 0
        var modified = Date.distantPast
        var previous: Tokens?
        var codex = Tokens()
        var claude: [String: Tokens] = [:]
    }

    func read(now: Date = Date()) -> Feed {
        let start = Calendar.current.startOfDay(for: now)
        if day != start { files.removeAll(); day = start }
        var feed = Feed()
        readT3(start: start, now: now, feed: &feed)
        var codex = Tokens()
        var claude: [String: Tokens] = [:]
        var present = Set<URL>()
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        for (folder, isCodex) in [(".codex/sessions", true), (".claude/projects", false)] {
            let root = home.appendingPathComponent(folder)
            guard let paths = fm.enumerator(at: root, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]) else { continue }
            for case let file as URL in paths where file.pathExtension == "jsonl" {
                guard let attrs = try? file.resourceValues(forKeys: keys),
                      attrs.isRegularFile == true, let modified = attrs.contentModificationDate,
                      modified >= start, let length = attrs.fileSize else { continue }
                present.insert(file)
                var session = files[file] ?? Session()
                if session.length != length || session.modified != modified {
                    if length <= session.length { session = Session() }
                    do {
                        try consume(file, session: &session, codex: isCodex, start: start, now: now)
                        session.length = length
                        session.modified = modified
                        files[file] = session
                    } catch {
                        feed.message = "Some local sessions could not be read."
                        continue
                    }
                }
                codex = codex + session.codex
                claude.merge(session.claude) { a,b in a.total > b.total ? a : b }
            }
        }
        files = files.filter { present.contains($0.key) }
        // T3 can wrap the same CLI sessions. Prefer the native counts when present.
        if codex.total > 0 {
            feed.usage[.codex] = codex
            feed.sources[.codex] = "Codex"
        }
        if !claude.isEmpty {
            feed.usage[.claude] = claude.values.reduce(Tokens(), +)
            feed.sources[.claude] = "Claude Code"
        }
        return feed
    }

    private func consume(_ file: URL, session: inout Session, codex: Bool, start: Date, now: Date) throws {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        try handle.seek(toOffset: session.offset)
        var buffer = Data()
        while let chunk = try handle.read(upToCount: 128 * 1024), !chunk.isEmpty {
            buffer.append(chunk)
            while let end = buffer.firstIndex(of: 10) {
                let line = buffer[..<end]
                session.offset += UInt64(line.count+1)
                if !codex || line.range(of: Data("\"token_count\"".utf8)) != nil {
                    parse(line, session: &session, codex: codex, start: start, now: now)
                }
                buffer.removeSubrange(...end)
            }
        }
        // A writer may still be appending the last line. Read it again next time.
    }

    private typealias Object = [String: Any]
    private func parse(_ data: Data, session: inout Session, codex: Bool, start: Date, now: Date) {
        guard let record = try? JSONSerialization.jsonObject(with: data) as? Object,
              let time = record["timestamp"] as? String,
              let date = dates.date(from: time) ?? seconds.date(from: time), date <= now else { return }
        if codex {
            guard record["type"] as? String == "event_msg", let payload = record["payload"] as? Object,
                  payload["type"] as? String == "token_count", let info = payload["info"] as? Object,
                  let total = info["total_token_usage"] as? Object else { return }
            let accumulated = counts(total, cachedKey: "cached_input_tokens", includesCache: true)
            let prior = session.previous
            session.previous = accumulated
            guard date >= start, prior != accumulated else { return }
            if let last = info["last_token_usage"] as? Object {
                session.codex = session.codex + counts(last, cachedKey: "cached_input_tokens", includesCache: true)
            } else if let prior, accumulated.total >= prior.total {
                session.codex = session.codex + Tokens(input: max(0, accumulated.input-prior.input),
                                                      cached: max(0, accumulated.cached-prior.cached),
                                                      output: max(0, accumulated.output-prior.output))
            } else {
                session.codex = session.codex + accumulated
            }
        } else {
            guard date >= start, record["type"] as? String == "assistant",
                  let message = record["message"] as? Object, let id = message["id"] as? String,
                  let usage = message["usage"] as? Object else { return }
            var tokens = counts(usage, cachedKey: "cache_read_input_tokens", includesCache: false)
            tokens.input += safeCount(usage["cache_creation_input_tokens"])
            if tokens.total > (session.claude[id]?.total ?? 0) { session.claude[id] = tokens }
        }
    }
    private func safeCount(_ value: Any?) -> Int { min(1_000_000_000_000, max(0, value as? Int ?? 0)) }
    private func counts(_ raw: Object, cachedKey: String, includesCache: Bool) -> Tokens {
        let input = safeCount(raw["input_tokens"])
        let cached = safeCount(raw[cachedKey])
        return Tokens(input: includesCache ? max(0, input-cached) : input,
                      cached: includesCache ? min(input, cached) : cached, output: safeCount(raw["output_tokens"]))
    }

    private func readT3(start: Date, now: Date, feed: inout Feed) {
        let path = home.appendingPathComponent(".t3/userdata/statev2.sqlite").path
        guard FileManager.default.fileExists(atPath: path) else { return }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            feed.message = "T3 usage is unavailable."
            return
        }
        sqlite3_busy_timeout(db, 300)
        // turnTokenUsage is per completed turn. tokenUsage is a context
        // snapshot, and summing it would misrepresent actual consumption.
        let sql = """
            SELECT lower(coalesce(json_extract(p.payload_json, '$.model'),
                                  json_extract(p.payload_json, '$.turnTokenUsage.models[0]'), '')),
                   lower(json_extract(t.payload_json, '$.driver')),
                   json_extract(p.payload_json, '$.turnTokenUsage.inputTokens'),
                   json_extract(p.payload_json, '$.turnTokenUsage.cachedInputTokens'),
                   json_extract(p.payload_json, '$.turnTokenUsage.outputTokens')
              FROM orchestration_v2_projection_provider_turns p
              JOIN orchestration_v2_projection_provider_threads t ON t.provider_thread_id=p.provider_thread_id
             WHERE p.completed_at >= ? AND p.completed_at <= ?
               AND json_extract(p.payload_json, '$.turnTokenUsage') IS NOT NULL
            """
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            feed.message = "Unable to read this version of T3."
            return
        }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, dates.string(from: start), -1, transient)
        sqlite3_bind_text(statement, 2, dates.string(from: now), -1, transient)
        var result = sqlite3_step(statement)
        while result == SQLITE_ROW {
            defer { result = sqlite3_step(statement) }
            func field(_ i: Int32) -> String { sqlite3_column_text(statement, i).map { String(cString: $0) } ?? "" }
            func count(_ i: Int32) -> Int { min(1_000_000_000_000, max(0, Int(sqlite3_column_int64(statement, i)))) }
            let model = field(0), driver = field(1)
            let logo: Logo
            if model.contains("gemini") && driver == "antigravity" { logo = .antigravity }
            else if model.contains("claude") || driver == "claudeagent" { logo = .claude }
            else if model.contains("gpt") || ["o1", "o3", "o4"].contains(String(model.prefix(2))) || driver == "codex" { logo = .codex }
            else { continue }
            let input = count(2), cached = count(3)
            // A cache count above the reported input indicates disjoint fields.
            let turn = Tokens(input: input < cached ? input : input-cached, cached: cached, output: count(4))
            guard turn.total > 0 else { continue }
            feed.usage[logo] = (feed.usage[logo] ?? Tokens()) + turn
            feed.sources[logo] = "T3 Code"
        }
        if result != SQLITE_DONE { feed.message = "T3 usage may be incomplete." }
    }
}
