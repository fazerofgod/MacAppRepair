import Foundation

public enum ItemKind: Sendable, Equatable, Hashable {
    case appBundle
    case otherBundle      // .framework .bundle .plugin .appex .kext
    case machO
    case diskImage
    case installerPackage
    case other

    /// Vrai pour les éléments qui peuvent porter une signature de code.
    public var isCode: Bool {
        switch self {
        case .appBundle, .otherBundle, .machO: return true
        default: return false
        }
    }

    public var label: String {
        switch self {
        case .appBundle: return "App"
        case .otherBundle: return "Bundle"
        case .machO: return "Exécutable"
        case .diskImage: return "Image disque"
        case .installerPackage: return "Paquet"
        case .other: return "Fichier"
        }
    }

    static let bundleSuffixes: Set<String> = ["framework", "bundle", "plugin", "appex", "kext"]
    static let machOMagics: Set<[UInt8]> = [
        [0xfe, 0xed, 0xfa, 0xce], [0xfe, 0xed, 0xfa, 0xcf],
        [0xce, 0xfa, 0xed, 0xfe], [0xcf, 0xfa, 0xed, 0xfe],
        [0xca, 0xfe, 0xba, 0xbe], [0xbe, 0xba, 0xfe, 0xca],
    ]

    public static func classify(_ url: URL) -> ItemKind {
        let ext = url.pathExtension.lowercased()
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return .other }
        if isDir.boolValue {
            if ext == "app" { return .appBundle }
            if bundleSuffixes.contains(ext) { return .otherBundle }
            if ext == "pkg" || ext == "mpkg" { return .installerPackage }
            return .other
        }
        if ext == "dmg" { return .diskImage }
        if ext == "pkg" || ext == "mpkg" { return .installerPackage }
        if let handle = try? FileHandle(forReadingFrom: url) {
            defer { try? handle.close() }
            if let data = try? handle.read(upToCount: 4), data.count == 4, machOMagics.contains([UInt8](data)) {
                return .machO
            }
        }
        return .other
    }
}
