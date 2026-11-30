import SwiftUI
import AppKit

/// ⌘A = tout choisir (HUGO 30/11/2026), partout où l'on choisit des photos. Si l'on est en train d'écrire dans un
/// champ, ⌘A garde son sens habituel : tout le texte du champ est sélectionné.
struct ToutChoisir: ViewModifier {
    let action: () -> Void

    func body(content: Content) -> some View {
        content.background(
            Button("") {
                if let t = NSApp.keyWindow?.firstResponder as? NSTextView, t.isEditable { t.selectAll(nil) } else { action() }
            }
            .keyboardShortcut("a", modifiers: .command)
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true))
    }
}

extension View {
    func toutChoisir(_ action: @escaping () -> Void) -> some View { modifier(ToutChoisir(action: action)) }
}
