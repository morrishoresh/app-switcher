import AppKit

/// How often each app was activated, by bundle path, kept across launches.
enum AppUsage {
    private static let key = "appUseCounts"

    static var counts: [String: Int] {
        UserDefaults.standard.dictionary(forKey: key) as? [String: Int] ?? [:]
    }

    static func record(_ app: NSRunningApplication) {
        guard app.activationPolicy == .regular, let url = app.bundleURL else { return }
        var counts = self.counts
        counts[path(url), default: 0] += 1
        UserDefaults.standard.set(counts, forKey: key)
    }

    /// The bundle's path with symlinks resolved, the same for an app found on disk and the running one.
    static func path(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }
}
