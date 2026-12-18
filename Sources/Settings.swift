import SwiftUI

final class Draft: ObservableObject {
    @Published var prefs: Preferences
    @Published var feed: Feed
    @Published var readings: [Logo: Limits] = [:]
    @Published var checking = Set<Logo>()
    @Published var provider: Logo?
    @Published var manualPercent = ""
    @Published var weekly = false
    @Published var reset = Date().addingTimeInterval(18000)
    var reload: () -> Void = {}
    var connect: (Logo) -> Void = { _ in }
    var unlink: (Logo) -> Void = { _ in }
    func choose(_ logo: Logo?) {
        provider = logo
        let entry = logo.flatMap { prefs.manualLimits[$0]?.windows.first }
        manualPercent = entry.map { String(format: "%.1f", $0.fraction*100) } ?? ""
        weekly = entry?.minutes == 10080
        reset = entry?.reset ?? Date().addingTimeInterval(weekly ? 604800 : 18000)
    }
    @Published var costs = false
    @Published var breakdown = false
    @Published var edit = false
    @Published var selected = Logo.codex
    @Published var entries: [String: String] = [:]
    @Published var invalid = Set<String>()
    let liveEnabled: Bool
    var save: (Preferences) -> Void = { _ in }
    var close: () -> Void = {}

    init(_ prefs: Preferences, feed: Feed) {
        self.prefs = prefs
        self.feed = feed
        self.liveEnabled = prefs.mode == .live && prefs.meter == .tokens
    }
    var rows: [Account] { prefs.accounts(feed: feed) }
}

private let faint = Color.white.opacity(0.62)
private let divider = Color.white.opacity(0.12)

private struct Segments<Option: RawRepresentable & CaseIterable & Hashable>: View where Option.RawValue == String {
    let title: String
    @Binding var selection: Option
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).foregroundStyle(faint)
            HStack(spacing: 1) {
                ForEach(Array(Option.allCases), id: \.self) { option in
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) { selection = option }
                    } label: {
                        Text(option.rawValue)
                            .foregroundStyle(selection == option ? .white : faint)
                            .frame(maxWidth: .infinity, minHeight: 35)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Color.white.opacity(selection == option ? 0.15 : 0)))
                            .contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(selection == option ? .isSelected : [])
                }
            }
            .padding(3)
            .background(Color.white.opacity(0.048), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

private struct NumberEntry: View {
    let title: String
    @Binding var value: Double
    var whole = false
    var budget = false
    @ObservedObject var draft: Draft
    private var entryID: String { draft.prefs.mode.rawValue + draft.selected.title + title }
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 10)).foregroundStyle(faint)
            TextField("", text: Binding(get: { draft.entries[entryID] ?? String(format: "%.10g", value) }, set: { new in
                let raw = new.replacingOccurrences(of: ",", with: ".")
                draft.entries[entryID] = raw
                if let number = Double(raw), number.isFinite, number >= (budget ? 0.01 : 0),
                   number <= (whole ? 1e12 : 1e6), !whole || number.rounded() == number {
                    value = number
                    draft.invalid.remove(title)
                } else { draft.invalid.insert(title) }
            }))
            .focused($focused)
            .accessibilityLabel(title)
            .textFieldStyle(.plain)
            .padding(.horizontal, 7).frame(height: 30)
            .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(
                draft.invalid.contains(title) ? .red : Color.white.opacity(focused ? 0.46 : 0)))
        }
    }
}

