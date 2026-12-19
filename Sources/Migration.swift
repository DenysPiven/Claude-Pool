import Foundation

/// One-time upgrade from the app's previous names, Tidepool and Claudepool.
enum Migration {
    static func run() {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser

        // Data folder: kept crabs, acks, removed list, host id, config.
        let oldBase = home.appendingPathComponent(".tidepool", isDirectory: true)
        if fm.fileExists(atPath: oldBase.path) {
            if !fm.fileExists(atPath: Paths.base.path) {
                try? fm.moveItem(at: oldBase, to: Paths.base)
            } else {
                mergeFolder(oldBase, into: Paths.base)
                try? fm.removeItem(at: oldBase)
            }
        }

        // Preferences.
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "migratedFromTidepool") == nil {
            if let old = UserDefaults(suiteName: "com.local.tidepool")?.dictionaryRepresentation() {
                for key in ["corner", "sideOffset", "edgeOffset", "size", "perFloor", "maxFloors", "floorHeight",
                            "spacing", "opacity", "showSubagents", "showShelves", "showBubbles",
                            "followClaude", "showIdleChats"] {
                    if let v = old[key] { defaults.set(v, forKey: key) }
                }
            }
            defaults.set(true, forKey: "migratedFromTidepool")
        }

        // Launch at login.
        let oldAgent = home.appendingPathComponent("Library/LaunchAgents/com.local.tidepool.plist")
        if fm.fileExists(atPath: oldAgent.path) {
            try? fm.removeItem(at: oldAgent)
            LaunchAgent.set(true)
        }

        // Sync folder in iCloud Drive.
        for name in ["Claudepool", "Tidepool"] {
            let oldSync = Paths.syncDir.deletingLastPathComponent().appendingPathComponent(name, isDirectory: true)
            if fm.fileExists(atPath: oldSync.path), !fm.fileExists(atPath: Paths.syncDir.path) {
                try? fm.moveItem(at: oldSync, to: Paths.syncDir)
            }
        }

        // Hooks still pointing at the old app.
        if HookInstaller.hasLegacy() {
            try? HookInstaller.install(exe: Bundle.main.executablePath ?? "")
        }

        // The old app bundle.
        for dir in [home.appendingPathComponent("Applications"), URL(fileURLWithPath: "/Applications")] {
            for name in ["Tidepool", "Claudepool"] {
                let old = dir.appendingPathComponent(name + ".app")
                if fm.fileExists(atPath: old.appendingPathComponent("Contents/MacOS/" + name).path) {
                    try? fm.removeItem(at: old)
                }
            }
        }
    }

    /// Moves items that the new folder does not have yet; JSON dictionaries are merged.
    private static func mergeFolder(_ src: URL, into dst: URL) {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: src.path)) ?? [] {
            let a = src.appendingPathComponent(name), b = dst.appendingPathComponent(name)
            var isDir: ObjCBool = false
            if !fm.fileExists(atPath: b.path) {
                try? fm.moveItem(at: a, to: b)
            } else if fm.fileExists(atPath: a.path, isDirectory: &isDir), isDir.boolValue {
                mergeFolder(a, into: b)
            } else if name.hasSuffix(".json"), name != "config.json",
                      let old = (try? JSONSerialization.jsonObject(with: Data(contentsOf: a))) as? [String: Any],
                      var new = (try? JSONSerialization.jsonObject(with: Data(contentsOf: b))) as? [String: Any] {
                for (k, v) in old where new[k] == nil { new[k] = v }
                if let d = try? JSONSerialization.data(withJSONObject: new) { try? d.write(to: b) }
            } else if name == "host-id" {
                // Keep the old id so other Macs still recognize this one, and drop the
                // snapshot published under the temporary id, or this Mac shows up twice.
                if let tmp = try? String(contentsOf: b, encoding: .utf8) {
                    let id = tmp.trimmingCharacters(in: .whitespacesAndNewlines)
                    try? fm.removeItem(at: Paths.syncDir.appendingPathComponent(id + ".json"))
                }
                try? fm.removeItem(at: b)
                try? fm.moveItem(at: a, to: b)
            }
        }
    }
}
