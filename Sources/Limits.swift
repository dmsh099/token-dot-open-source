import Foundation

enum Meter: String, Codable { case limits, tokens }

struct Allowance: Equatable, Codable {
    var fraction: Double
    var minutes: Int
    var reset: Date?

    var period: String {
        if minutes == 10080 { return "Weekly" }
        if minutes == 1440 { return "Daily" }
        if minutes % 60 == 0 { return "\(minutes / 60)h" }
        return "\(minutes)m"
    }
    var percent: String {
        if fraction > 0 && fraction < 0.005 { return "<1%" }
        if fraction < 1 && fraction >= 0.995 { return ">99%" }
        return Format.percent(fraction)
    }
    func countdown(at now: Date = Date()) -> String {
        guard let reset else { return "—" }
        let m = Int(ceil((reset.timeIntervalSince(now) - 0.001) / 60))
        if m <= 0 { return "Due" }
        if m >= 1440 { return "\(m/1440)d \((m/60)%24)h" }
        if m >= 60 { return "\(m/60)h \(m%60)m" }
        return "\(m)m"
    }
}

struct Limits: Equatable, Codable {
    var source: String
    var windows: [Allowance]
    var checked = Date()
    var lowest: Allowance? { windows.min { $0.fraction < $1.fraction } }
    func current(at now: Date = Date()) -> Limits? {
        guard now.timeIntervalSince(checked) < 900 else { return nil }
        var active = self
        active.windows.removeAll { ($0.reset ?? .distantFuture) <= now }
        return active.windows.isEmpty ? nil : active
    }
}

extension Logo {
    var dashboard: URL {
        let url: String
        switch self {
        case .codex: url = "https://chatgpt.com/codex/settings/usage"
        case .claude: url = "https://claude.ai/settings/usage"
        case .antigravity: url = "https://antigravity.google/docs/cli/commands/usage/"
        }
        return URL(string: url)!
    }
    var localTool: String? {
        switch self {
        case .codex: return "codex"
        case .antigravity: return "agy"
        default: return nil
        }
    }
}

enum QuotaParser {
    typealias Object = [String: Any]
    static func codex(_ result: Object) -> Limits? {
        let map = result["rateLimitsByLimitId"] as? Object
        guard let root = (map?["codex"] ?? result["rateLimits"]) as? Object,
              (root["limitId"] as? String ?? "codex") == "codex" else { return nil }
        let windows = ["primary", "secondary"].compactMap { key -> Allowance? in
            guard let value = root[key] as? Object,
                  let used = value["usedPercent"] as? Double, (0...100).contains(used),
                  let period = value["windowDurationMins"] as? Int, period > 0 else { return nil }
            let epoch = value["resetsAt"] as? Double
            return Allowance(fraction: (100-used)/100, minutes: period, reset: epoch.map(Date.init(timeIntervalSince1970:)))
        }
        guard !windows.isEmpty else { return nil }
        return Limits(source: "Codex", windows: windows.sorted { $0.minutes < $1.minutes })
    }
    static func antigravity(_ response: Object) -> Limits? {
        guard let command = response["command"] as? Object, let data = command["data"] as? Object,
              let groups = data["groups"] as? [Object] else { return nil }
        let date = ISO8601DateFormatter()
        let precise = ISO8601DateFormatter()
        precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var buckets = [Int: Allowance]()
        for group in groups {
            guard let rows = group["buckets"] as? [Object] else { continue }
            let windows = rows.compactMap { value -> Allowance? in
                guard let id = value["id"] as? String, id.hasPrefix("gemini-"),
                      let fraction = value["remaining_fraction"] as? Double, (0...1).contains(fraction),
                      let period = value["window"] as? String, ["5h","weekly"].contains(period) else { return nil }
                let reset = (value["reset_time"] as? String).flatMap { date.date(from: $0) ?? precise.date(from: $0) }
                return Allowance(fraction: fraction, minutes: period == "5h" ? 300 : 10080, reset: reset)
            }
            for item in windows where item.fraction < (buckets[item.minutes]?.fraction ?? 2) {
                buckets[item.minutes] = item
            }
        }
        guard !buckets.isEmpty else { return nil }
        return Limits(source: "Antigravity", windows: buckets.values.sorted { $0.minutes < $1.minutes })
    }
}

// Use the providers' own signed-in clients. No prompts, model requests, or
// access to auth files. Bound both wait time and response size.
enum QuotaCommand {
    static func executable(_ tool: String) -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for dir in [home + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", home + "/.codex/bin"] {
            let url = URL(fileURLWithPath: dir).appendingPathComponent(tool)
            if FileManager.default.isExecutableFile(atPath: url.path) { return url }
        }
        return nil
    }
    static func read(_ logo: Logo) -> Limits? {
        guard let name = logo.localTool, let url = executable(name) else { return nil }
        let proc = Process()
        let input = Pipe(), output = Pipe()
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        proc.executableURL = url
        proc.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        proc.arguments = logo == .codex ? ["app-server", "--listen", "stdio://"] : ["usage", "--json"]
        proc.standardInput = input
        proc.standardOutput = output
        proc.standardError = FileHandle.nullDevice
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = url.deletingLastPathComponent().path + ":/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        proc.environment = env
        do {
            try proc.run()
            let timeout = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now()+15, execute: timeout)
            defer {
                timeout.cancel()
                try? input.fileHandleForWriting.close()
                if proc.isRunning { proc.terminate() }
                try? output.fileHandleForReading.close()
            }
            let reader = output.fileHandleForReading
            var buffer = Data()
            if logo == .antigravity {
                while let chunk = try reader.read(upToCount: 65536), !chunk.isEmpty {
                    buffer.append(chunk)
                    if buffer.count > 2_000_000 { return nil }
                }
                guard let root = try JSONSerialization.jsonObject(with: buffer) as? QuotaParser.Object else { return nil }
                return QuotaParser.antigravity(root)
            }
            func send(_ line: String) throws {
                try input.fileHandleForWriting.write(contentsOf: Data((line+"\n").utf8))
            }
            try send(#"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"token_dot","title":"Token Dot","version":"1.0"}}}"#)
            while true {
                let chunk = reader.availableData
                guard !chunk.isEmpty else { break }
                buffer.append(chunk)
                guard buffer.count < 2_000_000 else { return nil }
                while let eol = buffer.firstIndex(of: 10) {
                    let line = buffer[..<eol]
                    buffer.removeSubrange(...eol)
                    guard let item = try? JSONSerialization.jsonObject(with: line) as? QuotaParser.Object,
                          let id = item["id"] as? Int else { continue }
                    guard let result = item["result"] as? QuotaParser.Object else { return nil }
                    if id == 1 {
                        try send(#"{"method":"initialized"}"#)
                        try send(#"{"id":2,"method":"account/rateLimits/read"}"#)
                    } else if id == 2 { return QuotaParser.codex(result) }
                }
            }
        } catch { return nil }
        return nil
    }
}
