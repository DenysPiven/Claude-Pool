import AppKit

/// Detects a video playing fullscreen inside Claude (HTML fullscreen), as opposed to
/// Claude itself being fullscreen. Reads Claude's accessibility tree: in video fullscreen
/// the page holds a single full-size element with an "exit full screen" control.
enum VideoWatch {
    private static let bundleID = "com.anthropic.claudefordesktop"
    private static var enabledPids = Set<pid_t>()

    static func askPermission() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func claudeVideoFullscreen() -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier == bundleID,
              AXIsProcessTrusted() else { current = nil; return false }
        let pid = front.processIdentifier
        let app = AXUIElementCreateApplication(pid)
        if !enabledPids.contains(pid) {
            // Chromium builds its accessibility tree only when asked.
            AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            enabledPids.insert(pid)
        }
        guard let window = attr(app, kAXFocusedWindowAttribute) as! AXUIElement?,
              let page = findWebArea(window, depth: 0) else { current = nil; return false }
        let kids = children(page)
        guard kids.count == 1, let video = kids.first,
              abs(size(video).width - size(page).width) < 4,
              abs(size(video).height - size(page).height) < 4 else { current = nil; return false }
        // The player hides its controls (and the button) when the mouse rests, so the
        // button is needed only to recognise the element; after that it is tracked as is.
        if let c = current, CFEqual(c, video) { return true }
        if hasExitFullscreen(video, depth: 0) { current = video; return true }
        current = nil
        return false
    }

    /// The element shown fullscreen, once recognised.
    private static var current: AXUIElement?

    private static func attr(_ e: AXUIElement, _ name: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }

    private static func children(_ e: AXUIElement) -> [AXUIElement] {
        attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    private static func size(_ e: AXUIElement) -> CGSize {
        var s = CGSize.zero
        if let v = attr(e, kAXSizeAttribute) { AXValueGetValue(v as! AXValue, .cgSize, &s) }
        return s
    }

    /// The largest web page in the window (the app's main page).
    private static func findWebArea(_ e: AXUIElement, depth: Int) -> AXUIElement? {
        if (attr(e, kAXRoleAttribute) as? String) == "AXWebArea" { return e }
        guard depth < 14 else { return nil }
        var best: AXUIElement?
        for c in children(e) {
            guard let w = findWebArea(c, depth: depth + 1) else { continue }
            if best == nil || size(w).width * size(w).height > size(best!).width * size(best!).height { best = w }
        }
        return best
    }

    private static func hasExitFullscreen(_ e: AXUIElement, depth: Int) -> Bool {
        if (attr(e, kAXRoleAttribute) as? String) == "AXButton",
           let d = attr(e, kAXDescriptionAttribute) as? String, d.lowercased().contains("exit full") { return true }
        guard depth < 5 else { return false }
        return children(e).contains { hasExitFullscreen($0, depth: depth + 1) }
    }
}
