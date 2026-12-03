import SwiftUI
import TriPhotoCommun
import TriPhotoMoteur

/// La fenêtre « Changer le code » (retours HUGO après le concours du 29/11/2026 : « les changements de code, on se
/// perd un peu ») : la MÊME partout (Revue, fenêtre _00, touche K). Toujours « AVANT → APRÈS » en gros avec les
/// noms du cavalier et du cheval, les photos concernées (Espace coche / décoche) et, après « Valider », ce que l'app
/// refait pour chaque photo, visible dans l'historique des codes.
struct ChangerCodeView: View {
    @EnvironmentObject var etat: Etat
    @ObservedObject var moteur: Moteur
    let photos: [FichePhoto]
    /// « Revue », « fenêtre _00 »… : noté dans l'historique.
    var source: String
    var codePropose = ""
    var pourquoi = ""
    var fermer: () -> Void

    @State private var saisie = ""
    @State private var choix: Set<Int64> = []
    @State private var index = 0
    @FocusState private var champ: Bool

    private var nouveau: CodePassage? { codeSaisi(saisie) }

    /// Code tapé (« 7 35 », « #07_35 ») ou retrouvé d'après un nom de cavalier ou de cheval.
    private func codeSaisi(_ t: String) -> CodePassage? {
        if let c = CodePassage.lireSaisie(t) { return c }
        let n = t.trimmingCharacters(in: .whitespaces).lowercased()
        guard n.count >= 3, let concours = etat.concours else { return nil }
        let epreuvePreferee = CodePassage.lire(avant)?.epreuve
        var trouves: [CodePassage] = []
        for ep in concours.epreuves {
            for g in ep.engages where g.cavalier.lowercased().contains(n) || g.cheval.lowercased().contains(n) {
                trouves.append(CodePassage(epreuve: ep.numero, dossard: g.dossard))
            }
        }
        if let p = epreuvePreferee, let c = trouves.first(where: { CodePassage.cle($0.epreuve) == CodePassage.cle(p) }) { return c }
        return trouves.count == 1 ? trouves[0] : nil
    }

    /// Le code le plus fréquent parmi les photos.
    private var avant: String {
        var n: [String: Int] = [:]
        for f in photos { n[f.codeRetenu.isEmpty ? "sans code" : f.codeRetenu, default: 0] += 1 }
        return n.max { $0.value < $1.value }?.key ?? "sans code"
    }

    private func couple(_ texte: String) -> String {
        guard let c = CodePassage.lire(texte) else { return texte == "sans code" ? "photos sans code" : "" }
        if c.special == .inconnu { return "inconnu / engagé terrain" }
        if c.special == .remiseDesPrix { return "remise des prix" }
        guard let g = etat.concours?.couple(pour: c) else { return "dossard absent du fichier FFE" }
        return "\(g.cavalier) · \(g.cheval)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("CHANGER LE CODE · \(source.uppercased())").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.accent)
            HStack(alignment: .center, spacing: 28) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("AVANT").font(.system(size: 11)).foregroundStyle(Theme.texteDiscret)
                    Text(avant).font(.system(size: 28, weight: .bold, design: .monospaced)).foregroundStyle(Theme.texteDiscret)
                    Text(couple(avant)).font(.system(size: 13)).foregroundStyle(Theme.texteDiscret)
                }
                Image(systemName: "arrow.right").font(.system(size: 26, weight: .semibold)).foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 3) {
                    Text("APRÈS").font(.system(size: 11)).foregroundStyle(Theme.texteDiscret)
                    TextField("7 35, #07_35 ou un nom", text: $saisie)
                        .textFieldStyle(.plain)
                        .font(.system(size: 28, weight: .bold, design: .monospaced))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 260)
                        .focused($champ)
                        .onSubmit(valider)
                    Text(nouveau.map { "\($0.texte) · \(couple($0.texte))" } ?? "tape le code (7 35) ou un nom")
                        .font(.system(size: 13)).foregroundStyle(nouveau == nil ? Theme.texteTresDiscret : Theme.texte)
                }
                Spacer()
                if !pourquoi.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("POURQUOI").font(.system(size: 11)).foregroundStyle(Theme.texteDiscret)
                        Text(pourquoi).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: 280, alignment: .leading)
                }
            }
            Text("\(choix.count) photo\(choix.count > 1 ? "s" : "") sur \(photos.count) cochée\(choix.count > 1 ? "s" : "") · clic : cocher / décocher · hors du champ (Tab) : ← → avancer, Espace coche")
                .font(.system(size: 11)).foregroundStyle(Theme.texteDiscret)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 8) {
                    ForEach(Array(photos.enumerated()), id: \.element.id) { i, f in
                        let coche = choix.contains(f.id)
                        VStack(spacing: 2) {
                            VignettePhoto(chemins: [f.copie, f.chemin], cote: 260)
                                .frame(width: 130, height: 88).clipped()
                                .overlay(alignment: .topTrailing) {
                                    if coche {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent).padding(4)
                                    }
                                }
                                .overlay(RoundedRectangle(cornerRadius: 4)
                                    .stroke(i == index ? Theme.texte : coche ? Theme.accent : Theme.bordure, lineWidth: i == index ? 3 : 2))
                            Text(f.origine).font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.texteDiscret).lineLimit(1)
                        }
                        .frame(width: 130)
                        .contentShape(Rectangle())
                        .onTapGesture { index = i; basculer(f.id) }
                    }
                }
                .padding(2)
            }
            .frame(height: 112)
            HStack(spacing: 8) {
                Button(choix.count > 1 ? "Valider pour \(choix.count) photos ⏎" : "Valider ⏎", action: valider)
                    .buttonStyle(BoutonStyle(principal: true))
                    .disabled(nouveau == nil || choix.isEmpty)
                Button("Annuler (Échap)") { fermer() }.buttonStyle(BoutonStyle()).keyboardShortcut(.cancelAction)
                Spacer()
                Text("Ensuite : copie du serveur refaite, original mis à jour (pixels intacts, ancien code gardé dans « Job Identifier »). Suivi dans l'historique des codes.")
                    .font(.system(size: 11)).foregroundStyle(Theme.texteTresDiscret).frame(maxWidth: 420, alignment: .trailing)
            }
            // touches : ← → avancer, Espace cocher (seulement quand on ne tape pas dans le champ)
            Group {
                Button("") { index = max(0, index - 1) }.keyboardShortcut(.leftArrow, modifiers: [])
                Button("") { index = min(photos.count - 1, index + 1) }.keyboardShortcut(.rightArrow, modifiers: [])
                Button("") { if photos.indices.contains(index) { basculer(photos[index].id) } }
                    .keyboardShortcut(.space, modifiers: [])
            }
            .opacity(0).frame(width: 0, height: 0)
            .disabled(champ)                               // pendant la saisie, Espace et les flèches vont au champ
        }
        .padding(22)
        .frame(minWidth: 860)
        .background(Theme.panneau)
        .onAppear {
            choix = Set(photos.map(\.id))
            saisie = codePropose
            champ = true
        }
        .toutChoisir { choix = Set(photos.map(\.id)) }
    }

    private func basculer(_ id: Int64) {
        if choix.contains(id) { choix.remove(id) } else { choix.insert(id) }
    }

    private func valider() {
        guard let c = nouveau, !choix.isEmpty else { return }
        moteur.appliquer(code: c.texte, a: photos.map(\.id).filter { choix.contains($0) }, qui: source)
        fermer()
    }
}

