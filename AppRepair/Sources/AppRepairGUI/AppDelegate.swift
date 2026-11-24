import AppKit
import UserNotifications
import RepairKit

/// Intégration système : Dock / « Ouvrir avec » / Service Finder / notifications.
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    /// Ouvre une nouvelle fenêtre principale (renseigné par la vue de la barre des menus, qui a accès à `openWindow`).
    nonisolated(unsafe) static var openMainWindow: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if DownloadNotifier.isAvailable {
            UNUserNotificationCenter.current().delegate = self
            DownloadNotifier.registerCategories()
        }
        Task { @MainActor in AppModel.shared.setUpAutomation() }
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
        // Lancé hors .app (binaire brut) : forcer une vraie app au premier plan.
        NSApp.setActivationPolicy(.regular)
        // Laisser SwiftUI créer la fenêtre, puis l'amener devant l'utilisateur.
        DispatchQueue.main.async { Self.bringMainWindowToFront() }
    }

    /// Détache au mieux les volumes montés par une installation en cours.
    func applicationWillTerminate(_ notification: Notification) {
        DMGInstaller.detachActiveMounts()
    }

    /// Fenêtre principale (hors Réglages et panneaux), si elle existe.
    static func mainWindow() -> NSWindow? {
        NSApp.windows.first {
            $0.canBecomeMain && ($0.title == "App Repair" || ($0.identifier?.rawValue.hasPrefix("main") ?? false))
        }
    }

    /// Ramène la fenêtre principale ; si elle a été fermée, la recrée (action `openWindow`, sinon « réouverture » de l'app).
    static func showMainWindow(open: (() -> Void)? = nil) {
        if mainWindow() != nil { bringMainWindowToFront(); return }
        NSApp.activate(ignoringOtherApps: true)
        if let open = open ?? openMainWindow {
            open()
        } else if Bundle.main.bundleURL.pathExtension == "app" {
            // Équivaut à un clic sur l'icône du Dock : SwiftUI recrée la fenêtre.
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: NSWorkspace.OpenConfiguration(),
                                               completionHandler: nil)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { bringMainWindowToFront() }
    }

    /// Fermer la fenêtre ne quitte pas l'app tant que l'icône de barre des menus ou la surveillance est active.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !(Prefs.menuBarIconEnabled || Prefs.watchDownloadsEnabled)
    }

    /// Clic sur le Dock sans fenêtre visible : laisser SwiftUI recréer la fenêtre principale.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { true }

    // MARK: Notifications

    /// Affiche aussi les notifications quand l'app est au premier plan.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let path = response.notification.request.content.userInfo[DownloadNotifier.pathKey] as? String
        let action = response.actionIdentifier
        Task { @MainActor in AppModel.shared.handleNotification(actionID: action, path: path) }
        completionHandler()
    }

    /// Active l'app et centre la fenêtre principale sur l'écran qui contient la souris
    /// (évite qu'elle s'ouvre, invisible, sur un autre moniteur).
    static func bringMainWindowToFront() {
        NSApp.activate(ignoringOtherApps: true)
        guard let window = mainWindow() ?? NSApp.windows.first(where: { $0.canBecomeMain }) else { return }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        if let visible = screen?.visibleFrame, !visible.intersects(window.frame) || screen != window.screen {
            var frame = window.frame
            frame.size.width = min(frame.width, visible.width)
            frame.size.height = min(frame.height, visible.height)
            frame.origin.x = visible.midX - frame.width / 2
            frame.origin.y = visible.midY - frame.height / 2
            window.setFrame(frame, display: true)
        }
        window.makeKeyAndOrderFront(nil)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in
            AppModel.shared.add(urls: urls.filter { $0.isFileURL })
            AppModel.shared.tab = .repair
            AppDelegate.bringMainWindowToFront()
        }
    }

    /// Service Finder « Réparer avec App Repair » (NSMessage `repairFiles`).
    @objc func repairFiles(_ pboard: NSPasteboard, userData: String,
                           error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = (pboard.readObjects(forClasses: [NSURL.self],
                                       options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        guard !urls.isEmpty else { error.pointee = "Aucun fichier reçu." as NSString; return }
        application(NSApp, open: urls)
    }
}
