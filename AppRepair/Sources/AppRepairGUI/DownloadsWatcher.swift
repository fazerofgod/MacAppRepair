import Foundation
@preconcurrency import UserNotifications
import RepairKit

/// Surveille un dossier (source vnode `.write` sur son descripteur) et signale les nouveaux .app/.dmg/.pkg
/// téléchargés (quarantaine présente, écriture terminée). La logique de décision est dans `NewItemDetector` ;
/// tout l'état est confiné à `queue`.
final class DownloadsWatcher: @unchecked Sendable {
    /// Appelé sur la file principale avec les chemins à signaler.
    var onNewItems: (@Sendable ([URL]) -> Void)?

    private let queue = DispatchQueue(label: "fr.apprepair.downloads-watcher")
    private var source: DispatchSourceFileSystemObject?
    private var detector: NewItemDetector?
    private var folder: URL?
    private var recheckScheduled = false
    private var generation = 0
    /// Intervalle du re-check différé tant que des éléments attendent leur stabilité.
    private let recheckDelay: TimeInterval = 1.5

    /// Dossier actuellement surveillé (nil si arrêté).
    var watchedFolder: URL? { queue.sync { folder } }

    /// Faux si le dossier n'a pas pu être ouvert (accès refusé, introuvable…) : rien n'est alors surveillé.
    @discardableResult
    func start(folder newFolder: URL) -> Bool {
        queue.sync {
            stopOnQueue()
            let fd = open(newFolder.path, O_EVTONLY)
            guard fd >= 0 else { return false }
            folder = newFolder
            // Les éléments déjà présents ne sont jamais signalés.
            detector = NewItemDetector(initialNames: DownloadWatchPolicy.listing(of: newFolder).map(\.name))
            let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: queue)
            src.setEventHandler { [weak self] in self?.scan() }
            src.setCancelHandler { close(fd) }
            source = src
            src.resume()
            return true
        }
    }

    func stop() { queue.sync { stopOnQueue() } }

    private func stopOnQueue() {
        generation += 1
        source?.cancel()
        source = nil; detector = nil; folder = nil; recheckScheduled = false
    }

    /// Sur `queue` : compare le dossier à l'état connu, signale, et programme un re-check si nécessaire.
    private func scan() {
        guard let folder else { return }
        let ready = detector?.update(listing: DownloadWatchPolicy.listing(of: folder), isQuarantined: {
            DownloadWatchPolicy.isQuarantined(folder.appendingPathComponent($0))
        }) ?? []
        if !ready.isEmpty {
            let urls = ready.map { folder.appendingPathComponent($0) }
            let callback = onNewItems
            DispatchQueue.main.async { callback?(urls) }
        }
        if detector?.hasPending == true, !recheckScheduled {
            recheckScheduled = true
            let gen = generation
            queue.asyncAfter(deadline: .now() + recheckDelay) { [weak self] in
                guard let self, gen == self.generation else { return }
                self.recheckScheduled = false
                self.scan()
            }
        }
    }
}

/// Notifications des téléchargements détectés (catégories avec actions Vérifier / Réparer / Installer).
enum DownloadNotifier {
    enum Action: String {
        case verify = "apprepair.verify", repair = "apprepair.repair", install = "apprepair.install"
    }

    static let appCategory = "apprepair.download.app"
    static let dmgCategory = "apprepair.download.dmg"
    static let pathKey = "path"

    /// UserNotifications exige un vrai bundle .app (sinon exception à l'appel de `current()`).
    static var isAvailable: Bool {
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app"
    }

    static func registerCategories() {
        guard isAvailable else { return }
        func action(_ a: Action, _ title: String) -> UNNotificationAction {
            UNNotificationAction(identifier: a.rawValue, title: title, options: [.foreground])
        }
        let app = UNNotificationCategory(identifier: appCategory, actions: [action(.verify, "Vérifier"), action(.repair, "Réparer")],
                                         intentIdentifiers: [], options: [])
        let dmg = UNNotificationCategory(identifier: dmgCategory, actions: [action(.verify, "Vérifier"), action(.install, "Installer")],
                                         intentIdentifiers: [], options: [])
        UNUserNotificationCenter.current().setNotificationCategories([app, dmg])
    }

    /// Demande l'autorisation (invite système la première fois seulement). Faux si indisponible ou refusée.
    static func requestAuthorization() async -> Bool {
        guard isAvailable else { return false }
        return (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    static func isAuthorized() async -> Bool {
        guard isAvailable else { return false }
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        return status == .authorized || status == .provisional
    }

    /// Poste la notification ; faux si elle n'a pas pu l'être (non autorisée, hors .app…).
    static func post(for url: URL) async -> Bool {
        guard await isAuthorized() else { return false }
        let isDMG = url.pathExtension.lowercased() == "dmg"
        let content = UNMutableNotificationContent()
        content.title = "Nouveau téléchargement"
        content.body = "« \(url.lastPathComponent) » provient d'Internet (quarantaine). "
            + (isDMG ? "Vérifier ou installer ?" : "Vérifier ou réparer ?")
        content.categoryIdentifier = isDMG ? dmgCategory : appCategory
        content.userInfo = [pathKey: url.path]
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        do { try await UNUserNotificationCenter.current().add(request); return true } catch { return false }
    }
}
