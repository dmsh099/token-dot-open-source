import AppKit
import QuartzCore

final class EdgePanel: NSPanel {
    var editing = false
    override var canBecomeKey: Bool { editing }
    override var canBecomeMain: Bool { false }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if editing && event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
            switch event.charactersIgnoringModifiers {
            case "q": NSApp.terminate(nil); return true
            case "w": (contentView as? WidgetView)?.dismiss(); return true
            case "x": return NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: self)
            case "c": return NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: self)
            case "v": return NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: self)
            case "a": return NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: self)
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

private final class AccessibleButton: NSAccessibilityElement {
    var press: () -> Void = {}
    override func accessibilityPerformPress() -> Bool {
        press()
        return true
    }
}

final class WidgetView: NSView {
    private var controls = [AccessibleButton]()
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Token Dot")
        updateControls()
    }
    override func accessibilityChildren() -> [Any]? {
        showingSettings ? super.accessibilityChildren() : controls
    }
    private func updateControls() {
        guard let window else { return }
        controls.removeAll()
        func button(_ label: String, _ rect: CGRect, _ action: @escaping () -> Void) {
            let item = AccessibleButton()
            item.setAccessibilityElement(true)
            item.setAccessibilityEnabled(true)
            item.setAccessibilityRole(.button)
            item.setAccessibilityLabel(label)
            item.setAccessibilityParent(self)
            item.setAccessibilityFrame(window.convertToScreen(convert(rect, to: nil)))
            item.press = action
            controls.append(item)
        }
        if showingSettings {
            NSAccessibility.post(element: self, notification: .layoutChanged)
            return
        }
        if expanded {
            for (i, row) in accounts.enumerated() {
                let label: String
                if limitsMode && !row.available {
                    label = "Connect " + row.name
                } else {
                    let status: String
                    if limitsMode { status = row.percent + " remaining" }
                    else if !row.available { status = "No usage reported" }
                    else if self.label == .tokens { status = row.tokens.total.formatted() + " tokens" }
                    else { status = "\(row.percent) used, \(Format.euro(row.spent)) spent, \(Format.euro(row.left)) left" }
                    label = (pinned == i ? "Unpin " : "Pin ") + row.name + ", " + status
                }
                button(label, CGRect(x: edge-Geometry.rail, y: rowCenter(i)-Geometry.row/2,
                                     width: Geometry.rail, height: Geometry.row)) { [weak self] in
                    self?.activate(i)
                }
            }
            button("Settings", CGRect(x: gearCenter.x-27, y: gearCenter.y-27, width: 54, height: 54)) { [weak self] in
                self?.onSettings?()
            }
        } else {
            button(limitsMode ? "Show subscription limits" : "Show token usage", CGRect(x: edge-14, y: bounds.midY-12, width: 14, height: 24)) { [weak self] in
                self?.setExpanded(true)
            }
        }
        NSAccessibility.post(element: self, notification: .layoutChanged)
    }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    var limitsMode = false
    var onConnect: ((Logo) -> Void)?
    var onSwitch: (() -> Void)?
    private func activate(_ i: Int) {
        if limitsMode && !accounts[i].available { onConnect?(accounts[i].logo) }
        else { togglePin(i) }
    }
    var label: RingLabel = .percent
    var accounts = Account.samples {
        didSet {
            if accounts.map(\.name) != oldValue.map(\.name) { pinned = nil; selection = nil; wing = Tween(0) }
            updateControls()
            needsDisplay = true
        }
    }
    var showingSettings = false
    var onSettings: (() -> Void)?
    var onClose: (() -> Void)?
    var settingsView: NSView?
    private(set) var pinned: Int?
    private(set) var selection: Int?
    private(set) var expanded = false
    private var opened = Tween(0), wing = Tween(0), offset = Tween(0), drawer = Tween(0)
    private var gearScale = Tween(1)
    private var link: CADisplayLink?
    private var animationEnd = 0.0
    private var exitTask: DispatchWorkItem?
    private var firstHover = 0.0
    private var changed = 0.0
    private var ignoreUntilExit = false
    private var clock: Double { CACurrentMediaTime() }
    private var railHeight: CGFloat { Geometry.row * CGFloat(max(1, accounts.count)) }
    private var railTop: CGFloat { bounds.midY - railHeight/2 }
    private var edge: CGFloat { bounds.maxX }
    private var rowX: CGFloat { edge - Geometry.rail/2 }
    private var gearCenter: CGPoint {
        CGPoint(x: rowX, y: bounds.midY + (showingSettings ? Geometry.settingsHeight : railHeight)/2 + 40)
    }
    private func rowCenter(_ i: Int) -> CGFloat { railTop + Geometry.row * (CGFloat(i) + 0.5) }
    var settingsFrame: CGRect {
        CGRect(x: edge - Geometry.settings, y: bounds.midY-Geometry.settingsHeight/2,
               width: Geometry.settings, height: Geometry.settingsHeight)
    }

    func setExpanded(_ value: Bool, at now: Double = CACurrentMediaTime()) {
        guard value != expanded else { return }
        expanded = value
        updateControls()
        if value { firstHover = now }
        else { select(nil, at: now) }
        opened.move(value ? 1 : 0, at: now, over: value ? 0.38 : 0.43)
        animate(for: 0.5)
    }

    func select(_ i: Int?, at now: Double = CACurrentMediaTime()) {
        guard selection != i else { return }
        selection = i
        if let i {
            if wing.value(at: now) < 0.05 { offset = Tween(rowCenter(i)) }
            offset.move(rowCenter(i), at: now, over: 0.27)
            changed = now
        }
        wing.move(i == nil ? 0 : 1, at: now, over: 0.28)
        animate(for: 0.36)
    }

    func togglePin(_ i: Int) {
        pinned = pinned == i ? nil : i
        select(i)
        updateControls()
        needsDisplay = true
    }

    func showSettings(_ content: NSView) {
        cancelExit()
        setExpanded(true)
        showingSettings = true
        settingsView = content
        content.frame = settingsFrame
        content.alphaValue = 0
        content.appearance = NSAppearance(named: .darkAqua)
        addSubview(content)
        updateControls()
        drawer.move(1, at: clock, over: 0.38)
        animate(for: 0.48)
    }

    func dismiss() {
        let wasEditing = showingSettings
        cancelExit()
        if showingSettings {
            showingSettings = false
            settingsView?.removeFromSuperview()
            settingsView = nil
            drawer.move(0, at: clock, over: 0.43)
        }
        pinned = nil
        ignoreUntilExit = true
        setExpanded(false)
        if wasEditing { onClose?() }
        animate(for: 0.46)
    }

    private func animate(for seconds: Double) {
        needsDisplay = true
        guard window != nil else { return }
        animationEnd = max(animationEnd, clock+seconds)
        if link == nil {
            link = displayLink(target: self, selector: #selector(frameTick))
            link?.add(to: .main, forMode: .common)
        }
    }
    @objc private func frameTick() {
        let now = clock
        settingsView?.alphaValue = unit((drawer.value(at: now)-0.91)/0.09)
        needsDisplay = true
        if let window, NSEvent.pressedMouseButtons == 0 {
            let cursor = convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
            let active = hitRegion(cursor)
            if window.ignoresMouseEvents == active { window.ignoresMouseEvents = !active }
        }
        if now >= animationEnd {
            if showingSettings { NSAccessibility.post(element: self, notification: .layoutChanged) }
            link?.invalidate()
            link = nil
        }
    }

    private func cancelExit() {
        exitTask?.cancel()
        exitTask = nil
    }
    private func scheduleExit() {
        guard exitTask == nil, expanded, !showingSettings else { return }
        let task = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.exitTask = nil
            if let pinned = self.pinned { self.select(pinned) }
            else { self.setExpanded(false) }
        }
        exitTask = task
        DispatchQueue.main.asyncAfter(deadline: .now()+0.16, execute: task)
    }

    private func gearHit(_ point: CGPoint) -> Bool {
        hypot(point.x-gearCenter.x, point.y-gearCenter.y) <= Geometry.gear/2
    }
    private func row(at p: CGPoint) -> Int? {
        guard p.x >= edge-Geometry.rail, p.x <= edge, p.y >= railTop, p.y < railTop+railHeight else { return nil }
        let i = Int((p.y-railTop)/Geometry.row)
        return accounts.indices.contains(i) ? i : nil
    }
    private func inDetail(_ p: CGPoint) -> Bool {
        guard let i = selection else { return false }
        return p.x >= edge-Geometry.rail-Geometry.detail && p.x < edge-Geometry.rail && abs(p.y-rowCenter(i)) < Geometry.row/2
    }
    private func inDot(_ p: CGPoint) -> Bool {
        p.x >= edge-Geometry.dot.width && p.x <= edge && abs(p.y-bounds.midY) <= 13
    }
    func updatePointer(_ p: CGPoint) {
        let dot = inDot(p)
        if !dot { ignoreUntilExit = false }
        let gear = expanded && gearHit(p)
        if gearScale.target != (gear ? 1.055 : 1) {
            gearScale.move(gear ? 1.055 : 1, at: clock, over: 0.18)
            animate(for: 0.2)
        }
        if !expanded {
            if dot && !ignoreUntilExit { setExpanded(true) }
        } else if !showingSettings {
            let inRail = p.x >= edge-Geometry.rail && p.x <= edge && p.y >= railTop && p.y < railTop+railHeight+40
            if gear || inRail || inDetail(p) {
                cancelExit()
                if let i = row(at: p), clock-firstHover > 0.28 || p.x < edge-Geometry.dot.width {
                    select(i)
                }
            } else { scheduleExit() }
        }
        // The system routes events to the app below the transparent part of the panel.
        let active = dot || gear || (expanded && shape(at: clock).contains(p))
        if let window, window.ignoresMouseEvents == active { window.ignoresMouseEvents = !active }
    }

    func hitRegion(_ point: CGPoint) -> Bool {
        if !expanded { return inDot(point) }
        return gearHit(point) || shape(at: clock).contains(point)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return hitRegion(local) ? super.hitTest(point) : nil
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if expanded && gearHit(p) {
            if showingSettings { dismiss() } else { onSettings?() }
        } else if !showingSettings {
            if !expanded || (clock-firstHover < 0.28 && inDot(p)) { setExpanded(true) }
            else if let i = row(at: p) { activate(i) }
            else if let i = selection, inDetail(p) { activate(i) }
            else if accounts.isEmpty { onSettings?() }
        }
    }
    override func rightMouseDown(with event: NSEvent) {
        cancelExit()
        let menu = NSMenu()
        if !showingSettings {
            let toggle = menu.addItem(withTitle: limitsMode ? "Show token usage" : "Show subscription limits",
                                      action: #selector(switchView), keyEquivalent: "")
            toggle.target = self
        }
        let settings = menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Token Dot", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        NSMenu.popUpContextMenu(menu, with: event, for: self)
        if !showingSettings { scheduleExit() }
    }
    @objc private func switchView() { onSwitch?() }
    @objc private func openSettings() { if !showingSettings { onSettings?() } }

    func shape(at now: Double) -> CGPath {
        let f = opened.value(at: now)
        let d = drawer.value(at: now)
        let w = mix(Geometry.dot.width, mix(Geometry.rail, Geometry.settings, d), f)
        let h = mix(Geometry.dot.height, mix(railHeight, Geometry.settingsHeight, d), f)
        let rect = CGRect(x: edge-w, y: bounds.midY-h/2, width: w, height: h)
        let extra = Geometry.detail * wing.value(at: now) * (1-d) * f
        return Geometry.silhouette(rect: rect, lobeWidth: h >= Geometry.row ? extra : 0, lobeY: offset.value(at: now))
    }

    override func draw(_ dirtyRect: NSRect) {
        drawWidget(at: clock)
    }
    func drawWidget(at now: Double) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)
        let body = shape(at: now)
        let f = opened.value(at: now), d = drawer.value(at: now)
        ctx.saveGState()
        ctx.addPath(body)
        ctx.clip()
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fill(bounds)
        if f < 0.4 {
            ctx.setFillColor(NSColor.white.withAlphaComponent(1-unit(f/0.4)).cgColor)
            ctx.fillEllipse(in: CGRect(x: edge-9.5, y: bounds.midY-2.5, width: 5, height: 5))
        }
        let opacity = unit((f-0.44)/0.5) * unit(1-d*4)
        if opacity > 0 {
            if accounts.isEmpty {
                drawText("No usage", in: CGRect(x: edge-70, y: bounds.midY-10, width: 70, height: 20), size: 12, center: true)
            }
            for (i, account) in accounts.enumerated() {
                ctx.saveGState()
                let reveal = unit((opacity - (i == 1 ? 0 : 0.12))/0.88)
                ctx.setAlpha(reveal)
                ctx.translateBy(x: rowX, y: mix(bounds.midY, rowCenter(i), f))
                let scale = 0.65+0.35*reveal
                ctx.scaleBy(x: scale, y: scale)
                let both = label == .money
                let ringY: CGFloat = both ? -16 : -10
                drawRing(ctx, account: account, center: CGPoint(x: 0, y: ringY),
                         fraction: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 1 : unit((now-firstHover-0.12)/0.34))
                let text = account.available && label == .tokens ? Format.compact(Double(account.tokens.total)) : account.percent
                drawText(text, in: CGRect(x: -30, y: ringY+28, width: 60, height: 20), size: both ? 13 : 15.5, center: true)
                if both {
                    drawText(account.available ? Format.shortEuro(account.spent) : "—", in: CGRect(x: -31, y: 30, width: 62, height: 15),
                             size: 11.5, color: .init(white: 0.72, alpha: 1), center: true)
                }
                ctx.restoreGState()
            }
            if let i = selection, accounts.indices.contains(i) {
                let alpha = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 1 : unit((now-changed-0.105)/0.15)
                ctx.setAlpha(opacity * alpha)
                drawDetail(ctx, account: accounts[i], y: offset.value(at: now), pinned: pinned == i)
            }
        }
        ctx.restoreGState()
        let visibility = unit((f-0.69)/0.31)
        if visibility > 0 {
            ctx.saveGState()
            let y = bounds.midY + mix(railHeight, Geometry.settingsHeight, d)/2 + 40
            ctx.translateBy(x: rowX, y: mix(bounds.midY+railHeight/2, y, visibility))
            let scale = visibility * gearScale.value(at: now)
            ctx.scaleBy(x: scale, y: scale)
            ctx.setAlpha(visibility)
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fillEllipse(in: CGRect(x: -27, y: -27, width: 54, height: 54))
            ctx.rotate(by: d * .pi/3)
            drawGear(ctx, at: .zero)
            ctx.restoreGState()
        }
    }
    private func drawDetail(_ ctx: CGContext, account: Account, y: CGFloat, pinned: Bool) {
        let left = edge-Geometry.rail-Geometry.detail+20
        let muted = NSColor(white: 0.68, alpha: 1)
        let subtitle = account.quota?.source == account.name ? nil : account.quota?.source
        let name = subtitle.map { account.name + " · " + $0 } ?? account.name
        drawText(name, in: CGRect(x: left, y: y-37, width: 118, height: 20), size: 13.5)
        drawPin(ctx, at: CGPoint(x: edge-Geometry.rail-12, y: y-27),
                tint: pinned ? account.logo.color : muted, filled: pinned)
        if limitsMode {
            guard let quota = account.quota else {
                drawText("No reading", in: CGRect(x: left, y: y-7, width: 140, height: 22), size: 16)
                drawText("Click to connect", in: CGRect(x: left, y: y+16, width: 140, height: 16),
                         size: 11.5, color: account.logo.color)
                return
            }
            for (i, window) in quota.windows.prefix(2).enumerated() {
                let x = left + CGFloat(i)*72
                drawText(window.percent, in: CGRect(x: x, y: y-14, width: 68, height: 24), size: 20.5)
                drawText(window.period + " left", in: CGRect(x: x, y: y+10, width: 69, height: 15),
                         size: 11.5, color: muted)
                if window.reset != nil {
                    drawText("↻ " + window.countdown(), in: CGRect(x: x, y: y+25, width: 69, height: 14),
                             size: 10.5, color: muted)
                }
            }
            return
        }
        if !account.available {
            drawText("No usage reported", in: CGRect(x: left, y: y-5, width: 137, height: 20), size: 13)
            drawText("Today", in: CGRect(x: left, y: y+17, width: 130, height: 16), size: 11.5, color: muted)
            return
        }
        let values = label == .tokens
            ? [Format.compact(Double(account.tokens.input + account.tokens.cached)), Format.compact(Double(account.tokens.output))]
            : [Format.shortEuro(account.spent), Format.shortEuro(account.left)]
        let labels = label == .tokens ? ["Input", "Output"] : ["Spent", "Left"]
        for (i, value) in values.enumerated() {
            let x = left + CGFloat(i) * 72
            drawText(value, in: CGRect(x: x, y: y-10, width: 69, height: 25), size: 20.5)
            drawText(labels[i], in: CGRect(x: x, y: y+17, width: 68, height: 16), size: 11.5, color: muted)
        }
    }
}
