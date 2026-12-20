import AppKit

/// A short word and a color per chat, so identical crabs can be told apart at a glance.
/// Both are picked automatically and can be overridden from the crab's menu.
enum ChatTags {
    static let colors: [(name: String, hex: UInt32)] = [
        ("Teal", 0x4FD1C5), ("Blue", 0x6CA6FF), ("Violet", 0xB18CFF), ("Pink", 0xFF7EB6),
        ("Yellow", 0xF5D547), ("Green", 0x7BD88F), ("Red", 0xFF6B6B), ("White", 0xE8E8E8),
    ]
    private static let d = UserDefaults.standard
    private static let stopWords: Set<String> = [
        "the", "a", "an", "and", "for", "to", "of", "in", "on", "with", "fix", "add", "make", "help", "how",
        "what", "why", "can", "please", "check", "update", "new", "my", "is", "it", "do", "use", "get", "set",
        "та", "і", "й", "з", "із", "в", "у", "на", "як", "що", "до", "для", "по", "це", "зроби", "додай",
    ]

    static func colorIndex(_ id: String) -> Int {
        if let i = (d.dictionary(forKey: "tagColors") as? [String: Int])?[id], colors.indices.contains(i) { return i }
        var h: UInt32 = 2166136261                      // FNV-1a: stable across launches
        for b in id.utf8 { h = (h ^ UInt32(b)) &* 16777619 }
        return Int(h % UInt32(colors.count))
    }

    static func color(_ id: String) -> CGColor { Palette.c(colors[colorIndex(id)].hex) }

    static func word(_ info: CrabInfo) -> String {
        if let w = (d.dictionary(forKey: "tagWords") as? [String: String])?[info.id], !w.isEmpty { return w }
        return autoWord(info.name.isEmpty ? info.project : info.name)
    }

    static func autoWord(_ title: String) -> String {
        let tokens = title.components(separatedBy: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "/:,.;()[]\"'«»—")))
            .map { $0.trimmingCharacters(in: .punctuationCharacters) }
            .filter { $0.count >= 2 }
        let pick = tokens.first { !stopWords.contains($0.lowercased()) && $0.count >= 3 } ?? tokens.first ?? "chat"
        return pick.count > 10 ? String(pick.prefix(9)) + "…" : pick
    }

    static func setColor(_ id: String, _ index: Int?) { update("tagColors", id, index) }
    static func setWord(_ id: String, _ word: String?) { update("tagWords", id, word?.isEmpty == true ? nil : word) }

    private static func update<T>(_ key: String, _ id: String, _ value: T?) {
        var dict = d.dictionary(forKey: key) ?? [:]
        dict[id] = value
        d.set(dict, forKey: key)
        NotificationCenter.default.post(name: Settings.changed, object: nil)
    }
}
