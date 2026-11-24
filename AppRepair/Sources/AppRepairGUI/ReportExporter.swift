import AppKit
import UniformTypeIdentifiers
import RepairKit

/// Export du rapport via NSSavePanel : format (Markdown / JSON) choisi dans l'accessoire du panneau.
@MainActor
enum ReportExporter {
    private static let markdownType = UTType("net.daringfireball.markdown") ?? .plainText

    private static func contentType(_ f: ReportFormat) -> UTType { f == .markdown ? markdownType : .json }

    /// Accessoire du panneau : popup de format + case « Afficher dans le Finder ».
    @MainActor private final class Accessory: NSObject {
        weak var panel: NSSavePanel?
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        let reveal = NSButton(checkboxWithTitle: "Afficher dans le Finder après l'export", target: nil, action: nil)
        let view = NSStackView()

        override init() {
            super.init()
            popup.addItems(withTitles: ReportFormat.allCases.map(\.label))
            popup.target = self
            popup.action = #selector(formatChanged)
            let label = NSTextField(labelWithString: "Format :")
            let row = NSStackView(views: [label, popup])
            row.spacing = Theme.s
            view.orientation = .vertical
            view.alignment = .leading
            view.spacing = Theme.s
            view.edgeInsets = NSEdgeInsets(top: Theme.s, left: Theme.m, bottom: Theme.s, right: Theme.m)
            view.setViews([row, reveal], in: .top)
        }

        var format: ReportFormat { ReportFormat.allCases[max(0, popup.indexOfSelectedItem)] }

        @objc func formatChanged() {
            guard let panel else { return }
            panel.allowedContentTypes = [ReportExporter.contentType(format)]
            let base = (panel.nameFieldStringValue as NSString).deletingPathExtension
            panel.nameFieldStringValue = base + "." + format.fileExtension
        }
    }

    static func defaultFileName(date: Date = Date(), format: ReportFormat = .markdown) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return "App Repair – rapport \(f.string(from: date)).\(format.fileExtension)"
    }

    static func export(_ model: AppModel) {
        guard model.hasReportContent else { return }
        let report = model.makeReport()
        let accessory = Accessory()
        let panel = NSSavePanel()
        accessory.panel = panel
        panel.title = "Exporter le rapport"
        panel.prompt = "Exporter"
        panel.canCreateDirectories = true
        panel.directoryURL = FileActions.chooseStartFolder
        panel.allowedContentTypes = [contentType(.markdown)]
        panel.nameFieldStringValue = defaultFileName()
        panel.accessoryView = accessory.view
        guard panel.runModal() == .OK, let url = panel.url else { return }

        // L'extension saisie fait foi quand elle est reconnue ; sinon le format choisi dans le popup.
        let format = ReportFormat(fileExtension: url.pathExtension) ?? accessory.format
        do {
            try format.render(report).write(to: url, atomically: true, encoding: .utf8)
            model.flash("✓ Rapport exporté", copied: true)
            if accessory.reveal.state == .on { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        } catch {
            model.flash("Export impossible : \(error.localizedDescription)")
        }
    }
}
