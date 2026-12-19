import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var panel: NSPanel!
    private var den: DenView!
    private var statusItem: NSStatusItem!
    private let collector = Collector()
    private var remote: [HostSnapshot] = []
    private var current: [CrabInfo] = []
    private var lastTick = Date().timeIntervalSince1970
    private var lastCollect = 0.0
    private var lastRemote = 0.0
    private var crabsVisible = true

    func applicationDidFinishLaunching(_ note: Notification) {
        SpriteLibrary.load()
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        // Stays on the desktop it was shown on (Claude's); see relocateIfNeeded().
        panel.collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.alphaValue = CGFloat(Settings.shared.opacity)
        den = DenView(frame: .zero)
        den.onOpen = { [weak self] in self?.open($0) }
        den.onSeen = { [weak self] in self?.markSeen($0) }
        den.onRemove = { [weak self] in self?.remove($0) }
        den.onSettings = { SettingsWindow.show() }
        collector.showAllIdle = Settings.shared.showIdleChats
        panel.contentView = den
        placePanel()
        panel.orderFrontRegardless()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = CrabSprite.menuIcon()
        statusItem.button?.imagePosition = .imageLeading
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        let wnc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification,
                     NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            wnc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.scheduleRelocate() }
        }
        scheduleRelocate(after: 0.3)

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in self?.placePanel() }

        NotificationCenter.default.addObserver(forName: Settings.changed, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.collector.showAllIdle = Settings.shared.showIdleChats
            self.panel.alphaValue = CGFloat(Settings.shared.opacity)
            self.placePanel()
            self.scheduleRelocate(after: 0)
        }

        refresh(force: true)
        let timer = Timer(timeInterval: 1.0 / 24, repeats: true) { [weak self] _ in self?.frame() }
        RunLoop.main.add(timer, forMode: .common)
    }

    private var currentScreen: NSScreen?
    private var panelShown = true
    private var lastFollowCheck = 0.0
    private var followClaude: Bool { Settings.shared.followClaude }

    /// Display of the largest Claude window on the current Space, or nil if none is visible.
    private func claudeScreen() -> NSScreen? {
        let pids = Set(NSRunningApplication.runningApplications(withBundleIdentifier: "com.anthropic.claudefordesktop")
            .map { $0.processIdentifier })
        guard !pids.isEmpty,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        var best: CGRect?
        for w in list {
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t, pids.contains(pid),
                  (w[kCGWindowLayer as String] as? Int) == 0,
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat],
                  let width = b["Width"], let height = b["Height"], width > 300, height > 200 else { continue }
            let r = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: width, height: height)
            if best == nil || r.width * r.height > best!.width * best!.height { best = r }
        }
        guard let r = best, let primary = NSScreen.screens.first else { return nil }
        // CoreGraphics uses a top-left origin; AppKit a bottom-left one.
        let center = NSPoint(x: r.midX, y: primary.frame.height - r.midY)
        return NSScreen.screens.first { $0.frame.contains(center) } ?? primary
    }

    private var relocateWork: DispatchWorkItem?

    /// Debounced: runs only after a desktop switch or app activation has fully settled,
    /// so the crabs never flicker or land on a desktop mid-swipe.
    private func scheduleRelocate(after delay: Double = 0.8) {
        relocateWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.relocateIfNeeded() }
        relocateWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func relocateIfNeeded() {
        guard crabsVisible else { return }
        if !followClaude {
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            panel.orderFrontRegardless(); panelShown = true
            return
        }
        panel.collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        let running = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.anthropic.claudefordesktop").isEmpty
        guard running else { panel.orderOut(nil); panelShown = false; return }
        // Move only when Claude is in front on the desktop you are looking at and the crabs are not there.
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.anthropic.claudefordesktop",
              let screen = claudeScreen() else { return }
        if screen != currentScreen { placePanel(screen) }
        if !panelShown || !panel.isOnActiveSpace {
            panel.orderOut(nil)
            panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
            panel.orderFrontRegardless()
            panel.collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
            panelShown = true
        }
    }

    private func placePanel(_ target: NSScreen? = nil) {
        guard let screen = target ?? currentScreen ?? NSScreen.screens.first else { return }
        currentScreen = screen
        let vf = screen.visibleFrame
        panel.setFrame(vf, display: true)
        den.frame = NSRect(origin: .zero, size: vf.size)
        // "Size" setting: the scene is drawn in scaled-down units, AppKit scales it up.
        let z = CGFloat(max(0.5, Settings.shared.size))
        den.setBoundsSize(NSSize(width: vf.width / z, height: vf.height / z))
        den.needsDisplay = true
        refresh(force: true)
    }

    // MARK: Loop

    private func frame() {
        let now = Date().timeIntervalSince1970
        let dt = min(now - lastTick, 0.2)
        lastTick = now
        if now - lastCollect >= 1 { refresh(force: false) }

        guard crabsVisible, panelShown else { return }
        den.tick(dt: dt)

        // Click-through everywhere except over a crab.
        let mouse = NSEvent.mouseLocation
        let inWin = panel.convertPoint(fromScreen: mouse)
        let pt = den.convert(inWin, from: nil)
        let hit = panel.frame.contains(mouse) ? den.actor(at: pt) : nil
        if !den.busy, hit !== den.hovered { den.hovered = hit }
        panel.ignoresMouseEvents = hit == nil && !den.busy
    }

    private func refresh(force: Bool) {
        let now = Date().timeIntervalSince1970
        lastCollect = now
        let cmdFile = Paths.base.appendingPathComponent("demo-command")
        if let cmd = try? String(contentsOf: cmdFile, encoding: .utf8) {
            try? FileManager.default.removeItem(at: cmdFile)
            let parts = cmd.split(separator: " ").map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            if parts.count == 2, parts[0] == "corner", let c = Int(parts[1]).flatMap(Corner.init(rawValue:)) {
                Settings.shared.corner = c
            } else if parts.first == "settings" {
                SettingsWindow.show()
            } else if parts.count == 2, parts[0] == "remove-demo" {
                for c in current where c.id.hasPrefix("demo-") { collector.remove(c) }
            } else if parts.count == 2, parts[0] == "seen" {
                collector.ack(parts[1])
            } else if parts.count == 2 { den.demo(parts[0], id: parts[1]) }
        }
        let local = collector.collectLocal()
        collector.publish(local)
        if force || now - lastRemote >= 3 {
            remote = collector.readRemote()
            lastRemote = now
        }
        var all = local
        for snap in remote {
            for var c in snap.crabs {
                if c.state == .done, let a = collector.acks[c.id], a >= c.since {
                    c.state = .idle
                }
                c.hostName = snap.hostName
                all.append(c)
            }
        }
        all.removeAll { collector.isRemoved($0) }
        // Showcase mode: only the demo crabs, so a recording shows nothing private.
        if FileManager.default.fileExists(atPath: Paths.base.appendingPathComponent("showcase").path) {
            all.removeAll { !$0.id.hasPrefix("demo-") }
        }
        current = all
        den.setCrabs(crabsVisible ? all : [], localHost: collector.hostId)
        updateStatusTitle()
    }

    private func updateStatusTitle() {
        let working = current.filter { $0.state == .working || $0.state == .background }.count
        let question = current.filter { $0.state == .question }.count
        let done = current.filter { $0.state == .done }.count
        var parts: [String] = []
        if working > 0 { parts.append("\(working)") }
        if question > 0 { parts.append("?\(question)") }
        if done > 0 { parts.append("✓\(done)") }
        statusItem?.button?.title = parts.isEmpty ? "" : " " + parts.joined(separator: " ")
    }

    // MARK: Actions

    private func open(_ info: CrabInfo) {
        if info.state == .done { collector.ack(info.id) }
        if let hid = info.hostSessionId, info.host == collector.hostId,
           let url = URL(string: "claude://code/continue?session=\(hid)") {
            NSWorkspace.shared.open(url)
        } else {
            NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/Claude.app"))
        }
        refresh(force: false)
    }

    private func markSeen(_ info: CrabInfo) {
        collector.ack(info.id)
        refresh(force: false)
    }

    private func remove(_ info: CrabInfo) {
        collector.remove(info)
        refresh(force: false)
    }


    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if current.isEmpty {
            let i = NSMenuItem(title: "No active chats", action: nil, keyEquivalent: "")
            i.isEnabled = false
            menu.addItem(i)
        }
        let hosts = Dictionary(grouping: current, by: { $0.host })
        let order = hosts.keys.sorted { a, b in a == collector.hostId || (b != collector.hostId && a < b) }
        for h in order {
            let list = hosts[h] ?? []
            let header = NSMenuItem(title: h == collector.hostId ? "This Mac" : (list.first?.hostName ?? h), action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            let rank: [CrabState: Int] = [.question: 0, .done: 1, .working: 2, .background: 3, .idle: 4]
            for c in list.sorted(by: { rank[$0.state]! < rank[$1.state]! }) {
                let mark: String
                switch c.state {
                case .question: mark = "?"
                case .done: mark = "✓"
                case .working: mark = "●"
                case .background: mark = "◐"
                case .idle: mark = "○"
                }
                let agents = c.agents > 0 ? "  [\(c.agents) agents]" : ""
                let item = ClosureItem("\(mark)  \(c.name.prefix(44))  — \(DenView.statusLine(c).prefix(40))\(agents)") { [weak self] in
                    if c.host == self?.collector.hostId { self?.open(c) } else { self?.markSeen(c) }
                }
                item.indentationLevel = 1
                menu.addItem(item)
            }
        }
        menu.addItem(.separator())

        let show = ClosureItem("Show crabs") { [weak self] in
            guard let self else { return }
            self.crabsVisible.toggle()
            if self.crabsVisible { self.panel.orderFrontRegardless(); self.panelShown = true } else { self.panel.orderOut(nil); self.panelShown = false }
            self.scheduleRelocate(after: 0)
            self.refresh(force: true)
        }
        show.state = crabsVisible ? .on : .off
        menu.addItem(show)

        menu.addItem(.separator())
        if !HookInstaller.isInstalled() {
            menu.addItem(ClosureItem("⚠︎ Hooks not installed — open Settings") { SettingsWindow.show() })
        }
        menu.addItem(ClosureItem("Settings…", key: ",") { SettingsWindow.show() })
        menu.addItem(ClosureItem("Open sync folder") {
            Paths.ensure(Paths.syncDir)
            NSWorkspace.shared.open(Paths.syncDir)
        })
        menu.addItem(.separator())
        menu.addItem(ClosureItem("Quit Claude-Pool", key: "q") { NSApp.terminate(nil) })
    }
}

