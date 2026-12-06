import AppKit
import CoreGraphics

private let duration: TimeInterval = 2

private struct Interval: Codable {
    static let standard = Interval(lower: 60, upper: 180)!
    let lower: Int
    let upper: Int

    init?(lower: Int, upper: Int) {
        guard lower >= 1, lower <= upper, upper <= 86_400 else { return nil }
        self.lower = lower
        self.upper = upper
    }

    func next() -> TimeInterval {
        Double.random(in: Double(lower)...Double(upper))
    }

    var label: String {
        lower == upper ? "\(lower) 秒" : "\(lower)–\(upper) 秒"
    }
}

private struct Region: Codable {
    static let minimumSide: CGFloat = 12
    let display: CGDirectDisplayID
    let local: CGRect

    init(display: CGDirectDisplayID, selection: CGRect, viewHeight: CGFloat) {
        self.display = display
        // AppKit's view origin is at the bottom left. Quartz uses the top left.
        local = CGRect(x: selection.minX, y: viewHeight - selection.maxY,
                       width: selection.width, height: selection.height)
    }

    func global(in displayBounds: CGRect) -> CGRect? {
        let bounds = CGRect(origin: .zero, size: displayBounds.size)
        guard local.width >= Self.minimumSide, local.height >= Self.minimumSide,
              bounds.contains(local) else { return nil }
        return local.offsetBy(dx: displayBounds.minX, dy: displayBounds.minY)
    }

    var activeRect: CGRect? {
        guard NSScreen.screens.contains(where: { $0.displayID == display }) else { return nil }
        return global(in: CGDisplayBounds(display))
    }
}

private struct Motion {
    private let area: CGRect
    private var origin: CGPoint
    private var target: CGPoint
    private var started: TimeInterval = 0
    private var ends: TimeInterval = 0

    init(area: CGRect, cursor: CGPoint) {
        // Leave room for WindowServer's rounding at the edges.
        self.area = area.insetBy(dx: 1, dy: 1)
        let center = CGPoint(x: area.midX, y: area.midY)
        origin = self.area.contains(cursor) ? cursor : center
        target = origin
        chooseTarget(at: 0)
    }

    private mutating func chooseTarget(at time: TimeInterval) {
        origin = target
        let radius = CGFloat.random(in: 14...45)
        target = CGPoint(
            x: CGFloat.random(in: max(area.minX, origin.x - radius)...min(area.maxX, origin.x + radius)),
            y: CGFloat.random(in: max(area.minY, origin.y - radius)...min(area.maxY, origin.y + radius))
        )
        started = time
        ends = min(time + Double.random(in: 0.12...0.28), duration)
    }

    mutating func point(at time: TimeInterval) -> CGPoint {
        while time > ends, ends < duration {
            chooseTarget(at: ends)
        }
        let t = CGFloat((min(time, duration) - started) / (ends - started))
        let progress = t * t * (3 - 2 * t)
        return CGPoint(x: origin.x + (target.x - origin.x) * progress,
                       y: origin.y + (target.y - origin.y) * progress)
    }
}

private extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}

private final class SelectionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class SelectionView: NSView {
    var onSelect: ((CGRect) -> Void)?
    var onCancel: (() -> Void)?
    private var start: CGPoint?
    private var selection = CGRect.zero

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.42).setFill()
        let shade = NSBezierPath(rect: bounds)
        if !selection.isEmpty { shade.appendRect(selection) }
        shade.windingRule = .evenOdd
        shade.fill()

        if !selection.isEmpty {
            NSColor.white.setStroke()
            let outline = NSBezierPath(rect: selection)
            outline.lineWidth = 2
            outline.stroke()
        }

        let label = NSAttributedString(string: "拖动框选活动区域 · Esc 取消", attributes: [
            .font: NSFont.systemFont(ofSize: 16, weight: .medium),
            .foregroundColor: NSColor.white
        ])
        let size = label.size()
        let point = CGPoint(x: (bounds.width - size.width) / 2,
                            y: bounds.height - size.height - 65)
        let background = CGRect(origin: point, size: size).insetBy(dx: -16, dy: -9)
        NSColor.black.withAlphaComponent(0.76).setFill()
        NSBezierPath(roundedRect: background, xRadius: 8, yRadius: 8).fill()
        label.draw(at: point)
    }

    override func mouseDown(with event: NSEvent) {
        start = location(of: event)
        selection = .zero
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let end = location(of: event)
        selection = CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                           width: abs(start.x - end.x), height: abs(start.y - end.y))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        start = nil
        if selection.width >= Region.minimumSide, selection.height >= Region.minimumSide {
            onSelect?(selection)
        } else {
            selection = .zero
            needsDisplay = true
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onCancel?() } else { super.keyDown(with: event) }
    }

    private func location(of event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        return CGPoint(x: min(max(point.x, 0), bounds.width),
                       y: min(max(point.y, 0), bounds.height))
    }
}

