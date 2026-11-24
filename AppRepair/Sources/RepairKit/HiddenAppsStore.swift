import Foundation

/// Apps masquées par l'utilisateur (faux positifs), persistées dans UserDefaults.
/// Correspondance par bundleID si disponible (survit à un déplacement), sinon par chemin standardisé.
public final class HiddenAppsStore {
    public struct Entry: Codable, Equatable, Identifiable, Sendable {
        public var bundleID: String?
        public var path: String
        public var displayName: String
        public var id: String { bundleID ?? path }
    }

    public static let defaultsKey = "hiddenApps"

    private let defaults: UserDefaults
    public private(set) var entries: [Entry]

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.defaultsKey),
           let decoded = try? JSONDecoder().decode([Entry].self, from: data) {
            entries = decoded
        } else {
            entries = []
        }
    }

    private static func normalized(_ url: URL) -> String { url.standardizedFileURL.path }

    /// Entrée correspondant à une app (par bundleID, sinon par chemin).
    public func entry(url: URL, bundleID: String?) -> Entry? {
        let path = Self.normalized(url)
        return entries.first { e in
            if let b = bundleID, let eb = e.bundleID { return b == eb }
            return e.path == path
        }
    }

    public func isHidden(url: URL, bundleID: String?) -> Bool {
        entry(url: url, bundleID: bundleID) != nil
    }

    public func hide(_ diagnosis: Diagnosis) {
        let new = Entry(bundleID: diagnosis.bundleID, path: Self.normalized(diagnosis.url),
                        displayName: diagnosis.displayName)
        if let old = entry(url: diagnosis.url, bundleID: diagnosis.bundleID) {
            entries.removeAll { $0.id == old.id }
        }
        entries.append(new)
        save()
    }

    public func unhide(_ id: String) {
        entries.removeAll { $0.id == id }
        save()
    }

    public func unhideAll() {
        entries.removeAll()
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(entries) { defaults.set(data, forKey: Self.defaultsKey) }
    }
}
