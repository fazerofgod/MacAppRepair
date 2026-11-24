import SwiftUI

/// Grande zone de dépôt de l'état vide ; s'illumine pendant le glisser (`model.dropTargeted`).
/// Le `dropDestination` est posé par le parent pour couvrir aussi la liste.
struct DropZoneView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let active = model.dropTargeted
        VStack(spacing: Theme.m) {
            Image(systemName: "wand.and.stars")
                .font(.system(size: 64))
                .foregroundStyle(Theme.gradient)
            Text("Déposez des apps ici").font(.title2.weight(.semibold))
            Text(".app · .dmg · .pkg · dossiers").font(.subheadline).foregroundStyle(.secondary)
            Button("ou choisir…") { model.chooseFiles() }
                .buttonStyle(.link)
                .padding(.top, Theme.xs)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(active ? Theme.accent.opacity(0.08) : Color.clear,
                    in: RoundedRectangle(cornerRadius: Theme.cardRadius))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.cardRadius)
                .strokeBorder(active ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Color.secondary.opacity(0.35)),
                              style: StrokeStyle(lineWidth: active ? 2.5 : 1.5, dash: active ? [] : [7, 6]))
        }
        .shadow(color: active ? Theme.accentEnd.opacity(0.35) : .clear, radius: 14)
        .scaleEffect(active ? 1.015 : 1)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: active)
        .padding([.horizontal, .bottom], Theme.margin)
        .padding(.top, Theme.s)
    }
}
