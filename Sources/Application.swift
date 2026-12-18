import AppKit
import SwiftUI

@MainActor
final class Application: NSObject, NSApplicationDelegate {
    private var panel: EdgePanel!
    private var widget: WidgetView!
    private var draft: Draft?
    private var preferences = Preferences.load()
    private var monitors: [Any] = []
    private var outsideMonitor: Any?
    private var timer: Timer?
    private let reader = LiveFeed()
    private var feed = Feed()
    private var reading = false
    private var readings: [Logo: Limits] = [:]
    private var dashboards: [Logo: Dashboard] = [:]
    private var checking = Set<Logo>()
    private var lastCheck: [Logo: Date] = [:]

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let screen = NSScreen.screens.first else { return }
        let rect = panelFrame(on: screen)
        panel = EdgePanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                          backing: .buffered, defer: false)
        panel.title = "Token Dot"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.isMovable = false
        panel.acceptsMouseMovedEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        widget = WidgetView(frame: CGRect(origin: .zero, size: rect.size))
        widget.onSettings = { [weak self] in self?.openSettings() }
        widget.onConnect = { [weak self] logo in self?.openSettings(logo) }
        widget.onSwitch = { [weak self] in
            guard let self else { return }
            self.preferences.meter = self.preferences.meter == .limits ? .tokens : .limits
            self.preferences.save()
            self.applyPreferences()
        }
        widget.onClose = { [weak self] in self?.closeSettings() }
        panel.contentView = widget
        preferences.save()
        applyPreferences()
        panel.orderFrontRegardless()
        watchPointer()
    }

    private func panelFrame(on screen: NSScreen) -> CGRect {
        let edge = screen.visibleFrame.maxX
        let middle = min(screen.frame.midY, screen.visibleFrame.maxY-295)
        let center = max(middle, screen.visibleFrame.minY+328)
        return CGRect(x: edge-Geometry.settings, y: round(center)-336, width: Geometry.settings, height: 672)
    }
    func applicationDidChangeScreenParameters(_ notification: Notification) {
        guard let screen = NSScreen.screens.first, let panel else { return }
        panel.setFrame(panelFrame(on: screen), display: true)
        pointerMoved()
    }
    private func pointerMoved() {
        let point = panel.convertPoint(fromScreen: NSEvent.mouseLocation)
        widget.updatePointer(widget.convert(point, from: nil))
    }
    private func watchPointer() {
        // Global mouse movement remains available while the panel passes clicks
        // through to other apps. No keyboard monitoring outside our window.
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: { [weak self] _ in
            self?.pointerMoved()
        }) { monitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .keyDown, .leftMouseDown], handler: { [weak self] event in
            guard let self else { return event }
            if event.type == .mouseMoved { self.pointerMoved() }
            if event.type == .keyDown, event.keyCode == 53, self.widget.showingSettings {
                self.widget.dismiss()
                return nil
            }
            if event.type == .leftMouseDown, self.widget.showingSettings,
               event.window == self.panel, !self.widget.hitRegion(self.widget.convert(event.locationInWindow, from: nil)) {
                self.widget.dismiss()
            }
            return event
        }) { monitors.append(monitor) }
        pointerMoved()
    }
    private func openSettings(_ provider: Logo? = nil) {
        guard draft == nil else { return }
        let state = Draft(preferences, feed: feed)
        state.readings = readings
        state.checking = checking
        state.choose(provider)
        state.reload = { [weak self] in self?.syncLimits(force: true) }
        state.connect = { [weak self] logo in
            self?.widget.dismiss()
            self?.dashboard(logo).connect()
        }
        state.unlink = { [weak self] logo in
            guard let self else { return }
            self.preferences.linked.remove(logo)
            self.preferences.save()
            self.draft?.prefs.linked.remove(logo)
            self.dashboard(logo).disconnect()
            self.finish(logo, result: nil)
        }
        state.save = { [weak self] changed in
            guard let self else { return }
            self.preferences = changed
            changed.save()
            self.applyPreferences()
            self.widget.dismiss()
        }
        state.close = { [weak self] in self?.widget.dismiss() }
        draft = state
        let content = NSHostingView(rootView: SettingsView(draft: state))
        content.sizingOptions = []
        widget.showSettings(content)
        panel.editing = true
        panel.makeKey()
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.widget.dismiss()
        }
    }
    private func closeSettings() {
        if let monitor = outsideMonitor { NSEvent.removeMonitor(monitor); outsideMonitor = nil }
        draft = nil
        panel.makeFirstResponder(nil)
        panel.resignKey()
        panel.editing = false
        pointerMoved()
    }
    private func applyPreferences() {
        timer?.invalidate()
        widget.limitsMode = preferences.meter == .limits
        widget.label = widget.limitsMode ? .percent : preferences.label
        if widget.limitsMode {
            feed = Feed()
            syncLimits()
        } else if preferences.mode == .live {
            refresh()
        } else { feed = Feed() }
        updateRings()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.preferences.meter == .limits || self.draft?.prefs.meter == .limits {
                    self.syncLimits()
                    self.updateRings()
                    self.draft?.readings = self.readings
                }
                if self.preferences.meter == .tokens && self.preferences.mode == .live { self.refresh() }
            }
        }
        timer?.tolerance = 2
    }

    private func updateRings() {
        widget.accounts = preferences.meter == .limits ? preferences.subscribedRows(readings) : preferences.accounts(feed: feed)
    }

    private func dashboard(_ logo: Logo) -> Dashboard {
        if let client = dashboards[logo] { return client }
        let client = Dashboard(logo)
        client.onRead = { [weak self] limits in
            guard let self else { return }
            if !self.preferences.linked.contains(logo) {
                self.preferences.linked.insert(logo)
                self.preferences.meter = .limits
                self.preferences.save()
                self.draft?.prefs.linked.insert(logo)
                self.widget.limitsMode = true
                self.widget.label = .percent
            }
            self.lastCheck[logo] = Date()
            self.finish(logo, result: limits)
        }
        client.onFailure = { [weak self] in self?.finish(logo, result: nil) }
        dashboards[logo] = client
        return client
    }

    private func finish(_ logo: Logo, result: Limits?) {
        checking.remove(logo)
        readings[logo] = result
        draft?.checking = checking
        draft?.readings = readings
        updateRings()
    }

    private func syncLimits(force: Bool = false) {
        let now = Date()
        for logo in Logo.allCases {
            if let entry = preferences.manualLimits[logo] {
                if entry.windows.contains(where: { ($0.reset ?? .distantPast) > now }) { continue }
                preferences.manualLimits.removeValue(forKey: logo)
                preferences.save()
                draft?.prefs.manualLimits.removeValue(forKey: logo)
            }
            let delay: TimeInterval = logo.localTool == nil ? 300 : 120
            let expired = readings[logo]?.windows.contains {
                guard let reset = $0.reset else { return false }
                return reset <= now && reset > (lastCheck[logo] ?? .distantPast)
            } ?? false
            guard !checking.contains(logo),
                  force || expired || now.timeIntervalSince(lastCheck[logo] ?? .distantPast) >= delay else { continue }
            guard logo.localTool != nil || preferences.linked.contains(logo) else { continue }
            checking.insert(logo)
            lastCheck[logo] = now
            if logo.localTool != nil {
                Task { [weak self] in
                    let limits = await Task.detached(priority: .utility) { QuotaCommand.read(logo) }.value
                    self?.finish(logo, result: limits)
                }
            } else { dashboard(logo).refresh() }
        }
        draft?.checking = checking
    }
    private func refresh() {
        guard !reading else { return }
        reading = true
        Task { [weak self, reader] in
            let result = await reader.read()
            guard let self else { return }
            self.reading = false
            guard self.preferences.meter == .tokens, self.preferences.mode == .live else { return }
            self.feed = result
            self.draft?.feed = result
            self.widget.accounts = self.preferences.accounts(feed: result)
        }
    }
    func applicationWillTerminate(_ notification: Notification) {
        monitors.forEach { NSEvent.removeMonitor($0) }
        if let monitor = outsideMonitor { NSEvent.removeMonitor(monitor) }
        timer?.invalidate()
    }
}

@main
struct TokenDot {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = Application()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