struct SettingsView: View {
    @ObservedObject var draft: Draft
    private var selected: Logo { draft.selected }
    private var index: Int { selected.rawValue }
    private var mode: UsageMode { draft.prefs.mode }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 15) {
                tab("Plan limits", meter: .limits)
                tab("Tokens", meter: .tokens)
                tab("Token costs", meter: .tokens, costs: true)
                Spacer()
                Button(action: draft.close) {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .medium))
                        .frame(width: 30, height: 30).background(.white.opacity(0.08), in: Circle())
                }.accessibilityLabel("Close without saving")
            }.padding(.bottom, 18)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    if draft.prefs.meter == .limits {
                        if let logo = draft.provider { connection(logo) }
                        else { plansPage }
                    } else if draft.costs { costsPage } else { sidebarPage }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(draft.prefs.meter.rawValue + String(draft.costs) + (draft.provider?.title ?? ""))
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            if !draft.invalid.isEmpty {
                Text("Enter valid numbers and a budget of at least €0.01.")
                    .font(.system(size: 11)).foregroundStyle(.red).padding(.top, 5)
            }
            Button { draft.save(draft.prefs) } label: {
                Text("Save changes").font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.black).frame(maxWidth: .infinity).frame(height: 44)
                    .background(.white, in: Capsule())
            }.disabled(!draft.invalid.isEmpty).opacity(draft.invalid.isEmpty ? 1 : 0.4).padding(.top, 14)
        }
        .padding(.horizontal, 21).padding(.vertical, 20)
        .frame(width: Geometry.settings, height: Geometry.settingsHeight)
        .font(.system(size: 12.5)).foregroundStyle(.white)
        .buttonStyle(.plain).preferredColorScheme(.dark)
    }
    private func tab(_ label: String, meter: Meter, costs: Bool = false) -> some View {
        Button {
            draft.choose(nil)
            draft.prefs.meter = meter
            draft.costs = costs
        } label: {
            Text(label).font(.system(size: 15.5, weight: .medium))
                .foregroundStyle(draft.prefs.meter == meter && draft.costs == costs ? .white : faint).frame(height: 30)
        }
        .disabled(draft.costs != costs && !draft.invalid.isEmpty)
    }
    private var sidebarPage: some View {
        VStack(alignment: .leading, spacing: 21) {
            Segments(title: "Show on the rings", selection: $draft.prefs.label)
            Segments(title: "Usage data", selection: $draft.prefs.mode)
            switch mode {
            case .demo:
                Segments(title: "Demo period", selection: $draft.prefs.period)
                note("Sample token usage with 10× example rates. Each ring shows the share of its model’s budget used.")
            case .manual:
                note("Enter token counts, prices and a budget for each model in Token costs. Your entries stay on this Mac.")
                Button("Edit manual usage  →") { draft.costs = true; draft.edit = true }
            case .live:
                VStack(alignment: .leading, spacing: 9) {
                    note("Today’s local token counts update every 30 seconds. The arcs show estimated spend against the budgets in Token costs.")
                    if draft.liveEnabled {
                        ForEach(Logo.allCases, id: \.self) { logo in
                            HStack {
                                model(logo)
                                Spacer()
                                Text(draft.feed.sources[logo] ?? "No records today").foregroundStyle(faint)
                            }
                        }
                        if !draft.feed.message.isEmpty { note(draft.feed.message) }
                    } else { note("Save changes to start reading usage on this Mac.") }
                }
            }
        }
    }
    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(faint).lineSpacing(4)
            .fixedSize(horizontal: false, vertical: true)
    }
    private func model(_ logo: Logo) -> some View {
        HStack(spacing: 6) {
            Image(nsImage: logo.image(size: 16))
            Text(logo.title)
        }
    }
    private func line<Title: View>(_ used: String, _ spent: String, _ left: String,
                                   @ViewBuilder title: () -> Title) -> some View {
        HStack(spacing: 4) {
            title()
            Spacer(minLength: 0)
            Text(used).frame(width: 51, alignment: .trailing)
            Text(spent).frame(width: 67, alignment: .trailing)
            Text(left).frame(width: 67, alignment: .trailing)
        }.lineLimit(1).minimumScaleFactor(0.7)
    }
    private var costsPage: some View {
        let rows = draft.rows
        let included = rows.filter(\.available)
        let spent = included.reduce(0) { $0 + $1.spent }
        let budget = included.reduce(0) { $0 + $1.plan.budget }
        let left = included.reduce(0) { $0 + $1.left }
        return VStack(alignment: .leading, spacing: 0) {
            line("Used", "Spent", "Left") { Text("Model") }
                .font(.system(size: 12)).foregroundStyle(faint).padding(.bottom, 8)
            ForEach(rows, id: \.logo) { row in
                line(row.percent, row.available ? Format.shortEuro(row.spent) : "—",
                     row.available ? Format.shortEuro(row.left) : "—") { model(row.logo) }
                    .frame(height: 33)
            }
            divider.frame(height: 1).padding(.vertical, 10)
            line(budget > 0 ? Format.percent(spent/budget) : "—",
                 included.isEmpty ? "—" : Format.shortEuro(spent),
                 included.isEmpty ? "—" : Format.shortEuro(left)) { Text("Total") }
                .font(.system(size: 14.5, weight: .medium)).padding(.vertical, 5)
            note(mode == .demo ? "Demo estimates use 10× example rates by default." :
                 "Estimates use editable example rates per million tokens.")
                .padding(.top, 6).padding(.bottom, 17)
            disclosure("Token usage and unit prices", expanded: $draft.breakdown)
            if draft.breakdown {
                ForEach(rows, id: \.logo) { row in
                    VStack(alignment: .leading, spacing: 6) {
                        model(row.logo)
                        if row.available {
                            let r = row.plan.rates
                            forPrice("Input", row.tokens.input, r.input)
                            forPrice("Cached", row.tokens.cached, r.cached)
                            forPrice("Output", row.tokens.output, r.output)
                        } else { note("No usage reported today.") }
                    }.padding(.bottom, 16)
                }
            }
            disclosure("Edit rates and token mix", expanded: $draft.edit)
                .disabled(!draft.invalid.isEmpty)
            if draft.edit { editor }
        }
    }
    private func forPrice(_ label: String, _ count: Int, _ rate: Double) -> some View {
        HStack {
            Text(label).foregroundStyle(faint).frame(width: 52, alignment: .leading)
            Text(count.formatted())
            Spacer()
            Text("€" + String(format: "%.6g", rate) + " / 1M").foregroundStyle(faint)
        }.font(.system(size: 12))
    }
    private func disclosure(_ title: String, expanded: Binding<Bool>) -> some View {
        VStack(spacing: 0) {
            divider.frame(height: 1)
            Button { expanded.wrappedValue.toggle() } label: {
                HStack(spacing: 7) {
                    Image(systemName: "play.fill").font(.system(size: 8))
                        .rotationEffect(.degrees(expanded.wrappedValue ? 90 : 0))
                    Text(title)
                    Spacer()
                }.frame(height: 44).contentShape(Rectangle())
            }
        }
    }
    private var plan: Binding<Plan> {
        switch mode {
        case .demo: return $draft.prefs.demo[index].plan
        case .manual: return $draft.prefs.manual[index].plan
        case .live: return $draft.prefs.livePlans[index]
        }
    }
    private func token(_ key: WritableKeyPath<Tokens, Int>) -> Binding<Double> {
        let account = mode == .manual ? $draft.prefs.manual[index] : $draft.prefs.demo[index]
        return Binding(get: { Double(account.wrappedValue.tokens[keyPath: key]) },
                       set: { account.wrappedValue.tokens[keyPath: key] = Int($0) })
    }
    private var editor: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 3) {
                ForEach(Logo.allCases, id: \.self) { logo in
                    Button { draft.selected = logo } label: {
                        Text(logo.title).font(.system(size: 11))
                            .frame(maxWidth: .infinity, minHeight: 29)
                            .background(.white.opacity(selected == logo ? 0.18 : 0.05), in: Capsule())
                    }
                }
            }.disabled(!draft.invalid.isEmpty)
            VStack(alignment: .leading, spacing: 12) {
                NumberEntry(title: mode == .manual ? "Budget (€)" : "Daily budget (€)",
                            value: plan.budget, budget: true, draft: draft)
                Text("Price per million tokens (€)")
                HStack {
                    NumberEntry(title: "Input price", value: plan.rates.input, draft: draft)
                    NumberEntry(title: "Cache price", value: plan.rates.cached, draft: draft)
                    NumberEntry(title: "Output price", value: plan.rates.output, draft: draft)
                }
                if mode != .live {
                    Text(mode == .demo ? "Sample tokens for today" : "Token counts")
                    HStack {
                        NumberEntry(title: "Uncached", value: token(\.input), whole: true, draft: draft)
                        NumberEntry(title: "Cached", value: token(\.cached), whole: true, draft: draft)
                        NumberEntry(title: "Output", value: token(\.output), whole: true, draft: draft)
                    }
                } else { note("The live feed supplies token counts. Cache writes use the input price.") }
            }.id(selected)
        }.padding(.bottom, 10)
    }
}