// MARK: - Entry

let args = CommandLine.arguments
if args.count > 1 {
    switch args[1] {
    case "hook":
        Hook.run()
    case "install-hooks":
        do { try HookInstaller.install(exe: Bundle.main.executablePath ?? args[0]); print("Hooks installed.") }
        catch { print("Failed: \(error)"); exit(1) }
        exit(0)
    case "uninstall-hooks":
        do { try HookInstaller.uninstall(); print("Hooks removed.") }
        catch { print("Failed: \(error)"); exit(1) }
        exit(0)
    case "sprites":
        SpriteLibrary.load()
        print("original:", SpriteLibrary.usingOriginal)
        for (k, v) in SpriteLibrary.anims.sorted(by: { $0.key < $1.key }) { print(k, v.w, v.h, v.frames.count, v.ax, v.ay, v.top) }
        exit(0)
    case "showcase":
        guard let script = Bundle.main.path(forResource: "showcase", ofType: "sh") else { print("showcase.sh missing"); exit(1) }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/zsh")
        task.arguments = [script] + args.dropFirst(2)
        try? task.run()
        task.waitUntilExit()
        exit(task.terminationStatus)
    case "settings":
        // Ask the running app to open its Settings window.
        Paths.ensure(Paths.base)
        try? "settings".write(to: Paths.base.appendingPathComponent("demo-command"), atomically: true, encoding: .utf8)
        exit(0)
    case "dump":
        let c = Collector()
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted]
        print(String(data: try! enc.encode(c.collectLocal()), encoding: .utf8)!)
        print("sync dir:", Paths.syncDir.path)
        exit(0)
    default:
        break
    }
}

if let bid = Bundle.main.bundleIdentifier,
   NSRunningApplication.runningApplications(withBundleIdentifier: bid).contains(where: { $0 != NSRunningApplication.current }) {
    exit(0)
}

Migration.run()
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
