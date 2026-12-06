import SwiftUI
import AppKit

/// ⌘A = tout choisir (HUGO 30/11/2026), partout où l'on choisit des photos. Si l'on est en train d'écrire dans un
/// champ, ⌘A garde son sens habituel : tout le texte du champ est sélectionné.
/// `champVide` (HUGO 06/12/2026, fenêtre _00) : quand le champ de saisie est vide, ⌘A choisit quand même les photos.
struct ToutChoisir: ViewModifier {
    let action: () -> Void
    var champVide = false

    func body(content: Content) -> some View {
        content.background(
            Button("") {
                if let t = NSApp.keyWindow?.firstResponder as? NSTextView, t.isEditable, !(champVide && t.string.isEmpty) {
                    t.selectAll(nil)
                } else {
                    action()
                }
            }
            .keyboardShortcut("a", modifiers: .command)
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true))
    }
}

extension View {
    func toutChoisir(champVide: Bool = false, _ action: @escaping () -> Void) -> some View {
        modifier(ToutChoisir(action: action, champVide: champVide))
    }
}

/// Échap = sortir de la photo en grand (HUGO 30/11/2026), à coup sûr : la touche est prise directement au clavier,
/// pas seulement par un bouton caché (qu'un champ peut lui voler). Seules les vues de la fenêtre où l'on a appuyé
/// répondent (une fenêtre posée par-dessus, comme « Changer le code », garde son Échap), la dernière affichée en
/// premier ; si aucune n'a rien à fermer, la touche continue son chemin. Quand on tape dans un champ, Échap reste au
/// champ.
@MainActor
final class EcouteEchap {
    static let partagee = EcouteEchap()

    final class Inscription {
        var action: () -> Bool = { false }
        weak var fenetre: NSWindow?
    }

    private var inscrits: [(id: UUID, i: Inscription)] = []
    private var moniteur: Any?

    func ajouter(_ id: UUID, _ i: Inscription) {
        inscrits.removeAll { $0.id == id }
        inscrits.append((id, i))
        guard moniteur == nil else { return }
        moniteur = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            guard e.keyCode == 53, e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
                  let w = e.window ?? NSApp.keyWindow else { return e }
            if let t = w.firstResponder as? NSTextView, t.isEditable { return e }
            for p in EcouteEchap.partagee.inscrits.reversed() where p.i.fenetre === w && p.i.action() { return nil }
            return e
        }
    }

    func retirer(_ id: UUID) {
        inscrits.removeAll { $0.id == id }
        if inscrits.isEmpty, let m = moniteur { NSEvent.removeMonitor(m); moniteur = nil }
    }
}

/// Retrouve la fenêtre où la vue est affichée.
private struct LireFenetre: NSViewRepresentable {
    let inscription: EcouteEchap.Inscription
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async { [weak v] in inscription.fenetre = v?.window }
        return v
    }
    func updateNSView(_ v: NSView, context: Context) {
        if inscription.fenetre == nil { DispatchQueue.main.async { [weak v] in inscription.fenetre = v?.window } }
    }
}

private struct SurEchap: ViewModifier {
    let action: () -> Bool
    @State private var id = UUID()
    @State private var inscription = EcouteEchap.Inscription()

    func body(content: Content) -> some View {
        inscription.action = action                       // toujours la dernière version (état à jour)
        return content
            .background(LireFenetre(inscription: inscription).frame(width: 0, height: 0))
            .onAppear { EcouteEchap.partagee.ajouter(id, inscription) }
            .onDisappear { EcouteEchap.partagee.retirer(id) }
    }
}

extension View {
    /// `action` rend true si elle a fermé quelque chose (la touche s'arrête là).
    func surEchap(_ action: @escaping () -> Bool) -> some View { modifier(SurEchap(action: action)) }
}