private final class MouseWiggleApp: NSObject, NSApplicationDelegate {
    private let defaults = UserDefaults.standard
    private let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private var region: Region?
    private var interval = Interval.standard
    private var enabled = false
    private var timer: Timer?
    private var panels: [SelectionPanel] = []
    private var previousApp: NSRunningApplication?
    private lazy var source = CGEventSource(stateID: .privateState)

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let data = defaults.data(forKey: "region") {
            region = try? JSONDecoder().decode(Region.self, from: data)
        }
        if let data = defaults.data(forKey: "interval"),
           let saved = try? JSONDecoder().decode(Interval.self, from: data),
           let valid = Interval(lower: saved.lower, upper: saved.upper) {
            interval = valid
        }
        status.menu = menu
        menu.autoenablesItems = false
        refreshMenu()
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        if !panels.isEmpty {
            finishSelection()
        } else if enabled, region?.activeRect == nil {
            enabled = false
            cancelTimer()
            refreshMenu()
        } else if enabled {
            scheduleNext()
        } else {
            cancelTimer()
        }
    }

    private func refreshMenu() {
        status.button?.image = NSImage(systemSymbolName: enabled ? "cursorarrow.rays" : "cursorarrow",
                                       accessibilityDescription: "鼠标晃动")
        status.button?.toolTip = enabled ? "鼠标晃动已启动" : "鼠标晃动已暂停"
        menu.removeAllItems()
        addItem(enabled ? "暂停定时晃动" : "启动定时晃动", action: #selector(toggle))
        addItem("立即试晃 2 秒", action: #selector(preview))
        menu.addItem(.separator())
        addItem(region == nil ? "框选活动区域…" : "重新框选活动区域…", action: #selector(selectRegion))
        addItem("设置间隔（\(interval.label)）…", action: #selector(editInterval))
        menu.addItem(.separator())
        addItem("退出鼠标晃动", action: #selector(quit), key: "q")
    }

    private func addItem(_ title: String, action: Selector, key: String = "") {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
    }

    @objc private func toggle() {
        if enabled {
            enabled = false
            cancelTimer()
        } else {
            guard ready() else { return }
            enabled = true
            scheduleNext()
        }
        refreshMenu()
    }

    @objc private func preview() {
        guard ready() else { return }
        queueMotion(after: 0.15)
    }

    private func ready() -> Bool {
        guard region?.activeRect != nil else {
            selectRegion()
            return false
        }
        if CGPreflightPostEventAccess() || CGRequestPostEventAccess() { return true }
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "请允许鼠标晃动控制指针"
        alert.informativeText = "在系统设置的「隐私与安全性 → 辅助功能」中启用「鼠标晃动」，然后再试一次。"
        alert.addButton(withTitle: "知道了")
        alert.runModal()
        return false
    }

    private func cancelTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func scheduleNext() {
        cancelTimer()
        if enabled { queueMotion(after: interval.next()) }
    }

    private func queueMotion(after delay: TimeInterval) {
        cancelTimer()
        timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            self?.beginMotion()
        }
    }

    private func beginMotion() {
        guard let area = region?.activeRect, CGPreflightPostEventAccess() else {
            enabled = false
            cancelTimer()
            refreshMenu()
            return
        }
        guard NSEvent.pressedMouseButtons == 0 else {
            scheduleNext()
            return
        }
        let initial = CGEvent(source: nil)?.location ?? CGPoint(x: area.midX, y: area.midY)
        var motion = Motion(area: area, cursor: initial)
        let start = ProcessInfo.processInfo.systemUptime
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            guard let self else { return }
            guard NSEvent.pressedMouseButtons == 0 else {
                self.scheduleNext()
                return
            }
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            let point = motion.point(at: elapsed)
            CGEvent(mouseEventSource: self.source, mouseType: .mouseMoved,
                    mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
            if elapsed >= duration { self.scheduleNext() }
        }
        timer?.fire()
    }

    @objc private func selectRegion() {
        cancelTimer()
        previousApp = NSWorkspace.shared.frontmostApplication
        let pointer = NSEvent.mouseLocation
        var activePanel: SelectionPanel?
        for screen in NSScreen.screens {
            guard let display = screen.displayID else { continue }
            let panel = SelectionPanel(contentRect: screen.frame, styleMask: .borderless,
                                       backing: .buffered, defer: false)
            panel.setFrame(screen.frame, display: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.level = .screenSaver
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

            let view = SelectionView(frame: CGRect(origin: .zero, size: screen.frame.size))
            view.onSelect = { [weak self] selection in
                guard let self else { return }
                let region = Region(display: display, selection: selection, viewHeight: screen.frame.height)
                self.region = region
                self.defaults.set(try? JSONEncoder().encode(region), forKey: "region")
                self.finishSelection()
            }
            view.onCancel = { [weak self] in self?.finishSelection() }
            panel.contentView = view
            panel.initialFirstResponder = view
            panel.orderFrontRegardless()
            panels.append(panel)
            if screen.frame.contains(pointer) { activePanel = panel }
        }
        NSApp.activate()
        (activePanel ?? panels.first)?.makeKeyAndOrderFront(nil)
    }

    private func finishSelection() {
        panels.forEach { $0.orderOut(nil) }
        panels.removeAll()
        if previousApp != NSRunningApplication.current { previousApp?.activate() }
        previousApp = nil
        refreshMenu()
        scheduleNext()
    }

    @objc private func editInterval() {
        cancelTimer()
        defer { scheduleNext() }
        let lower = NSTextField(string: String(interval.lower))
        let upper = NSTextField(string: String(interval.upper))
        let grid = NSGridView(views: [[NSTextField(labelWithString: "最短（秒）"), lower],
                                      [NSTextField(labelWithString: "最长（秒）"), upper]])
        grid.column(at: 0).xPlacement = .trailing
        for field in [lower, upper] {
            field.widthAnchor.constraint(equalToConstant: 100).isActive = true
        }
        grid.rowSpacing = 8
        // NSAlert uses the accessory view's frame to reserve space for it.
        grid.setFrameSize(grid.fittingSize)
        let alert = NSAlert()
        alert.messageText = "设置晃动间隔"
        alert.informativeText = "输入 1–86400 之间的整数。两个值相同即为固定间隔。"
        alert.accessoryView = grid
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        alert.window.initialFirstResponder = lower
        NSApp.activate()
        while alert.runModal() == .alertFirstButtonReturn {
            let minimum = Int(lower.stringValue.trimmingCharacters(in: .whitespaces))
            let maximum = Int(upper.stringValue.trimmingCharacters(in: .whitespaces))
            if let minimum, let maximum, let value = Interval(lower: minimum, upper: maximum) {
                interval = value
                defaults.set(try? JSONEncoder().encode(value), forKey: "interval")
                refreshMenu()
                return
            }
            alert.informativeText = "请输入 1–86400 之间的整数，且最长间隔不能短于最短间隔。"
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }
}

private func runSelfTest() {
    precondition(Interval(lower: 0, upper: 1) == nil)
    precondition(Interval(lower: 3, upper: 2) == nil)
    precondition(Interval(lower: 1, upper: 86_401) == nil)
    precondition(Interval(lower: 3, upper: 3)!.next() == 3)
    let interval = Interval.standard
    let waits = Set((0..<100).map { _ in interval.next() })
    precondition(waits.count > 1 && waits.allSatisfy { (60...180).contains($0) })

    let displayBounds = CGRect(x: -1440, y: -900, width: 1440, height: 900)
    let selection = CGRect(x: 100, y: 50, width: 120, height: 12)
    let region = Region(display: 1, selection: selection, viewHeight: 900)
    let area = region.global(in: displayBounds)!
    precondition(area == CGRect(x: -1340, y: -62, width: 120, height: 12))
    precondition(region.global(in: CGRect(x: 0, y: 0, width: 1440, height: 800)) == nil)

    for cursor in [CGPoint.zero, CGPoint(x: area.midX, y: area.midY)] {
        for _ in 0..<100 {
            var motion = Motion(area: area, cursor: cursor)
            let first = motion.point(at: 0)
            let path = (1...120).map { motion.point(at: Double($0) / 60) }
            precondition(area.contains(first) && path.allSatisfy { area.contains($0) })
            precondition(path.contains { hypot($0.x - first.x, $0.y - first.y) > 1 })
            precondition(motion.point(at: 2.1) == path.last)
        }
    }
    print("通过：间隔、屏幕坐标、区域边界和 2 秒运动轨迹。")
}

if CommandLine.arguments.contains("--self-test") {
    runSelfTest()
} else {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = MouseWiggleApp()
    app.delegate = delegate
    app.run()
}
