import Foundation
import Darwin
import SystemConfiguration

/// A live session as Claude itself reports it in ~/.claude/sessions/<pid>.json.
private struct DeskSession {
    var sessionId: String
    var cwd: String?
    var name: String?
    var busy: Bool
    var statusAt: Double
    var updatedAt: Double
    var hostSessionId: String?
}

/// Merges Claude's own session files with hook state into crabs, and syncs them between machines.
final class Collector {
    let hostId: String
    let hostName: String
    var showAllIdle = false

    /// Crabs stay on screen once a chat was active, until removed by hand.
    private var kept: [String: CrabInfo] = [:]
    /// "host:id" -> time removed; a crab comes back if its chat becomes active again later.
    private(set) var removed: [String: Double] = [:]

    private(set) var acks: [String: Double] = [:]
    private var seenBusy = Set<String>()
    private var lastPublished: Data?
    private var lastPublishAt: Double = 0
    private var lastPrune: Double = 0

    init() {
        Paths.ensure(Paths.base)
        if let s = try? String(contentsOf: Paths.hostIdFile, encoding: .utf8),
           !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            hostId = s.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            hostId = UUID().uuidString.lowercased()
            try? hostId.write(to: Paths.hostIdFile, atomically: true, encoding: .utf8)
        }
        hostName = Self.machineLabel()
        if let d = try? Data(contentsOf: Paths.acksFile),
           let a = try? JSONDecoder().decode([String: Double].self, from: d) {
            acks = a
        }
        if let d = try? Data(contentsOf: Paths.keptFile),
           let k = try? JSONDecoder().decode([String: CrabInfo].self, from: d) {
            kept = k
        }
        if let d = try? Data(contentsOf: Paths.removedFile),
           let r = try? JSONDecoder().decode([String: Double].self, from: d) {
            removed = r.filter { Date().timeIntervalSince1970 - $0.value < 30 * 86400 }
        }
    }

    func remove(_ info: CrabInfo) {
        removed[info.host + ":" + info.id] = Date().timeIntervalSince1970
        if info.host == hostId { kept.removeValue(forKey: info.id) }
        if let d = try? JSONEncoder().encode(removed) { try? d.write(to: Paths.removedFile, options: .atomic) }
        saveKept()
    }

    func isRemoved(_ info: CrabInfo) -> Bool {
        guard let t = removed[info.host + ":" + info.id] else { return false }
        return info.since <= t
    }

    private var lastKeptData: Data?
    private func saveKept() {
        guard let d = try? JSONEncoder().encode(kept), d != lastKeptData else { return }
        lastKeptData = d
        try? d.write(to: Paths.keptFile, options: .atomic)
    }

    /// Machine label without the owner's name: "Alex's MacBook Pro" -> "MacBook Pro".
    /// Override with {"machineName": "..."} in ~/.claudepool/config.json.
    static func machineLabel() -> String {
        if let d = try? Data(contentsOf: Paths.configFile),
           let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
           let n = o["machineName"] as? String, !n.isEmpty { return n }
        let raw = (SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? "Mac"
        if let r = raw.range(of: #"^.+?['’]s\s+"#, options: .regularExpression) {
            let rest = String(raw[r.upperBound...])
            if !rest.isEmpty { return rest }
        }
        return raw
    }

    func ack(_ id: String) {
        acks[id] = Date().timeIntervalSince1970
        let cutoff = Date().timeIntervalSince1970 - 7 * 86400
        acks = acks.filter { $0.value > cutoff }
        if let d = try? JSONEncoder().encode(acks) { try? d.write(to: Paths.acksFile, options: .atomic) }
    }

    // MARK: Local

    private func readDesk() -> [String: DeskSession] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: Paths.claudeSessions, includingPropertiesForKeys: nil) else { return [:] }
        var out: [String: DeskSession] = [:]
        for f in files where f.pathExtension == "json" {
            guard let d = try? Data(contentsOf: f),
                  let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
                  let pid = o["pid"] as? Int,
                  let sid = o["sessionId"] as? String else { continue }
            if kill(pid_t(pid), 0) != 0 && errno != EPERM { continue }
            let status = (o["status"] as? String) ?? "idle"
            let s = DeskSession(
                sessionId: sid,
                cwd: o["cwd"] as? String,
                name: o["name"] as? String,
                busy: status != "idle",
                statusAt: ((o["statusUpdatedAt"] as? Double) ?? (o["updatedAt"] as? Double) ?? 0) / 1000,
                updatedAt: ((o["updatedAt"] as? Double) ?? 0) / 1000,
                hostSessionId: o["hostSessionId"] as? String
            )
            if let ex = out[sid], ex.updatedAt >= s.updatedAt { continue }
            out[sid] = s
        }
        return out
    }

    private func readHooks(now: Double) -> [String: HookState] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: Paths.hookDir, includingPropertiesForKeys: nil) else { return [:] }
        let prune = now - lastPrune > 600
        if prune { lastPrune = now }
        var out: [String: HookState] = [:]
        for f in files where f.pathExtension == "json" {
            guard let d = try? Data(contentsOf: f),
                  let h = try? JSONDecoder().decode(HookState.self, from: d) else { continue }
            if prune, now - h.lastEventAt > 3 * 86400 {
                try? fm.removeItem(at: f)
                try? fm.removeItem(at: f.deletingPathExtension().appendingPathExtension("lock"))
                continue
            }
            out[h.sessionId] = h
        }
        return out
    }

    private static func project(_ cwd: String?) -> String {
        guard let cwd, !cwd.isEmpty else { return "?" }
        if cwd.contains("scratch-workspaces") { return "No folder" }
        return (cwd as NSString).lastPathComponent
    }

    func collectLocal() -> [CrabInfo] {
        let now = Date().timeIntervalSince1970
        let desk = readDesk()
        let hooks = readHooks(now: now)

        var ids = Set(desk.keys)
        for (k, h) in hooks where desk[k] == nil && now - h.lastEventAt < 1800 { ids.insert(k) }

        var out: [CrabInfo] = []
        for id in ids {
            let d = desk[id]
            let h = hooks[id]
            var state = CrabState.idle
            var detail: String?
            var since = now
            var last = 0.0
            var agents = 0

            if let h {
                state = CrabState(rawValue: h.state) ?? .idle
                detail = h.detail
                since = h.stateSince
                last = h.lastEventAt
                agents = h.agents.count
                var stopped = false
                if let d {
                    // Claude's own status wins over hooks it missed: wake-ups from background
                    // tasks, and interrupts. Stopping a turn sends no Stop hook (but may still send
                    // a late PostToolUseFailure), so an idle chat that hooks call working/question
                    // for a few seconds was stopped. Its subagents were stopped with it.
                    if d.busy, state != .working, state != .question, d.statusAt > h.lastEventAt + 2 {
                        state = .working; detail = nil; since = d.statusAt
                    } else if !d.busy, state == .working || state == .question,
                              d.statusAt > h.stateSince - 1, now - d.statusAt > 2.5 {
                        state = .idle; detail = "Stopped"; since = max(d.statusAt, h.lastEventAt)
                        agents = 0
                        stopped = true
                    }
                }
                if !stopped, state == .done || state == .idle, agents > 0 || (h.bgUntil ?? 0) > now {
                    state = .background
                    detail = agents > 0 ? "\(agents) agent\(agents == 1 ? "" : "s") still running" : "Background task running"
                }
            } else if let d {
                // No hooks: infer "done" from a busy -> idle transition we saw ourselves.
                if d.busy { state = .working; seenBusy.insert(id) }
                else if seenBusy.contains(id) { state = .done }
                since = d.statusAt
            }
            if let d { last = max(last, d.statusAt) }

            if state == .done, let a = acks[id], a >= since { state = .idle }

            let cwd = d?.cwd ?? h?.cwd
            var name = d?.name ?? ""
            if name.isEmpty { name = h?.prompt ?? "" }
            if name.isEmpty { name = Self.project(cwd) }

            let info = CrabInfo(
                id: id, host: hostId, hostName: hostName, name: name, project: Self.project(cwd),
                state: state, detail: detail, since: since, lastActivity: last, agents: agents,
                hostSessionId: d?.hostSessionId ?? kept[id]?.hostSessionId
            )
            if isRemoved(info) { continue }
            if state != .idle || kept[id] != nil {
                kept[id] = info
                out.append(info)
            } else if showAllIdle {
                out.append(info)
            }
        }
        // Chats whose process is gone stay until removed.
        let liveIds = Set(out.map(\.id))
        for (id, var info) in kept where !liveIds.contains(id) && !ids.contains(id) {
            info.state = info.state == .done ? .done : .idle
            info.detail = info.state == .done ? nil : "Not running"
            info.agents = 0
            info.hostName = hostName
            if info.state == .done, let a = acks[id], a >= info.since { info.state = .idle; info.detail = "Not running" }
            kept[id] = info
            out.append(info)
        }
        saveKept()
        return out.sorted { $0.id < $1.id }
    }

    // MARK: Sync

    func publish(_ crabs: [CrabInfo]) {
        let now = Date().timeIntervalSince1970
        let key = try? JSONEncoder().encode(crabs)
        if key == lastPublished, now - lastPublishAt < 60 { return }
        let snap = HostSnapshot(host: hostId, hostName: hostName, updatedAt: now, crabs: crabs)
        guard let d = try? JSONEncoder().encode(snap) else { return }
        Paths.ensure(Paths.syncDir)
        if (try? d.write(to: Paths.syncDir.appendingPathComponent(hostId + ".json"), options: .atomic)) != nil {
            lastPublished = key
            lastPublishAt = now
        }
    }

    func readRemote() -> [HostSnapshot] {
        let fm = FileManager.default
        let now = Date().timeIntervalSince1970
        guard let files = try? fm.contentsOfDirectory(at: Paths.syncDir, includingPropertiesForKeys: nil) else { return [] }
        var out: [HostSnapshot] = []
        for f in files {
            let name = f.lastPathComponent
            if name.hasSuffix(".icloud") {
                try? fm.startDownloadingUbiquitousItem(at: f)
                continue
            }
            guard f.pathExtension == "json", name != hostId + ".json",
                  let d = try? Data(contentsOf: f),
                  let s = try? JSONDecoder().decode(HostSnapshot.self, from: d),
                  now - s.updatedAt < 300 else { continue }
            out.append(s)
        }
        return out.sorted { $0.hostName < $1.hostName }
    }
}
