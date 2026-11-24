import SwiftUI

/// Capsule flottante en bas (au-dessus de la barre d'actions), alimentée par `AppModel.message`.
struct TransientMessageView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ZStack {
            if let text = model.message {
                Label(text, systemImage: model.justCopied ? "checkmark.circle.fill" : "info.circle.fill")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, Theme.l).padding(.vertical, Theme.s + 2)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.secondary.opacity(0.2)))
                    .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
                    .padding(.bottom, Theme.bottomBarHeight + Theme.m)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: model.message)
        .allowsHitTesting(false)
    }
}
