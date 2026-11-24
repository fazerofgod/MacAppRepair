import SwiftUI
import AppKit
import RepairKit

@main
struct AppRepairApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel.shared
    @AppStorage(Prefs.showMenuBarIcon) private var showMenuBarIcon = true

    var body: some Scene {
        WindowGroup("App Repair", id: "main") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 480, minHeight: 520)
        }
        .defaultSize(width: 600, height: 640)
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unifiedCompact)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Afficher le journal") { AppModel.showLog() }
            }
            CommandGroup(after: .newItem) {
                Button("Exporter le rapport…") { ReportExporter.export(model) }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                    .disabled(!model.hasReportContent)
            }
        }
        MenuBarExtra(isInserted: $showMenuBarIcon) {
            MenuBarView().environmentObject(model)
        } label: {
            Image(systemName: "wand.and.stars")
        }
        .menuBarExtraStyle(.window)
        Settings {
            SettingsView().environmentObject(model)
        }
    }
}

/// Barre fine (onglets centrés + réglages) + contenu.
struct ContentView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            topBar
            switch model.tab {
            case .repair: RepairView()
            case .scan: ScannerView()
            }
        }
        .background { VisualEffectBackground().ignoresSafeArea() }
        .overlay { TransientMessageView() }
    }

    /// Ligne 1 (hauteur de la barre de titre, à côté des feux) : nom de l'app centré + réglages.
    /// Ligne 2 : onglets centrés.
    private var topBar: some View {
        VStack(spacing: Theme.s) {
            ZStack {
                HStack(spacing: Theme.s - 2) {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.gradient)
                    Text("App Repair").font(.headline)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                HStack(spacing: Theme.xs) {
                    Spacer()
                    Button { ReportExporter.export(model) } label: {
                        Image(systemName: "square.and.arrow.up").font(.system(size: 15)).frame(width: 28, height: 28)
                    }
                    .buttonStyle(.borderless)
                    .disabled(!model.hasReportContent)
                    .help("Exporter un rapport")
                    .accessibilityLabel("Exporter un rapport")
                    Button { model.settingsOpen.toggle() } label: {
                        Image(systemName: "gearshape").font(.system(size: 15)).frame(width: 28, height: 28)
                    }
                    .buttonStyle(.borderless)
                    .help("Réglages")
                    .accessibilityLabel("Réglages")
                    .popover(isPresented: $model.settingsOpen, arrowEdge: .bottom) {
                        SettingsPanel(context: .popover).environmentObject(model)
                    }
                }
            }
            .frame(height: Theme.titleBarHeight)

            HStack(spacing: Theme.xs / 2) {
                tabButton("Réparer", symbol: "wand.and.stars", tab: .repair)
                tabButton("Scanner", symbol: "magnifyingglass", tab: .scan)
            }
            .padding(Theme.xs)
            .background(Color.primary.opacity(0.08), in: Capsule())
        }
        .padding(.horizontal, Theme.margin)
        .padding(.bottom, Theme.s)
    }

    private func tabButton(_ title: String, symbol: String, tab: AppModel.Tab) -> some View {
        let selected = model.tab == tab
        return Button { model.tab = tab } label: {
            Label(title, systemImage: symbol)
                .font(.callout.weight(.semibold))
                .padding(.horizontal, Theme.m + 2).padding(.vertical, Theme.xs + 1)
                .foregroundStyle(selected ? Color.white : Color.secondary)
                .background { if selected { Capsule().fill(Theme.gradient) } }
        }
        .buttonStyle(.plain)
        .animation(Theme.spring, value: selected)
    }
}
