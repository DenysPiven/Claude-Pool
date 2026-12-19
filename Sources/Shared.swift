import Foundation
import Darwin

// MARK: - Paths

enum Paths {
    static let home = FileManager.default.homeDirectoryForCurrentUser
    static let base = home.appendingPathComponent(".claudepool", isDirectory: true)
    static let hookDir = base.appendingPathComponent("sessions", isDirectory: true)
    static let acksFile = base.appendingPathComponent("acks.json")
    static let keptFile = base.appendingPathComponent("kept.json")
    static let removedFile = base.appendingPathComponent("removed.json")
    static let configFile = base.appendingPathComponent("config.json")
    static let hostIdFile = base.appendingPathComponent("host-id")
    static let claudeSessions = home.appendingPathComponent(".claude/sessions", isDirectory: true)
    static let claudeSettings = home.appendingPathComponent(".claude/settings.json")
    static let launchAgent = home.appendingPathComponent("Library/LaunchAgents/com.local.claudepool.plist")

    /// Shared folder every machine writes its snapshot to. iCloud Drive by default,
    /// override with {"syncDir": "..."} in ~/.claudepool/config.json.
    static let syncDir: URL = {
        if let d = try? Data(contentsOf: configFile),
           let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
           let s = o["syncDir"] as? String, !s.isEmpty {
            return URL(fileURLWithPath: (s as NSString).expandingTildeInPath, isDirectory: true)
        }
        let icloud = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        if FileManager.default.fileExists(atPath: icloud.path) {
            return icloud.appendingPathComponent("Claude-Pool", isDirectory: true)
        }
        return base.appendingPathComponent("sync", isDirectory: true)
    }()

    static func ensure(_ u: URL) {
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    }
}

// MARK: - Models

enum CrabState: String, Codable {
    case working, question, done, background, idle
}

/// Per-session state written by the hook command.
struct HookState: Codable {
    var sessionId: String
    var cwd: String?
    var state: String
    var detail: String?
    var stateSince: Double
    var lastEventAt: Double
    var prompt: String?
    var agents: [String: Double]
    var bgUntil: Double?
}

/// What one crab shows. Also the unit synced between machines.
struct CrabInfo: Codable, Equatable {
    var id: String
    var host: String
    var hostName: String
    var name: String
    var project: String
    var state: CrabState
    var detail: String?
    var since: Double
    var lastActivity: Double
    var agents: Int
    var hostSessionId: String?
}

struct HostSnapshot: Codable {
    var host: String
    var hostName: String
    var updatedAt: Double
    var crabs: [CrabInfo]
}

// MARK: - Hook command

enum Hook {
    static func run() -> Never {
        let data = FileHandle.standardInput.readDataToEndOfFile()
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let rawSid = o["session_id"] as? String else { exit(0) }
        let sid = String(rawSid.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }.prefix(80))
        guard !sid.isEmpty else { exit(0) }
        let event = o["hook_event_name"] as? String ?? ""

        Paths.ensure(Paths.hookDir)
        let file = Paths.hookDir.appendingPathComponent(sid + ".json")
        let lockPath = Paths.hookDir.appendingPathComponent(sid + ".lock").path

        if event == "SessionEnd" {
            try? FileManager.default.removeItem(at: file)
            try? FileManager.default.removeItem(atPath: lockPath)
            exit(0)
        }

        let fd = open(lockPath, O_CREAT | O_RDWR, 0o644)
        if fd >= 0 { flock(fd, LOCK_EX) }

        let now = Date().timeIntervalSince1970
        var st = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(HookState.self, from: $0) }
            ?? HookState(sessionId: sid, state: "idle", stateSince: now, lastEventAt: now, agents: [:])
        apply(event: event, input: o, to: &st, now: now)
        if let enc = try? JSONEncoder().encode(st) { try? enc.write(to: file, options: .atomic) }

        if fd >= 0 { flock(fd, LOCK_UN); close(fd) }
        exit(0)
    }

    static func apply(event: String, input o: [String: Any], to st: inout HookState, now: Double) {
        let tool = o["tool_name"] as? String
        let toolInput = o["tool_input"] as? [String: Any]
        let fromSubagent = (o["agent_id"] as? String).map { !$0.isEmpty } ?? false
        if let cwd = o["cwd"] as? String { st.cwd = cwd }

        func set(_ s: String, _ d: String?) {
            if st.state != s { st.stateSince = now }
            st.state = s
            st.detail = d
        }

        switch event {
        case "SessionStart":
            break
        case "UserPromptSubmit":
            set("working", nil)
            if let p = o["prompt"] as? String {
                st.prompt = String(p.replacingOccurrences(of: "\n", with: " ").prefix(120))
            }
        case "PreToolUse":
            guard !fromSubagent, let tool else { break }
            switch tool {
            case "AskUserQuestion": set("question", "Asks you a question")
            case "ExitPlanMode": set("question", "Waiting for plan approval")
            default: set("working", describe(tool, toolInput))
            }
        case "PermissionRequest":
            guard !fromSubagent else { break }
            set("question", "Needs permission: " + (tool.map { describe($0, toolInput) } ?? "tool"))
        case "PostToolUse", "PostToolUseFailure":
            if tool == "Bash", (toolInput?["run_in_background"] as? Bool) == true {
                st.bgUntil = now + 900
            }
            if !fromSubagent, st.state == "question" { set("working", nil) }
        case "Notification":
            let msg = (o["message"] as? String) ?? ""
            if msg.lowercased().contains("permission") { set("question", msg) }
        case "Stop":
            set("done", nil)
        case "SubagentStart":
            let id = (o["agent_id"] as? String) ?? "anon-\(now)"
            st.agents[id] = now
        case "SubagentStop":
            if let id = o["agent_id"] as? String, st.agents[id] != nil {
                st.agents.removeValue(forKey: id)
            } else if let oldest = st.agents.min(by: { $0.value < $1.value })?.key {
                st.agents.removeValue(forKey: oldest)
            }
        default:
            break
        }
        st.agents = st.agents.filter { now - $0.value < 3 * 3600 }
        st.lastEventAt = now
    }

    static func describe(_ tool: String, _ input: [String: Any]?) -> String {
        let name = tool.hasPrefix("mcp__") ? (tool.components(separatedBy: "__").last ?? tool) : tool
        let i = input ?? [:]
        func s(_ k: String) -> String? {
            (i[k] as? String).map { $0.replacingOccurrences(of: "\n", with: " ") }
        }
        var arg: String?
        switch tool {
        case "Bash": arg = s("description") ?? s("command")
        case "Read", "Edit", "Write", "NotebookEdit": arg = s("file_path").map { ($0 as NSString).lastPathComponent }
        case "Grep", "Glob": arg = s("pattern")
        case "Agent", "Task": arg = s("description")
        case "WebSearch": arg = s("query")
        case "WebFetch": arg = s("url")
        default: arg = nil
        }
        if let a = arg, !a.isEmpty { return "\(name): \(a.prefix(60))" }
        return name
    }
}

