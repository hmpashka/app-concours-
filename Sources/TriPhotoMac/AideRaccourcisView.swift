import SwiftUI
import TriPhotoCommun
import TriPhotoMoteur

/// Aide des raccourcis clavier (⌘? ou « ? raccourcis » sur l'accueil), demandée après le concours du 29/11/2026.
/// Les raccourcis des menus viennent des réglages de HUGO ; ceux des écrans sont fixes (lettres seules, qui ne
/// marchent pas pendant qu'on tape dans un champ).
struct AideRaccourcisView: View {
    @EnvironmentObject var etat: Etat
    var fermer: () -> Void

    private static let aValider: [(String, String)] = [
        ("⏎", "Valider la série"), ("Échap", "Refuser : garder le code du photographe"),
        ("7 35 ⏎", "Taper le code vite : #07_35 (ou un nom)"), ("Double-clic", "Photo en grand · ← → · Espace la coche"), ("⌘A", "Tout choisir"),
    ]
    private static let revue: [(String, String)] = [
        ("← → ↑ ↓", "Se déplacer"), ("G · E · ⏎", "Galerie · une photo · ouvrir"), ("P", "Plein écran"),
        ("B F S T C", "Bonne, floue, sol, ratée, code"), ("M · R · X", "Meilleure · réseaux · chute"),
        ("K", "Changer le code (même fenêtre partout)"), ("J · ⇧J", "Couple suivant · précédent"),
        ("⌫ · ⇧⌫", "Supprimer · la ratée et le sol"), ("⌘Z", "Annuler"), ("⌘A · Échap", "Tout choisir · plus rien"),
    ]
    private static let fenetreCode: [(String, String)] = [
        ("7 35 ⏎", "Nouveau code (ou un nom de cavalier / cheval)"), ("← → · Espace", "Avancer · cocher / décocher (hors du champ)"),
        ("Échap", "Fermer sans rien changer"), ("⌘A (hors du champ)", "Toutes les photos cochées"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Raccourcis clavier").font(.system(size: 18, weight: .semibold))
                Spacer()
                Button("Modifier…") { fermer(); etat.ecran = .reglages }.buttonStyle(BoutonStyle())
                Button("Fermer") { fermer() }.buttonStyle(BoutonStyle(principal: true)).keyboardShortcut(.cancelAction)
            }
            HStack(alignment: .top, spacing: 26) {
                colonne("Partout (menus)", ActionClavier.allCases.compactMap { a in
                    etat.raccourcis[a].map { ($0.affichage, a.libelle) }
                })
                VStack(alignment: .leading, spacing: 18) {
                    colonne("À valider", Self.aValider)
                    colonne("Fenêtre « Changer le code »", Self.fenetreCode)
                }
                colonne("Revue", Self.revue)
            }
            Text("Les raccourcis des menus se changent dans Réglages › Raccourcis clavier. Les lettres seules ne marchent pas quand on tape dans un champ (nom, code).")
                .font(.system(size: 11)).foregroundStyle(Theme.texteTresDiscret)
        }
        .padding(24)
        .frame(width: 1000)
        .background(Theme.panneau)
    }

    private func colonne(_ titre: String, _ lignes: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(titre).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.accent)
            ForEach(Array(lignes.enumerated()), id: \.offset) { _, l in
                HStack(alignment: .top, spacing: 10) {
                    Text(l.0).font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Theme.bordure, in: RoundedRectangle(cornerRadius: 4))
                        .frame(width: 110, alignment: .leading)
                    Text(l.1).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

/// Fenêtre « Historique des changements de code » (⌘⇧H, ou « Historique complet… » sur l'accueil).
struct HistoriqueCodesFenetre: View {
    @EnvironmentObject var etat: Etat
    var fermer: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Historique des changements de code").font(.system(size: 17, weight: .semibold))
                    Text("Aujourd'hui, d'où qu'ils viennent (chrono, photo de code, _00, Revue, Lightroom). « ✓ partout » : copie du serveur refaite et original mis à jour. Survol d'un « ✗ » : la raison.")
                        .font(.system(size: 12)).foregroundStyle(Theme.texteDiscret).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Fermer") { fermer() }.buttonStyle(BoutonStyle(principal: true)).keyboardShortcut(.cancelAction)
            }
            ScrollView { HistoriqueCodesView(moteur: etat.moteur).padding(.trailing, 6) }
        }
        .padding(22)
        .frame(width: 900, height: 560)
        .background(Theme.panneau)
    }
}
