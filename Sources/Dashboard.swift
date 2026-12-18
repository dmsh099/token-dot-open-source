import AppKit
import WebKit

// Dashboard imports accept only an explicit percent identified as used or
// remaining in a named quota section. Ignore credits and unrelated percentages.
enum DashboardParser {
    static func isUsagePage(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", url.host == "claude.ai", url.port == nil else { return false }
        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let fragment = url.fragment?.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return path == "settings/usage" || (path == "new" && fragment == "settings/usage")
    }

    static func parse(_ lines: [String], for logo: Logo) -> Limits? {
        guard logo == .claude else { return nil }
        var period: Int?
        var found: [Int: Allowance] = [:]
        let pattern = #"(?i)(?<![\d.,])([0-9]{1,3}(?:[.,]\d+)?)\s*%\s*(?:of your weekly limit\s+)?(used|consumed|remaining|left)\b"#
        let rx = try! NSRegularExpression(pattern: pattern)
        let prefixed = try! NSRegularExpression(pattern: #"(?i)\b(used|consumed|remaining|left)\s*:?\s*([0-9]{1,3}(?:[.,]\d+)?)\s*%"#)
        for line in lines {
            let lower = line.lowercased()
            if ["credit", "extra usage", "spending", "add-on", "sonnet only", "prepaid", "on-demand"].contains(where: lower.contains) {
                period = nil
                continue
            }
            if lower.contains("weekly") || lower.contains("this week") || lower.contains("7-day") { period = 10080 }
            if logo == .claude && (lower.contains("current session") || lower.contains("5-hour")) { period = 300 }
            let search = NSRange(line.startIndex..., in: line)
            let suffix = rx.firstMatch(in: line, range: search)
            guard let minutes = period, found[minutes] == nil,
                  let match = suffix ?? prefixed.firstMatch(in: line, range: search),
                  let range = Range(match.range(at: suffix != nil ? 1 : 2), in: line),
                  let kind = Range(match.range(at: suffix != nil ? 2 : 1), in: line),
                  let value = Double(line[range].replacingOccurrences(of: ",", with: ".")), value <= 100 else { continue }
            let used = ["used", "consumed"].contains(line[kind].lowercased())
            found[minutes] = Allowance(fraction: (used ? 100-value : value)/100, minutes: minutes, reset: nil)
            period = nil
        }
        guard !found.isEmpty else { return nil }
        return Limits(source: "Dashboard", windows: found.values.sorted { $0.minutes < $1.minutes })
    }
}

@MainActor
final class Dashboard: NSObject, NSWindowDelegate, WKNavigationDelegate {
    let logo: Logo
    var onRead: ((Limits) -> Void)?
    var onFailure: (() -> Void)?
    private let web: WKWebView
    private var window: NSWindow?
    private var status: NSTextField?
    private var pending: Task<Void, Never>?
    private var observation: NSKeyValueObservation?

    init(_ logo: Logo) {
        self.logo = logo
        let config = WKWebViewConfiguration()
        let id = "93615582-6422-431C-84D0-34AAB0625AE2"
        config.websiteDataStore = WKWebsiteDataStore(forIdentifier: UUID(uuidString: id)!)
        web = WKWebView(frame: .zero, configuration: config)
        super.init()
        web.navigationDelegate = self
    }