// MARK: - Hook installation into ~/.claude/settings.json

enum HookInstaller {
    static let events = [
        "SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure",
        "PermissionRequest", "Notification", "Stop", "SubagentStart", "SubagentStop", "SessionEnd",
    ]
    static let toolEvents: Set<String> = ["PreToolUse", "PostToolUse", "PostToolUseFailure", "PermissionRequest"]
    static let marker = "Claude-Pool"
    static let legacyMarkers = ["CrabDen", "Tidepool", "Claudepool"]

    static func command(exe: String) -> String {
        "[ -x '\(exe)' ] && '\(exe)' hook || true"
    }

    private static func load() -> [String: Any] {
        guard let d = try? Data(contentsOf: Paths.claudeSettings),
              let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return [:] }
        return o
    }

    private static func save(_ o: [String: Any]) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: Paths.claudeSettings.path) {
            let backup = Paths.claudeSettings.deletingLastPathComponent()
                .appendingPathComponent("settings.json.claudepool-backup")
            try? fm.removeItem(at: backup)
            try? fm.copyItem(at: Paths.claudeSettings, to: backup)
        }
        let d = try JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys])
        try d.write(to: Paths.claudeSettings, options: .atomic)
    }

    private static func strip(_ hooks: [String: Any]) -> [String: Any] {
        var out: [String: Any] = [:]
        for (ev, v) in hooks {
            guard let groups = v as? [[String: Any]] else { out[ev] = v; continue }
            let kept = groups.filter { g in
                let hs = g["hooks"] as? [[String: Any]] ?? []
                return !hs.contains { h in
                    let c = h["command"] as? String ?? ""
                    return ([marker] + legacyMarkers).contains { c.contains($0) }
                }
            }
            if !kept.isEmpty { out[ev] = kept }
        }
        return out
    }

    /// Hooks left by an older build of the app (previous names).
    static func hasLegacy() -> Bool {
        guard let hooks = load()["hooks"] as? [String: Any] else { return false }
        return hooks.values.contains { v in
            (v as? [[String: Any]])?.contains { g in
                (g["hooks"] as? [[String: Any]])?.contains { h in
                    let c = h["command"] as? String ?? ""
                    return !c.contains(marker) && legacyMarkers.contains { c.contains($0) }
                } ?? false
            } ?? false
        }
    }

    static func isInstalled() -> Bool {
        guard let hooks = load()["hooks"] as? [String: Any] else { return false }
        return events.allSatisfy { ev in
            (hooks[ev] as? [[String: Any]])?.contains { g in
                (g["hooks"] as? [[String: Any]])?.contains { ($0["command"] as? String)?.contains(marker) == true } ?? false
            } ?? false
        }
    }

    static func install(exe: String) throws {
        var settings = load()
        var hooks = strip(settings["hooks"] as? [String: Any] ?? [:])
        let entry: [String: Any] = ["type": "command", "command": command(exe: exe), "timeout": 5]
        for ev in events {
            var groups = hooks[ev] as? [[String: Any]] ?? []
            var g: [String: Any] = ["hooks": [entry]]
            if toolEvents.contains(ev) { g["matcher"] = "*" }
            groups.append(g)
            hooks[ev] = groups
        }
        settings["hooks"] = hooks
        try save(settings)
    }

    static func uninstall() throws {
        var settings = load()
        let hooks = strip(settings["hooks"] as? [String: Any] ?? [:])
        if hooks.isEmpty { settings.removeValue(forKey: "hooks") } else { settings["hooks"] = hooks }
        try save(settings)
    }
}
