import SwiftUI
import TriPhotoCommun

// Mode « Stand » (HUGO 30/11/2026) : à l'ouverture, on choisit Photographe (l'app de toujours) ou Stand (le récap
// de ce qui est vraiment utile en concours). Le stand ne règle rien et ne trie pas de photos : tout se fait sur le Mac.

/// Ouverture : qui utilise l'app ? Choix gardé ; on change par le menu (photographe) ou « Plus » (stand).
struct RoleView: View {
    @EnvironmentObject var liaison: Liaison

    var body: some View {
        VStack(spacing: 18) {
            VStack(spacing: 6) {
                Text("GROOM PIX").font(Style.titre(18)).tracking(1.4).foregroundStyle(Style.or)
                Text("Qui utilise l'app ?").font(Style.titre(38)).foregroundStyle(Style.creme)
                Text(liaison.connecte ? "Connecté à Groom Pix\(liaison.accueil.map { " · \($0.concours)" } ?? "")" : liaison.etat)
                    .font(.system(size: 14)).foregroundStyle(Style.cremeDiscret).multilineTextAlignment(.center)
            }
            .padding(.top, 12)
            EtatLienView()
            choix(titre: "Photographe", icone: "camera.fill",
                  texte: "Je suis sur une piste : mon code, en piste et suivant, CHANGE TON CODE, photos à renvoyer.") {
                liaison.role = "photographe"
            }
            choix(titre: "Stand", icone: "bell.fill",
                  texte: "Je suis au stand : avancement des épreuves, couples sans photo, l'équipe, les alertes, les commandes et les messages.") {
                liaison.role = "stand"
            }
            Spacer()
            Text("On peut changer à tout moment.").font(.system(size: 13)).foregroundStyle(Style.cremeDiscret)
        }
        .padding(.horizontal, 22).padding(.top, 20).padding(.bottom, 10)
    }

    private func choix(titre: String, icone: String, texte: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(titre).font(Style.titre(30)).foregroundStyle(Style.creme)
                    Text(texte).font(.system(size: 14)).foregroundStyle(Style.cremeDiscret).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: icone).font(.system(size: 24)).foregroundStyle(Style.or)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Style.voile.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Style.voile.opacity(0.14), lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Le récap du stand : quatre onglets.
struct StandView: View {
    @EnvironmentObject var liaison: Liaison
    @State private var onglet = 0

    var body: some View {
        TabView(selection: $onglet) {
            StandEpreuvesView().tag(0)
                .tabItem { Label("Épreuves", systemImage: "list.bullet.rectangle") }
            StandEquipeView().tag(1)
                .tabItem { Label("Équipe", systemImage: "person.3.fill") }
                .badge(liaison.stand?.alertes.filter(\.grave).count ?? 0)
            StandCommandesView().tag(2)
                .tabItem { Label("Commandes", systemImage: "bag.fill") }
            MessagesPisteView(dansOnglet: true).tag(3)
                .tabItem { Label("Messages", systemImage: "bubble.left.and.bubble.right.fill") }
                .badge(liaison.nonLus)
        }
        .tint(Style.or)
    }
}

/// En-tête commun : « STAND · CONCOURS », titre, menu (changer de mode, écran allumé).
private struct EnteteStand: View {
    @EnvironmentObject var liaison: Liaison
    var titre: String

    var body: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                Text("STAND · \((liaison.stand?.concours ?? liaison.accueil?.concours ?? "").uppercased())")
                    .font(.system(size: 12, weight: .semibold)).tracking(1).foregroundStyle(Style.or).lineLimit(1)
                Text(titre).font(Style.titre(30)).foregroundStyle(Style.creme)
            }
            Spacer()
            Menu {
                Button("Passer en mode Photographe") { liaison.role = "photographe" }
                Toggle("Garder l'écran allumé", isOn: $liaison.ecranAllume)
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 22)).foregroundStyle(Style.or).frame(width: 44, height: 44)
            }
        }
    }
}

