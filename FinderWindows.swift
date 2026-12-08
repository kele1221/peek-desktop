import AppKit

enum FinderWindows {
    private static var minimized = false
    private static let queue = DispatchQueue(label: "com.kewei.peekdesktop.finder")

    /// Permission-free check: does Finder own any visible window right now?
    static func hasOpenWindows() -> Bool {
        guard let finder = NSWorkspace.shared.runningApplications
            .first(where: { $0.bundleIdentifier == "com.apple.finder" }) else { return false }
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        return list.contains {
            ($0[kCGWindowOwnerPID as String] as? Int32) == finder.processIdentifier
                && ($0[kCGWindowLayer as String] as? Int) == 0
                && ($0[kCGWindowAlpha as String] as? Double ?? 1) > 0
        }
    }

    static func minimizeAll(completion: @escaping (Bool) -> Void) {
        queue.async {
            let ok = run("tell application \"Finder\" to set collapsed of every window to true")
            DispatchQueue.main.async {
                if ok { minimized = true }
                completion(ok)
            }
        }
    }

    static func restoreAll() {
        guard minimized else { return }
        minimized = false
        queue.async {
            _ = run("tell application \"Finder\" to set collapsed of every window to false")
        }
    }

    private static func run(_ source: String) -> Bool {
        guard let script = NSAppleScript(source: source) else { return false }
        var error: NSDictionary?
        script.executeAndReturnError(&error)
        if let error = error {
            peekLog("finder applescript failed: \(error)")
            return false
        }
        return true
    }
}
