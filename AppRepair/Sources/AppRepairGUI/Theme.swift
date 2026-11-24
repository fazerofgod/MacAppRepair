import SwiftUI
import AppKit

/// Couleurs, dégradé, rayons et espacements communs.
enum Theme {
    static let accentStart = Color(red: 0x5B / 255, green: 0x5B / 255, blue: 0xF6 / 255)
    static let accentEnd = Color(red: 0xA8 / 255, green: 0x55 / 255, blue: 0xF7 / 255)
    static let accent = accentStart
    static let gradient = LinearGradient(colors: [accentStart, accentEnd], startPoint: .leading, endPoint: .trailing)

    static let benign = Color(red: 0.36, green: 0.58, blue: 0.50)
    static let blocked = Color(red: 0.74, green: 0.12, blue: 0.20)

    static let cardRadius: CGFloat = 20
    static let rowRadius: CGFloat = 12

    // Échelle d'espacements unique (multiples de 4) : toute marge de l'app en dérive.
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
    /// Marge extérieure commune : barre du haut, en-têtes, contenu des lignes, barre du bas.
    static let margin: CGFloat = l
    static let spacing: CGFloat = m
    /// Les lignes sont décalées de `s` dans la liste et ont `s` de padding interne :
    /// leur contenu tombe ainsi exactement sur `margin`, aligné avec le reste.
    static let rowInsets = EdgeInsets(top: 2, leading: s, bottom: 2, trailing: s)
    /// Hauteur réservée à la barre du bas (pour placer les messages flottants au-dessus).
    static let bottomBarHeight: CGFloat = 60
    /// Hauteur de la barre de titre masquée (zone des feux tricolores).
    static let titleBarHeight: CGFloat = 28

    static let spring = Animation.spring(response: 0.35, dampingFraction: 0.85)
}

/// Gros bouton capsule en dégradé d'accent (grisé si désactivé).
struct PrimaryCapsuleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        CapsuleBody(configuration: configuration)
    }

    /// Nom distinct de `Body` (type associé de ButtonStyle).
    private struct CapsuleBody: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.headline)
                .foregroundStyle(isEnabled ? Color.white : Color.secondary)
                .padding(.horizontal, Theme.xl).padding(.vertical, Theme.s + 2)
                .background {
                    if isEnabled { Capsule().fill(Theme.gradient) }
                    else { Capsule().fill(Color.secondary.opacity(0.2)) }
                }
                .shadow(color: isEnabled ? Theme.accentEnd.opacity(0.35) : .clear, radius: 8, y: 3)
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .animation(Theme.spring, value: configuration.isPressed)
        }
    }
}

/// Pastille capsule teintée (fond ~15 % + texte couleur) avec symbole SF.
struct StatusPill: View {
    let text: String
    let symbol: String
    let color: Color

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, Theme.s).padding(.vertical, Theme.xs)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }
}

/// Fond translucide (NSVisualEffectView).
struct VisualEffectBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .underWindowBackground
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
