import Foundation

enum RingLabel: String, Codable, CaseIterable {
    case percent = "Percent", money = "€ and %", tokens = "Tokens"
}
enum UsageMode: String, Codable, CaseIterable {
    case demo = "Demo", manual = "Manual", live = "Live feed"
}
enum Period: String, Codable, CaseIterable {
    case today = "Today", week = "Last 7 days", month = "Last 30 days"
    var days: Int { self == .today ? 1 : self == .week ? 7 : 30 }
}
enum Logo: Int, Codable, CaseIterable {
    case codex, claude, antigravity
    var title: String {
        switch self {
        case .codex: return "Codex"
        case .claude: return "Claude"
        case .antigravity: return "Antigravity"
        }
    }
}

struct Tokens: Codable, Equatable {
    // Input excludes cache hits. Output includes reasoning tokens.
    var input = 0
    var cached = 0
    var output = 0
    var total: Int { input + cached + output }
    static func + (a: Self, b: Self) -> Self {
        Self(input: a.input+b.input, cached: a.cached+b.cached, output: a.output+b.output)
    }
}

struct Rates: Codable, Equatable {
    var input: Double
    var cached: Double
    var output: Double

    func cost(_ usage: Tokens) -> Double {
        (Double(usage.input) * input + Double(usage.cached) * cached + Double(usage.output) * output) / 1_000_000
    }

    static func example(_ logo: Logo) -> Rates {
        switch logo {
        case .codex: return Rates(input: 1, cached: 0.1, output: 4)
        case .claude: return Rates(input: 2, cached: 0.2, output: 8)
        case .antigravity: return Rates(input: 0.5, cached: 0.05, output: 2)
        }
    }
}

struct Plan: Codable, Equatable {
    var budget: Double
    var rates: Rates
}

struct Account: Codable, Equatable {
    var name: String { logo.title }
    var logo: Logo
    var tokens: Tokens
    var plan: Plan
    var available = true
    var quota: Limits?
    var spent: Double { plan.rates.cost(tokens) }
    var left: Double { max(0, plan.budget - spent) }
    var used: Double { plan.budget > 0 ? spent / plan.budget : 0 }
    var ringFraction: Double { quota?.lowest?.fraction ?? (available ? used : 0) }
    var percent: String { quota?.lowest?.percent ?? (available ? Format.percent(used) : "—") }

    static let samples = [
        Account(logo: .codex, tokens: Tokens(input: 29_000, output: 7_250),
                plan: Plan(budget: 2.77, rates: Rates(input: 10, cached: 1, output: 40))),
        Account(logo: .claude, tokens: Tokens(input: 61_000, output: 15_250),
                plan: Plan(budget: 3.33, rates: Rates(input: 20, cached: 2, output: 80))),
        Account(logo: .antigravity, tokens: Tokens(input: 260_000, output: 65_000),
                plan: Plan(budget: 4.99, rates: Rates(input: 5, cached: 0.5, output: 20)))
    ]
}

struct Feed {
    var usage: [Logo: Tokens] = [:]
    var sources: [Logo: String] = [:]
    var message = ""
}

struct Preferences: Codable {
    var meter = Meter.limits
    var manualLimits: [Logo: Limits] = [:]
    var linked = Set<Logo>()
    func subscribedRows(_ readings: [Logo: Limits], at now: Date = Date()) -> [Account] {
        Logo.allCases.map { logo in
            var reading = readings[logo]?.current(at: now)
            if let manual = manualLimits[logo] {
                reading = manual
                reading?.windows.removeAll { ($0.reset ?? .distantPast) <= now }
                if reading?.windows.isEmpty == true { reading = nil }
            }
            return Account(logo: logo, tokens: Tokens(), plan: livePlans[logo.rawValue],
                           available: reading != nil, quota: reading)
        }
    }
    var label = RingLabel.tokens
    var mode = UsageMode.live
    var period = Period.today
    var demo = Account.samples
    var manual = Account.samples.map {
        Account(logo: $0.logo, tokens: Tokens(),
                plan: Plan(budget: $0.plan.budget, rates: .example($0.logo)))
    }
    var livePlans = Logo.allCases.map { Plan(budget: 5, rates: .example($0)) }

