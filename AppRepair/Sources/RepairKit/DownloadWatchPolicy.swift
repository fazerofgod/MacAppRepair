import Foundation

/// Règles pures de la surveillance d'un dossier de téléchargements : quels noms sont éligibles,
/// et à partir de quand un nouvel élément est considéré comme complet.
public enum DownloadWatchPolicy {
    /// Extensions surveillées (.zip volontairement exclu : trop de faux positifs).
    public static let watchedExtensions: Set<String> = ["app", "dmg", "pkg"]
    /// Extensions des téléchargements en cours (Safari, Chrome, Firefox, Opera…).
    public static let partialExtensions: Set<String> = ["download", "crdownload", "part", "partial", "opdownload"]
    /// Âge minimal (dernière modification) au-delà duquel un élément est jugé stable.
    public static let minimumAge: TimeInterval = 2

    /// Nom éligible : visible, non partiel, extension surveillée.
    public static func isEligibleName(_ name: String) -> Bool {
        guard !name.hasPrefix(".") else { return false }
        let ext = (name as NSString).pathExtension.lowercased()
        return watchedExtensions.contains(ext) && !partialExtensions.contains(ext)
    }

    /// Empreinte d'un élément pour juger de sa stabilité (taille + date de modification).
    public struct Stamp: Equatable, Sendable {
        public var size: Int64
        public var modified: Date
        public init(size: Int64, modified: Date) { self.size = size; self.modified = modified }
    }

    public struct Entry: Equatable, Sendable {
        public var name: String
        public var stamp: Stamp
        public init(name: String, stamp: Stamp) { self.name = name; self.stamp = stamp }
    }

    /// Contenu d'un dossier (hors éléments cachés). Pour un dossier (.app), la date est celle du dossier lui-même.
    public static func listing(of folder: URL) -> [Entry] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                                 options: [.skipsHiddenFiles])) ?? []
        return urls.map { u in
            let v = try? u.resourceValues(forKeys: Set(keys))
            return Entry(name: u.lastPathComponent,
                         stamp: Stamp(size: Int64(v?.fileSize ?? 0), modified: v?.contentModificationDate ?? .distantPast))
        }
    }

    /// Vrai si l'élément porte `com.apple.quarantine` (sans toucher à la signature : lecture d'xattr seule).
    public static func isQuarantined(_ url: URL) -> Bool {
        if case .present = XAttr.presence(url.path, XAttr.quarantine) { return true }
        return false
    }
}

/// Détecte les nouveaux éléments d'un dossier entre deux instantanés.
/// Logique pure (état + horloge + test de quarantaine injectés) ; l'appelant la ré-interroge périodiquement
/// tant que `hasPending` est vrai.
public struct NewItemDetector: Sendable {
    /// Noms déjà vus : instantané initial, éléments traités (notifiés ou sans quarantaine).
    private var settled: Set<String>
    /// Candidats vus au passage précédent, en attente de stabilité.
    private var pending: [String: DownloadWatchPolicy.Stamp] = [:]
    /// Passages sans quarantaine déjà constatés par nom (la quarantaine peut être posée après la fin de l'écriture).
    private var missingQuarantine: [String: Int] = [:]
    private let minimumAge: TimeInterval
    private let quarantineAttempts: Int

    /// `quarantineAttempts` : nombre de passages (à ~1,5 s d'intervalle) avant de classer un élément stable sans quarantaine.
    public init(initialNames: [String], minimumAge: TimeInterval = DownloadWatchPolicy.minimumAge,
                quarantineAttempts: Int = 4) {
        self.settled = Set(initialNames)
        self.minimumAge = minimumAge
        self.quarantineAttempts = max(1, quarantineAttempts)
    }

    /// Des candidats attendent encore un passage de confirmation.
    public var hasPending: Bool { !pending.isEmpty }

    /// Compare le contenu actuel du dossier à l'état connu et renvoie les noms à signaler (une seule fois par nom).
    /// Stable = empreinte inchangée depuis le passage précédent, ou dernière modification vieille d'au moins `minimumAge`.
    /// Un nom qui disparaît est oublié : un nouveau téléchargement du même nom sera de nouveau signalé.
    /// Un élément stable mais sans quarantaine est réessayé `quarantineAttempts` fois, puis ignoré (il n'a pas été téléchargé).
    public mutating func update(listing: [DownloadWatchPolicy.Entry], now: Date = Date(),
                                isQuarantined: (String) -> Bool) -> [String] {
        let present = Set(listing.map(\.name))
        settled.formIntersection(present)
        pending = pending.filter { present.contains($0.key) }
        missingQuarantine = missingQuarantine.filter { present.contains($0.key) }

        var ready: [String] = []
        for e in listing where !settled.contains(e.name) && DownloadWatchPolicy.isEligibleName(e.name) {
            let previous = pending[e.name]
            let stable = previous == e.stamp || now.timeIntervalSince(e.stamp.modified) >= minimumAge
            guard stable else { pending[e.name] = e.stamp; continue }
            if isQuarantined(e.name) {
                pending[e.name] = nil; missingQuarantine[e.name] = nil
                settled.insert(e.name)
                ready.append(e.name)
            } else {
                let tries = (missingQuarantine[e.name] ?? 0) + 1
                if tries >= quarantineAttempts {
                    pending[e.name] = nil; missingQuarantine[e.name] = nil
                    settled.insert(e.name)
                } else {
                    missingQuarantine[e.name] = tries
                    pending[e.name] = e.stamp   // reste en attente : nouveau test au prochain passage
                }
            }
        }
        return ready.sorted()
    }
}
