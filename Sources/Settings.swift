import AppKit
import SwiftUI

enum Corner: Int, CaseIterable, Identifiable {
    case bottomRight, bottomLeft, topRight, topLeft
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .bottomRight: return "Bottom right"
        case .bottomLeft: return "Bottom left"
        case .topRight: return "Top right"
        case .topLeft: return "Top left"
        }
    }
    var isLeft: Bool { self == .bottomLeft || self == .topLeft }
    var isTop: Bool { self == .topRight || self == .topLeft }
}

/// User preferences, stored in UserDefaults. Any change posts `Settings.changed`.
final class Settings: ObservableObject {
    static let shared = Settings()
    static let changed = Notification.Name("ClaudePoolSettingsChanged")

    private let d = UserDefaults.standard

    @Published var corner: Corner { didSet { save(corner.rawValue, "corner") } }
    /// Distance from the side edge of the screen, in points.
    @Published var sideOffset: Double { didSet { save(sideOffset, "sideOffset") } }
    /// Distance from the bottom (or top) edge of the screen, in points.
    @Published var edgeOffset: Double { didSet { save(edgeOffset, "edgeOffset") } }
    /// Overall size multiplier.
    @Published var size: Double { didSet { save(size, "size") } }
    /// Actual drawing scale: 1× in the settings is 0.9 of the sprite's native size.
    var zoom: Double { size * 0.9 }
    @Published var perFloor: Int { didSet { save(perFloor, "perFloor") } }
    @Published var maxFloors: Int { didSet { save(maxFloors, "maxFloors") } }
    @Published var floorHeight: Double { didSet { save(floorHeight, "floorHeight") } }
    @Published var spacing: Double { didSet { save(spacing, "spacing") } }
    @Published var opacity: Double { didSet { save(opacity, "opacity") } }
    @Published var showSubagents: Bool { didSet { save(showSubagents, "showSubagents") } }
    @Published var showShelves: Bool { didSet { save(showShelves, "showShelves") } }
    @Published var showBubbles: Bool { didSet { save(showBubbles, "showBubbles") } }
    @Published var showLabels: Bool { didSet { save(showLabels, "showLabels") } }
    @Published var followClaude: Bool { didSet { save(followClaude, "followClaude") } }
    @Published var showIdleChats: Bool { didSet { save(showIdleChats, "showIdleChats") } }
    @Published var hideDuringVideo: Bool { didSet { save(hideDuringVideo, "hideFullscreenVideo") } }

    private init() {
        corner = Corner(rawValue: d.object(forKey: "corner") as? Int ?? 0) ?? .bottomRight
        sideOffset = d.object(forKey: "sideOffset") as? Double ?? 0
        edgeOffset = d.object(forKey: "edgeOffset") as? Double ?? 0
        size = d.object(forKey: "size") as? Double ?? 1
        perFloor = d.object(forKey: "perFloor") as? Int ?? 3
        maxFloors = d.object(forKey: "maxFloors") as? Int ?? 10
        floorHeight = d.object(forKey: "floorHeight") as? Double ?? 100
        spacing = d.object(forKey: "spacing") as? Double ?? 112
        opacity = d.object(forKey: "opacity") as? Double ?? 1
        showSubagents = d.object(forKey: "showSubagents") as? Bool ?? true
        showShelves = d.object(forKey: "showShelves") as? Bool ?? true
        showBubbles = d.object(forKey: "showBubbles") as? Bool ?? true
        showLabels = d.object(forKey: "showLabels") as? Bool ?? true
        followClaude = d.object(forKey: "followClaude") as? Bool ?? true
        showIdleChats = d.object(forKey: "showIdleChats") as? Bool ?? false
        hideDuringVideo = d.object(forKey: "hideFullscreenVideo") as? Bool ?? true
    }

    private func save(_ value: Any, _ key: String) {
        d.set(value, forKey: key)
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }

    func resetLayout() {
        corner = .bottomRight
        sideOffset = 0
        edgeOffset = 0
        size = 1
        perFloor = 3
        maxFloors = 10
        floorHeight = 100
        spacing = 112
        opacity = 1
    }
}

// MARK: - Window