/// L'historique des codes du jour : tous les changements, d'où qu'ils viennent, et ce qui a été refait.
struct HistoriqueCodesView: View {
    @EnvironmentObject var etat: Etat
    @ObservedObject var moteur: Moteur
    var limite = 60
    @State private var aAnnuler: ChangementCode?

    var body: some View {
        let l = Array(moteur.resume.historiqueCodes.prefix(limite))
        VStack(alignment: .leading, spacing: 6) {
            if l.isEmpty {
                Text("Aucun changement de code aujourd'hui.").font(.system(size: 12)).foregroundStyle(Theme.texteDiscret)
            }
            ForEach(l) { c in
                HStack(spacing: 10) {
                    Text(c.heure.formatted(date: .omitted, time: .shortened)).font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(Theme.texteDiscret).frame(width: 44, alignment: .leading)
                    Text("\(c.ids.count) ph.").font(.system(size: 12)).frame(width: 46, alignment: .leading)
                    Text(c.avant).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.texteDiscret).lineLimit(1)
                    Image(systemName: "arrow.right").font(.system(size: 10)).foregroundStyle(Theme.accent)
                    Text(c.apres).font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(Theme.accent)
                    Text(c.par).font(.system(size: 11)).foregroundStyle(Theme.texteDiscret).lineLimit(1)
                    Spacer()
                    HistoriqueCodesView.etatTexte(c)
                    Button("Voir") { etat.voirPhotos(c.ids, titre: "Code \(c.avant) → \(c.apres) (\(c.heure.formatted(date: .omitted, time: .shortened)))") }
                        .buttonStyle(BoutonStyle())
                    Button("Annuler") { aAnnuler = c }.buttonStyle(BoutonStyle())
                        .help("Chaque photo reprend son code d'avant (noté comme un nouveau changement).")
                }
                .help(c.problemes.values.first ?? "")
            }
        }
        .confirmationDialog("Remettre le code d'avant sur ces photos ?", isPresented: Binding(get: { aAnnuler != nil }, set: { if !$0 { aAnnuler = nil } })) {
            Button("Remettre \(aAnnuler?.avant ?? "")") { if let c = aAnnuler { moteur.annuler(c) }; aAnnuler = nil }
            Button("Ne rien faire", role: .cancel) { aAnnuler = nil }
        }
    }

    @ViewBuilder
    static func etatTexte(_ c: ChangementCode) -> some View {
        if !c.problemes.isEmpty {
            Text("✗ \(c.problemes.count) à revoir").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.erreur)
                .help(c.problemes.values.first ?? "")
        } else if c.enAttente > 0 {
            Text("⏳ \(c.enAttente) en cours").font(.system(size: 11)).foregroundStyle(Theme.attention)
        } else {
            Text("✓ partout").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.ok)
        }
    }
}