    func connect() {
        if pending != nil { onFailure?() }
        pending?.cancel()
        if let window { window.makeKeyAndOrderFront(nil); return }
        let win = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 880, height: 660),
                           styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window = win
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.minSize = CGSize(width: 630, height: 480)
        win.title = "Connect " + logo.title
        let bar = NSStackView()
        bar.orientation = .horizontal
        bar.spacing = 12
        let note = NSTextField(wrappingLabelWithString: "Sign in on the provider’s site, open Usage, then click Connect. Token Dot will refresh the displayed percentages every 5 minutes.")
        note.font = .systemFont(ofSize: 12)
        note.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        status = note
        bar.addArrangedSubview(note)
        bar.addArrangedSubview(NSButton(title: "Open usage", target: self, action: #selector(openUsage)))
        bar.addArrangedSubview(NSButton(title: "Connect", target: self, action: #selector(importReading)))
        guard let view = win.contentView else { return }
        for part in [bar, web] as [NSView] {
            part.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(part)
        }
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            bar.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
            web.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 12),
            web.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            web.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        observation = web.observe(\.url, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in
                guard let self else { return }
                self.window?.title = "Connect " + self.logo.title + "  ·  " + (self.web.url?.host ?? "")
            }
        }
        win.center()
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
        openUsage()
    }

    func windowWillClose(_ notification: Notification) {
        pending?.cancel()
        observation = nil
        web.stopLoading()
        web.removeFromSuperview()
        window = nil
        status = nil
    }

    @objc private func openUsage() {
        web.load(URLRequest(url: logo.dashboard, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20))
    }

    @objc private func importReading() {
        pending?.cancel()
        pending = Task { [weak self] in
            guard let self else { return }
            if let reading = await self.read(), !Task.isCancelled {
                self.onRead?(reading)
                self.window?.close()
            } else if !Task.isCancelled {
                self.status?.stringValue = DashboardParser.isUsagePage(self.web.url)
                    ? "Claude’s usage readings aren’t available yet. Wait for the limits to appear and try again."
                    : "Finish signing in to Claude, then open Usage and click Connect."
            }
        }
    }

    private func read() async -> Limits? {
        guard DashboardParser.isUsagePage(web.url) else { return nil }
        // Check the route again inside the isolated script world in case it changed.
        let script = #"""
            const path = location.pathname.replace(/\/$/, '');
            const fragment = location.hash.replace(/^#\/?/, '').replace(/\/$/, '');
            const isUsage = path === '/settings/usage' || (path === '/new' && fragment === 'settings/usage');
            if (location.origin !== 'https://claude.ai' || !isUsage ||
                document.querySelector('input[type="password"]')) return [];

            const area = document.querySelector('[role="dialog"]') || document.body;
            const counters = [];
            for (const element of area.querySelectorAll('[role="progressbar"], [role="meter"], progress, meter')) {
                const labelledBy = (element.getAttribute('aria-labelledby') || '').split(/\s+/)
                    .map(id => document.getElementById(id)?.textContent || '').join(' ');
                const label = (element.getAttribute('aria-label') || labelledBy).trim().toLowerCase();
                if (label !== 'current session' && label !== 'this week') continue;
                const details = element.getAttribute('aria-valuetext') || '';
                const percent = details.match(/^\s*(\d{1,3}(?:[.,]\d+)?)\s*%\s*used\s*$/i);
                if (percent) {
                    counters.push(label + ' ' + percent[1] + '% used');
                    continue;
                }
                const value = element.getAttribute('aria-valuenow') ?? element.getAttribute('value');
                const max = element.getAttribute('aria-valuemax') ?? element.getAttribute('max') ?? '100';
                if (!details && value !== null && Number(max) === 100 && /^\d{1,3}(?:\.\d+)?$/.test(value)) {
                    counters.push(label + ' ' + value + '% used');
                }
            }
            const lines = area.innerText.split(/\n/).map(x => x.trim()).filter(x =>
                x.length < 180 && /weekly|this week|current session|5-hour|7-day|credit|extra usage|spending|add-on|prepaid|on-demand|sonnet only|%/i.test(x)
            ).slice(0, 80);
            return counters.concat(lines);
            """#
        let object = try? await web.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .defaultClient)
        guard let lines = object as? [String] else { return nil }
        return DashboardParser.parse(lines, for: logo)
    }

    func refresh() {
        guard window == nil else { onFailure?(); return }
        pending?.cancel()
        openUsage()
        pending = Task { [weak self] in
            for _ in 0..<10 {
                try? await Task.sleep(for: .seconds(2))
                guard let self, !Task.isCancelled else { return }
                if !self.web.isLoading, let reading = await self.read(), !Task.isCancelled {
                    self.onRead?(reading)
                    return
                }
            }
            if !Task.isCancelled { self?.onFailure?() }
        }
    }
    func disconnect() {
        pending?.cancel()
        web.stopLoading()
        window?.close()
        web.configuration.websiteDataStore.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                                                      modifiedSince: .distantPast, completionHandler: {})
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url, url.scheme == "https" else { decisionHandler(.cancel); return }
        if action.targetFrame?.isMainFrame == true && window == nil && url.host != logo.dashboard.host {
            decisionHandler(.cancel)
        } else { decisionHandler(.allow) }
    }
}