struct SettingsView: View {
    @ObservedObject var s = Settings.shared
    @State private var launchAtLogin = LaunchAgent.isEnabled
    @State private var hooksInstalled = HookInstaller.isInstalled()
    @State private var hookError: String?

    var body: some View {
        Form {
            Section("Placement") {
                Picker("Corner", selection: $s.corner) {
                    ForEach(Corner.allCases) { Text($0.title).tag($0) }
                }
                slider("Distance from side", value: $s.sideOffset, range: 0...600, unit: "pt")
                slider(s.corner.isTop ? "Distance from top" : "Distance from bottom",
                       value: $s.edgeOffset, range: 0...400, unit: "pt")
                slider("Size", value: $s.size, range: 0.6...1.6, step: 0.1, format: "%.1f×")
            }
            Section("House") {
                Stepper("Crabs per floor: \(s.perFloor)", value: $s.perFloor, in: 1...8)
                Stepper("Max floors: \(s.maxFloors)  (the rest show as +N)", value: $s.maxFloors, in: 1...10)
                slider("Floor height", value: $s.floorHeight, range: 70...180, step: 5, unit: "pt")
                slider("Space between crabs", value: $s.spacing, range: 70...200, step: 5, unit: "pt")
            }
            Section("Look") {
                slider("Opacity", value: $s.opacity, range: 0.3...1, step: 0.05, format: "%.2f")
                Toggle("Show subagents on the crab's back", isOn: $s.showSubagents)
                Toggle("Show bubbles (?, done!, zZ)", isOn: $s.showBubbles)
                Toggle("Show chat labels (word + color)", isOn: $s.showLabels)
                Toggle("Show floor shelves", isOn: $s.showShelves)
            }
            Section("Behavior") {
                Toggle("Only on the desktop where Claude is open", isOn: $s.followClaude)
                Toggle("Show idle chats that never finished a task", isOn: $s.showIdleChats)
                Toggle("Hide during fullscreen video in Claude", isOn: $s.hideDuringVideo)
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { LaunchAgent.set($0) }
            }
            Section("Claude Code hooks") {
                HStack {
                    Text(hooksInstalled ? "Installed in ~/.claude/settings.json" : "Not installed")
                        .foregroundStyle(hooksInstalled ? Color.secondary : Color.orange)
                    Spacer()
                    Button(hooksInstalled ? "Remove" : "Install") { toggleHooks() }
                }
                if let hookError { Text(hookError).foregroundStyle(.red).font(.caption) }
            }
            HStack {
                Button("Reset layout") { s.resetLayout() }
                Spacer()
                Text("Claude-Pool \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")")
                    .foregroundStyle(.secondary).font(.caption)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 720)
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>,
                        step: Double = 10, unit: String = "", format: String = "%.0f") -> some View {
        HStack {
            Text(title)
            Slider(value: value, in: range, step: step)
            Text(String(format: format, value.wrappedValue) + (unit.isEmpty ? "" : " " + unit))
                .monospacedDigit().foregroundStyle(.secondary).frame(width: 56, alignment: .trailing)
        }
    }

    private func toggleHooks() {
        do {
            if hooksInstalled { try HookInstaller.uninstall() }
            else { try HookInstaller.install(exe: Bundle.main.executablePath ?? "") }
            hookError = nil
        } catch {
            hookError = error.localizedDescription
        }
        hooksInstalled = HookInstaller.isInstalled()
    }
}

final class SettingsWindow {
    private static var window: NSWindow?

    static func show() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView()))
            w.title = "Claude-Pool Settings"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

enum LaunchAgent {
    static var isEnabled: Bool { FileManager.default.fileExists(atPath: Paths.launchAgent.path) }

    static func set(_ on: Bool) {
        let fm = FileManager.default
        if !on { try? fm.removeItem(at: Paths.launchAgent); return }
        let plist: [String: Any] = [
            "Label": "com.local.claudepool",
            "ProgramArguments": [Bundle.main.executablePath ?? ""],
            "RunAtLoad": true,
            "ProcessType": "Interactive",
        ]
        Paths.ensure(Paths.launchAgent.deletingLastPathComponent())
        if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
            try? data.write(to: Paths.launchAgent)
        }
    }
}