extension SettingsView {
    private var plansPage: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Remaining allowance").font(.system(size: 13, weight: .medium))
                Spacer()
                Button(action: draft.reload) {
                    Label(draft.checking.isEmpty ? "Refresh" : "Checking…", systemImage: "arrow.clockwise")
                        .foregroundStyle(faint).font(.system(size: 11.5))
                }.disabled(!draft.checking.isEmpty)
            }.padding(.bottom, 18)
            HStack {
                Text("Provider")
                Spacer()
                Text("5 hours").frame(width: 68)
                Text("Weekly").frame(width: 68)
                Color.clear.frame(width: 12, height: 1)
            }.foregroundStyle(faint).font(.system(size: 11.5))
            ForEach(draft.prefs.subscribedRows(draft.readings), id: \.logo) { row in
                Button { draft.choose(row.logo) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            model(row.logo)
                            if let quota = row.quota {
                                Text(quota.source == row.name ? (row.logo == .codex ? "ChatGPT plan" : "Gemini models") : quota.source).font(.system(size: 10.5)).foregroundStyle(faint).padding(.leading, 22)
                            }
                        }
                        Spacer()
                        if let quota = row.quota {
                            limitColumn(quota.windows.first { $0.minutes < 10080 })
                            limitColumn(quota.windows.first { $0.minutes >= 10080 })
                        } else {
                            Text(draft.checking.contains(row.logo) ? "Checking…" : "Connect")
                                .foregroundStyle(Color(nsColor: row.logo.color)).font(.system(size: 12))
                        }
                        Image(systemName: "chevron.right").font(.system(size: 10)).foregroundStyle(faint).frame(width: 12)
                    }.frame(height: 61).contentShape(Rectangle())
                }.accessibilityLabel("Manage " + row.name)
                divider.frame(height: 1)
            }
            note("Rings show the lowest percentage left. Times count down to each reset. Select a provider to manage its connection.")
                .padding(.top, 13)
        }
    }
    private func limitColumn(_ window: Allowance?) -> some View {
        VStack(spacing: 4) {
            Text(window?.percent ?? "—").font(.system(size: 14, weight: .medium))
            Text(window?.countdown() ?? "—").font(.system(size: 10.5)).foregroundStyle(faint)
        }.frame(width: 68)
    }
    private func connection(_ logo: Logo) -> some View {
        let quota = draft.prefs.subscribedRows(draft.readings)[logo.rawValue].quota
        let percent = Double(draft.manualPercent.replacingOccurrences(of: ",", with: "."))
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Button { draft.choose(nil) } label: {
                    Image(systemName: "chevron.left").frame(width: 18, height: 25)
                }.accessibilityLabel("All providers")
                model(logo).font(.system(size: 15, weight: .medium))
                Spacer()
                Button(logo == .antigravity ? "Usage guide ↗" : "Open usage ↗") { NSWorkspace.shared.open(logo.dashboard) }
                    .foregroundStyle(faint)
            }
            if let quota {
                VStack(alignment: .leading, spacing: 6) {
                    Text(quota.source + "  ·  " + quota.checked.formatted(date: .omitted, time: .shortened))
                        .foregroundStyle(faint)
                    ForEach(quota.windows, id: \.minutes) { window in
                        HStack {
                            Text(window.period + " left")
                            Text(window.percent).foregroundStyle(Color(nsColor: logo.color))
                            Spacer()
                            if let date = window.reset {
                                Text(date.formatted(date: .abbreviated, time: .shortened)).font(.system(size: 11))
                            }
                        }
                    }
                }
            }
            if draft.prefs.manualLimits[logo] != nil {
                Button("Remove manual limit") { draft.prefs.manualLimits.removeValue(forKey: logo); draft.choose(nil) }
            } else if logo.localTool != nil {
                note(logo == .codex
                     ? "Reads the Codex allowance on your signed-in ChatGPT plan. To change accounts, sign in with Codex and refresh."
                     : "Reads the Gemini model quota from your signed-in Antigravity CLI. Select Refresh limits to check again.")
                Button("Refresh limits") { draft.reload() }.disabled(!draft.checking.isEmpty)
            } else {
                note("Connect on the provider’s usage page. Token Dot checks for labeled percentages every 5 minutes. If sign-in or the page format is unsupported, use a manual reading.")
                HStack(spacing: 15) {
                    Button("Connect " + logo.title) { draft.connect(logo) }
                        .foregroundStyle(Color(nsColor: logo.color))
                    if draft.prefs.linked.contains(logo) {
                        Button("Disconnect") { draft.unlink(logo) }.foregroundStyle(faint)
                    }
                }
            }
            divider.frame(height: 1)
            Text("Manual reading").font(.system(size: 13, weight: .medium))
            HStack {
                TextField("% left", text: $draft.manualPercent).textFieldStyle(.plain)
                    .padding(7).frame(width: 80).background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
                ForEach([false, true], id: \.self) { week in
                    Button {
                        draft.weekly = week
                        draft.reset = Date().addingTimeInterval(week ? 604800 : 18000)
                    } label: {
                        Text(week ? "Weekly" : "5 hours").frame(maxWidth: .infinity, minHeight: 30)
                            .background(.white.opacity(draft.weekly == week ? 0.18 : 0.05), in: Capsule())
                    }
                }
            }
            DatePicker("Resets", selection: $draft.reset, displayedComponents: [.date, .hourAndMinute])
                .datePickerStyle(.field).controlSize(.small)
            Button("Use reading until reset") {
                guard let percent else { return }
                let window = Allowance(fraction: percent / 100, minutes: draft.weekly ? 10080 : 300, reset: draft.reset)
                draft.prefs.manualLimits[logo] = Limits(source: "Manual", windows: [window])
                draft.choose(nil)
            }.disabled(percent == nil || !(0...100).contains(percent ?? -1) || draft.reset <= Date())
        }
    }
}