private func heure(_ t: Double?) -> String {
    guard let t else { return "" }
    return Date(timeIntervalSince1970: t).formatted(date: .omitted, time: .shortened)
}

/// Onglet Épreuves : voyants, chiffres, une carte par épreuve.
struct StandEpreuvesView: View {
    @EnvironmentObject var liaison: Liaison
    @State private var couple: CouplePiste?
    @State private var epreuveCouple: StandPiste.Epreuve?

    var body: some View {
        ZStack {
            Style.fond
            VStack(alignment: .leading, spacing: 10) {
                EnteteStand(titre: "Les épreuves")
                EtatLienView()
                if let st = liaison.stand {
                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 10) {
                            voyants(st)
                            HStack(spacing: 8) {
                                chiffre("\(st.photos)", "photos", Style.creme)
                                chiffre("\(st.sansPhoto)", "passés sans photo", st.sansPhoto > 0 ? Style.rouge : Style.creme)
                                chiffre("\(st.aValider)", "à valider", st.aValider > 0 ? Style.orange : Style.creme)
                            }
                            if st.epreuves.isEmpty {
                                Text("Pas encore d'épreuve : fichier FFE pas chargé ou tri pas démarré sur le Mac.")
                                    .font(.system(size: 14)).foregroundStyle(Style.cremeDiscret).padding(.top, 10)
                            }
                            ForEach(st.epreuves) { e in carte(e) }
                        }
                        .padding(.bottom, 20)
                    }
                } else if liaison.connecte {
                    ProgressView().tint(Style.creme).frame(maxWidth: .infinity).padding(.top, 40)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18).padding(.top, 8)
        }
        .foregroundStyle(Style.creme)
        .sheet(item: $couple) { c in
            ficheCouple(c).presentationDetents([.medium])
        }
    }

    private func voyants(_ st: StandPiste) -> some View {
        Rangees(espace: 8) {
            ForEach(st.voyants) { v in
                HStack(spacing: 5) {
                    Circle().fill(v.ok == true ? Style.vert : v.ok == false ? Style.rouge : Style.cremeDiscret).frame(width: 8, height: 8)
                    Text(v.nom).font(.system(size: 12))
                }
            }
        }
    }

    private func chiffre(_ n: String, _ texte: String, _ couleur: Color) -> some View {
        VStack(spacing: 2) {
            Text(n).font(Style.titre(26)).foregroundStyle(couleur)
            Text(texte).font(.system(size: 10.5)).foregroundStyle(Style.cremeDiscret).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 8)
        .background(Style.voile.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
    }

    private func carte(_ e: StandPiste.Epreuve) -> some View {
        Bloc {
            VStack(alignment: .leading, spacing: 5) {
                (Text(e.numero).foregroundColor(Style.or) + Text(" " + (e.nom.isEmpty ? "Épreuve" : e.nom)))
                    .font(Style.code(18)).lineLimit(1)
                if e.statut != "aVenir" {
                    ProgressView(value: Double(min(e.partis, e.engages)), total: Double(max(1, e.engages)))
                        .tint(e.statut == "enCours" ? Style.or : Style.cremeDiscret)
                }
                HStack {
                    Text(ligne(e)).font(.system(size: 12)).foregroundStyle(Style.cremeDiscret)
                    Spacer()
                    if e.statut == "enCours", let f = e.finEstimee {
                        Text("fin vers \(heure(f))").font(.system(size: 12)).foregroundStyle(Style.cremeDiscret)
                    } else if e.statut == "terminee" && e.sansPhoto.isEmpty && e.partis > 0 {
                        Text("✓ tous ont des photos").font(.system(size: 12)).foregroundStyle(Style.vertTexte)
                    }
                }
                if !e.sansPhoto.isEmpty {
                    Rangees(espace: 6) {
                        ForEach(e.sansPhoto, id: \.code) { c in
                            Button { epreuveCouple = e; couple = c } label: {
                                Text("n° " + (c.code.split(separator: "_").last.map(String.init) ?? c.code))
                                    .font(.system(size: 12, weight: .bold)).foregroundStyle(Style.rougeTexte)
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(Style.rouge.opacity(0.35), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .opacity(e.statut == "terminee" ? 0.65 : 1)
    }

    private func ligne(_ e: StandPiste.Epreuve) -> String {
        switch e.statut {
        case "terminee": return "terminée · \(e.photos) photos"
        case "enCours": return [e.piste, "\(e.partis)/\(e.engages) passés", "\(e.photos) photos"].filter { !$0.isEmpty }.joined(separator: " · ")
        default: return [e.piste, e.heure.isEmpty ? "" : "à \(e.heure)", "\(e.engages) engagés"].filter { !$0.isEmpty }.joined(separator: " · ")
        }
    }

    /// Un couple passé sans photo : qui, et prévenir le photographe de la piste.
    private func ficheCouple(_ c: CouplePiste) -> some View {
        let piste = epreuveCouple?.piste ?? ""
        let photographe = liaison.stand?.equipe.first { $0.piste == piste && $0.etat != "absent" }?.nom
        return ZStack {
            Style.fond
            VStack(alignment: .leading, spacing: 12) {
                Text(c.code).font(Style.code(34)).foregroundStyle(Style.or)
                Text(c.cavalier).font(.system(size: 20, weight: .semibold))
                Text(c.cheval).font(.system(size: 17)).foregroundStyle(Style.cremeDiscret)
                Text("Passé sans aucune photo reçue sur le Mac.").font(.system(size: 14)).foregroundStyle(Style.rougeTexte)
                if let photographe {
                    Button {
                        liaison.envoyer(message: "\(c.code) (\(c.cavalier) · \(c.cheval)) : aucune photo reçue. Tu l'as eu ?", pour: photographe)
                        couple = nil
                    } label: {
                        Text("Prévenir \(photographe) (\(piste))").font(Style.titre(20)).foregroundStyle(Style.nuit)
                            .frame(maxWidth: .infinity, minHeight: 50).background(Style.or, in: RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(22)
        }
        .foregroundStyle(Style.creme)
    }
}

extension CouplePiste: Identifiable {
    public var id: String { code }
}

/// Onglet Équipe : alertes, une ligne par piste, photos à renvoyer, remises prêtes.
struct StandEquipeView: View {
    @EnvironmentObject var liaison: Liaison
    @State private var ecrire = false

    var body: some View {
        ZStack {
            Style.fond
            VStack(alignment: .leading, spacing: 10) {
                EnteteStand(titre: "L'équipe")
                EtatLienView()
                if let st = liaison.stand {
                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(st.alertes) { a in alerte(a) }
                            ForEach(st.equipe) { m in membre(m) }
                            if !st.aRenvoyer.isEmpty {
                                ligne("Photos à renvoyer", st.aRenvoyer.prefix(4).map(\.nom).joined(separator: ", ") + (st.aRenvoyer.count > 4 ? "…" : ""),
                                      pastille: "\(st.aRenvoyer.count)", couleur: Style.orange)
                            }
                            ForEach(st.remises, id: \.self) { r in ligne(r, "", pastille: "✓", couleur: Style.vert) }
                            Button { ecrire = true } label: {
                                Text("Message à toute l'équipe").font(Style.titre(20)).foregroundStyle(Style.nuit)
                                    .frame(maxWidth: .infinity, minHeight: 50).background(Style.or, in: RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain).padding(.top, 8)
                        }
                        .padding(.bottom, 20)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18).padding(.top, 8)
        }
        .foregroundStyle(Style.creme)
        .sheet(isPresented: $ecrire) { MessagesPisteView() }
    }

    private func alerte(_ a: StandPiste.Alerte) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: a.grave ? "exclamationmark.triangle.fill" : "pause.circle.fill")
                .foregroundStyle(a.grave ? Style.alerteOr : Style.orangeClair)
            Text(a.texte).font(.system(size: 13.5)).foregroundStyle(a.grave ? Style.alerteTexte : Style.orangeTexte)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(11)
        .background(a.grave ? Style.alerteFond : Style.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(a.grave ? Style.rouge : Style.orange.opacity(0.5), lineWidth: 1))
    }

    private func membre(_ m: StandPiste.Membre) -> some View {
        let detail: String = {
            var l: [String] = []
            if !m.boitiers.isEmpty { l.append(m.boitiers) }
            if let d = m.derniere {
                let s = Int(Date().timeIntervalSince1970 - d)
                l.append(s < 60 ? "dernière photo il y a \(max(s, 0)) s" : "dernière photo il y a \(s / 60) min")
            } else {
                l.append("pas encore de photo")
            }
            return l.joined(separator: " · ")
        }()
        let (pastille, couleur): (String, Color) = {
            switch m.etat {
            case "code": return ("code ?", Style.orange)
            case "silencieux": return ("silencieux", Style.rouge)
            case "absent": return ("pas connecté", Style.cremeDiscret)
            default: return ("\(m.photos)", Style.vert)
            }
        }()
        return ligne("\(m.nom) · \(m.piste)", detail, pastille: pastille, couleur: couleur)
    }

    private func ligne(_ titre: String, _ detail: String, pastille: String, couleur: Color) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(titre).font(.system(size: 15, weight: .semibold))
                if !detail.isEmpty { Text(detail).font(.system(size: 12)).foregroundStyle(Style.cremeDiscret) }
            }
            Spacer()
            Text(pastille).font(.system(size: 12, weight: .bold)).foregroundStyle(couleur)
                .padding(.horizontal, 9).padding(.vertical, 3).background(couleur.opacity(0.18), in: Capsule())
        }
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(Style.voile.opacity(0.1)).frame(height: 1) }
    }
}

/// Onglet Commandes : les commandes du concours et le bouton « Nouvelle commande » (l'écran de toujours).
struct StandCommandesView: View {
    @EnvironmentObject var liaison: Liaison
    @State private var nouvelle = false

    var body: some View {
        ZStack {
            Style.fond
            VStack(alignment: .leading, spacing: 10) {
                EnteteStand(titre: "Commandes")
                Button { nouvelle = true } label: {
                    Text("+ Nouvelle commande").font(Style.titre(22)).foregroundStyle(Style.nuit)
                        .frame(maxWidth: .infinity, minHeight: 52).background(Style.or, in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        if liaison.commandes.isEmpty {
                            Text("Pas encore de commande pour ce concours.").font(.system(size: 14)).foregroundStyle(Style.cremeDiscret).padding(.top, 12)
                        }
                        ForEach(liaison.commandes) { k in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(k.client).font(.system(size: 15, weight: .semibold))
                                    Text("\(Commande.euros(k.prix)) · \(k.reglement.rawValue)\(k.par.isEmpty ? "" : " · par \(k.par)")")
                                        .font(.system(size: 12)).foregroundStyle(Style.cremeDiscret)
                                }
                                Spacer()
                                Text(k.statut.rawValue).font(.system(size: 12, weight: .bold)).foregroundStyle(Style.or)
                                    .padding(.horizontal, 9).padding(.vertical, 3).background(Style.or.opacity(0.18), in: Capsule())
                            }
                            .padding(.vertical, 9)
                            .overlay(alignment: .bottom) { Rectangle().fill(Style.voile.opacity(0.1)).frame(height: 1) }
                        }
                    }
                    .padding(.bottom, 20)
                }
            }
            .padding(.horizontal, 18).padding(.top, 8)
        }
        .foregroundStyle(Style.creme)
        .sheet(isPresented: $nouvelle) { CommandesPisteView() }
    }
}
