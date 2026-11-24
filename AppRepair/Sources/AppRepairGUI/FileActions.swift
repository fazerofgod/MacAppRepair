import AppKit

/// Ouverture / révélation d'un élément. Le résultat est traduit en message par l'appelant.
enum FileActions {
    enum Result { case done, notFound }

    private static func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    static func open(_ url: URL) -> Result {
        guard exists(url) else { return .notFound }
        if url.pathExtension == "app" {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
        } else {
            NSWorkspace.shared.open(url)
        }
        return .done
    }

    // MARK: Dossier par défaut de « Choisir… »

    static let defaultFolderKey = "defaultChooseFolder"
    static let defaultFolderPath = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Downloads").path

    /// Dossier réglé s'il existe encore, sinon le dossier personnel.
    static var chooseStartFolder: URL {
        let path = UserDefaults.standard.string(forKey: defaultFolderKey) ?? defaultFolderPath
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    /// Dossier par défaut configuré, seulement s'il existe (sans repli : on ne surveille pas le dossier personnel).
    static var configuredFolder: URL? {
        let path = UserDefaults.standard.string(forKey: defaultFolderKey) ?? defaultFolderPath
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// Sélecteur de dossier (réglage du dossier par défaut).
    @MainActor static func pickFolder(startingAt path: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choisir"
        panel.directoryURL = URL(fileURLWithPath: path, isDirectory: true)
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// Sélecteur d'éléments à réparer (fichiers, apps, dossiers), ouvert dans le dossier par défaut.
    @MainActor static func pickItems() -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.treatsFilePackagesAsDirectories = false
        panel.prompt = "Ajouter"
        panel.directoryURL = chooseStartFolder
        return panel.runModal() == .OK ? panel.urls : []
    }

    /// Sélectionne l'élément dans le Finder ; s'il a disparu, ouvre le parent existant le plus proche.
    static func reveal(_ url: URL) -> Result {
        if exists(url) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
            return .done
        }
        var parent = url.deletingLastPathComponent()
        while parent.path != "/", !exists(parent) { parent = parent.deletingLastPathComponent() }
        NSWorkspace.shared.open(parent)
        return .notFound
    }
}
