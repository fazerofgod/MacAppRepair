import Foundation

/// Liste les `.app` installées.
///
/// Contrat du flux : pour chaque app, une première émission rapide (`isComplete == false`,
/// `signature == .unknown`) puis, plus tard, une émission complète (`isComplete == true`, signature
/// vérifiée en mode shallow, parallélisme borné). Par défaut (`validateResources == false`) la signature est
/// vérifiée sans hasher toutes les ressources (rapide) : une app aux ressources altérées peut apparaître
/// « Valide » ; le moteur de réparation, lui, fait toujours la vérification complète. Les émissions complètes remplacent les rapides
/// (même `url`/`id`).
public struct AppScanner: Sendable {
    public static var defaultRoots: [URL] {
        [URL(fileURLWithPath: "/Applications"),
         FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
    }

    private let diagnoser: Diagnoser
    private let maxConcurrency: Int
    private let validateResources: Bool

    public init(diagnoser: Diagnoser = Diagnoser(), maxConcurrency: Int = 4, validateResources: Bool = false) {
        self.diagnoser = diagnoser
        self.validateResources = validateResources
        self.maxConcurrency = max(1, maxConcurrency)
    }

    /// `.app` de profondeur 1 et 2 (ex. /Applications/Utilities/X.app), triées par chemin.
    public static func findApps(in roots: [URL]) -> [URL] {
        let fm = FileManager.default
        func children(_ dir: URL) -> [URL] {
            (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
                                         options: [.skipsHiddenFiles])) ?? []
        }
        var apps: [URL] = []
        for root in roots {
            for child in children(root) {
                if child.pathExtension.lowercased() == "app" { apps.append(child); continue }
                let v = try? child.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
                guard v?.isDirectory == true, v?.isPackage != true else { continue }
                apps += children(child).filter { $0.pathExtension.lowercased() == "app" }
            }
        }
        return apps.sorted { $0.path < $1.path }
    }

    public func scan(roots: [URL] = AppScanner.defaultRoots) -> AsyncStream<Diagnosis> {
        AsyncStream { continuation in
            let task = Task {
                let apps = Self.findApps(in: roots)
                for app in apps { continuation.yield(diagnoser.quick(app)) }
                await withTaskGroup(of: Void.self) { group in
                    var it = apps.makeIterator()
                    let validate = validateResources
                    func launch() {
                        guard !Task.isCancelled, let app = it.next() else { return }
                        group.addTask {
                            continuation.yield(await diagnoser.diagnose(app, deepSignatureCheck: false, validateResources: validate))
                        }
                    }
                    for _ in 0..<maxConcurrency { launch() }
                    while await group.next() != nil { launch() }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