    func accounts(feed: Feed) -> [Account] {
        switch mode {
        case .demo:
            let factors: [Double]
            switch period {
            case .today: factors = [1, 1, 1]
            case .week: factors = [11.5, 5.3, 8.7]
            case .month: factors = [72.3, 26.7, 23.2]
            }
            return demo.enumerated().map { i, account in
                var item = account
                item.plan.budget *= Double(period.days)
                func scaled(_ t: Int) -> Int { Int((Double(t) * factors[i]).rounded()) }
                item.tokens = Tokens(input: scaled(account.tokens.input), cached: scaled(account.tokens.cached),
                                     output: scaled(account.tokens.output))
                return item
            }
        case .manual: return manual
        case .live:
            return Logo.allCases.map {
                Account(logo: $0, tokens: feed.usage[$0] ?? Tokens(), plan: livePlans[$0.rawValue],
                        available: feed.usage[$0] != nil)
            }
        }
    }

    init() {}
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        meter = try values.decodeIfPresent(Meter.self, forKey: .meter) ?? .limits
        manualLimits = try values.decodeIfPresent([Logo: Limits].self, forKey: .manualLimits) ?? [:]
        linked = try values.decodeIfPresent(Set<Logo>.self, forKey: .linked) ?? []
        label = try values.decodeIfPresent(RingLabel.self, forKey: .label) ?? .tokens
        mode = try values.decodeIfPresent(UsageMode.self, forKey: .mode) ?? .live
        period = try values.decodeIfPresent(Period.self, forKey: .period) ?? .today
        if let rows = try values.decodeIfPresent([Account].self, forKey: .demo), rows.count == Logo.allCases.count { demo = rows }
        if let rows = try values.decodeIfPresent([Account].self, forKey: .manual), rows.count == Logo.allCases.count { manual = rows }
        if let plans = try values.decodeIfPresent([Plan].self, forKey: .livePlans), plans.count == Logo.allCases.count { livePlans = plans }
    }
    static let key = "widget.preferences.v1"
    // Earlier builds stored one more provider at the end of each array.
    // Remove its persisted records before decoding the current enum.
    static func migrate(_ data: Data) -> Data {
        guard var json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return data }
        for key in ["demo", "manual", "livePlans"] {
            if let rows = json[key] as? [Any] { json[key] = Array(rows.prefix(Logo.allCases.count)) }
        }
        if let linked = json["linked"] as? [Int] { json["linked"] = linked.filter { $0 == Logo.claude.rawValue } }
        if let pairs = json["manualLimits"] as? [Any], pairs.count.isMultiple(of: 2) {
            var valid = [Any]()
            for i in stride(from: 0, to: pairs.count, by: 2) {
                if let key = pairs[i] as? Int, Logo(rawValue: key) != nil { valid += [key, pairs[i+1]] }
            }
            json["manualLimits"] = valid
        }
        return (try? JSONSerialization.data(withJSONObject: json)) ?? data
    }
    static func load() -> Self {
        guard let data = UserDefaults.standard.data(forKey: key),
              let prefs = try? JSONDecoder().decode(Self.self, from: migrate(data)),
              prefs.demo.count == Logo.allCases.count, prefs.manual.count == Logo.allCases.count, prefs.livePlans.count == Logo.allCases.count else { return Self() }
        return prefs
    }
    func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }
}

enum Format {
    static func euro(_ value: Double) -> String {
        "€" + String(format: "%.2f", value)
    }
    static func percent(_ rate: Double) -> String {
        String(format: "%.0f%%", (rate * 100).rounded())
    }
    static func compact(_ value: Double) -> String {
        for (threshold, suffix) in [(1e9, "B"), (1e6, "M"), (1e3, "K")] where value >= threshold * 0.9995 {
            let number = value / threshold
            return String(format: number >= 100 ? "%.0f" : "%.1f", number)
                .replacingOccurrences(of: ".0", with: "") + suffix
        }
        return String(format: "%.0f", value)
    }
    static func shortEuro(_ value: Double) -> String {
        value >= 1000 ? "€" + compact(value) : euro(value)
    }
}
