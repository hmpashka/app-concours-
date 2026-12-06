import AppKit
import SwiftUI
import TriPhotoCommun
import TriPhotoMoteur

/// Accueil / tableau de bord (maquette 1), version étape 1 : chiffres du tri, boîtiers, photos à renvoyer,
/// dernières photos. Les pistes, épreuves en cours et heures de fin arrivent avec le chrono (étape 2).
struct AccueilView: View {
    @EnvironmentObject var etat: Etat
    @ObservedObject var moteur: Moteur
    @State private var comparer: FichePhoto?
    @State private var epreuveChoisie: String?              // clic sur une ligne : détail à droite
    @AppStorage("accueilPiste") private var filtrePiste = ""
    @AppStorage("accueilMasquerFinies") private var masquerFinies = false

    private var r: ResumeMoteur { moteur.resume }

    var body: some View {
        VStack(spacing: 0) {
        bandeau
        Divider().overlay(Theme.bordure)
        HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !moteur.actif {
                        Carte(titre: "Le tri n'est pas démarré") {
                            HStack {
                                Text("Vérifie les réglages, puis démarre la journée.")
                                    .font(.system(size: 13)).foregroundStyle(Theme.texteDiscret)
                                Spacer()
                                Button("Démarrer la journée") { etat.demarrerJournee() }
                                    .buttonStyle(BoutonStyle(principal: true))
                            }
                            if let e = etat.erreurDemarrage {
                                Text(e).font(.system(size: 12)).foregroundStyle(Theme.erreur)
                            }
                        }
                    }
                    chiffres
                    if !r.alertes.isEmpty { alertes }
                    if r.chrono != nil { enPiste }
                    if !r.doublons.isEmpty { doublons }
                    if !r.epreuves.isEmpty { toutesEpreuves } else if !r.photosParCode.isEmpty { courbe }
                    boitiers
                    recentes
                }
                .padding(24)
            }
            .frame(maxWidth: .infinity)
            .repere("accueil.principal")
            if etat.voirDroit {
                Divider().overlay(Theme.bordure)
                panneauDroit.frame(width: 300).background(Theme.panneau)
            }
        }
        }
        .sheet(item: $comparer) { f in ComparerDoublon(doublon: f, moteur: moteur) }
    }

    // MARK: - Chiffres

    /// Les grands chiffres : sur une ligne dans une fenêtre large, sur plusieurs lignes dans une fenêtre étroite
    /// (essai du 26/11 : dans une petite fenêtre, les textes étaient coupés).
    private var chiffres: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) {
            Tuile(titre: "Photos reçues aujourd'hui", valeur: "\(r.recues)",
                  detail: "\(Int(r.parMinute.rounded())) par minute en ce moment")
            Tuile(titre: "File d'attente", valeur: "\(r.enFile)",
                  detail: r.enFile == 0 ? "Aucun retard" : "Retard : \(Self.duree(r.retardSecondes))",
                  alerte: r.retardSecondes > 60)
            Tuile(titre: "Photos à renvoyer", valeur: "\(r.aRenvoyer.count)",
                  detail: r.aRenvoyer.isEmpty ? "Tout est bien arrivé" : r.aRenvoyer.prefix(3).map(\.origine).joined(separator: ", "),
                  alerte: !r.aRenvoyer.isEmpty)
            Tuile(titre: "À valider", valeur: "\(r.aValider)",
                  detail: r.series.isEmpty ? "Rien en attente" : "\(r.series.count) série\(r.series.count > 1 ? "s" : "")"
                      + (r.enAttenteChrono > 0 ? " · \(r.enAttenteChrono) en attente du chrono" : ""),
                  alerte: !r.series.isEmpty)
            if !r.epreuves.isEmpty {
                let sans = r.epreuves.reduce(0) { $0 + $1.sansPhoto(maintenant: maintenantChrono).count }
                let passes = r.epreuves.reduce(0) { $0 + $1.partis }
                Tuile(titre: "Couples passés sans photo", valeur: "\(sans)",
                      detail: sans == 0 ? "Tout le monde a des photos (\(passes) passés)" : "sur \(passes) passés · voir les numéros en rouge",
                      alerte: sans > 0)
            }
            if etat.reglages.tamponActif {
                Tuile(titre: "Dossier tampon", valeur: "\(r.dansTampon)", detail: "en attente du lot pour Lightroom")
            }
        }
    }

    // MARK: - Alertes, en piste, courbe

    private var alertes: some View {
        Carte(titre: "À regarder") {
            ForEach(r.alertes, id: \.self) { a in
                Text(a).font(.system(size: 12)).foregroundStyle(Theme.attention)
            }
        }
    }

    private var enPiste: some View {
        Carte(titre: "En piste", sousTitre: chronoTexte) {
            if let ch = r.chrono, ch.liens.count > 1 {
                // un voyant par chrono : vert = répond, orange = ne répond plus
                HStack(spacing: 14) {
                    ForEach(ch.liens) { l in
                        HStack(spacing: 5) {
                            Circle().fill(l.ok == true ? Theme.ok : l.ok == false ? Theme.orange : Theme.texteTresDiscret)
                                .frame(width: 8, height: 8)
                            Text(l.nom).font(.system(size: 12, weight: .semibold))
                            if l.ok == false {
                                Text(l.erreur).font(.system(size: 11)).foregroundStyle(Theme.orange).lineLimit(1)
                            }
                        }
                        .help(l.ok == true ? "\(l.nom) répond · \(l.passages) passages" : l.erreur)
                    }
                    Spacer()
                }
            }
            if r.enPiste.isEmpty {
                Text("Aucun passage pour l'instant.").font(.system(size: 12)).foregroundStyle(Theme.texteDiscret)
            }
            ForEach(r.enPiste) { e in
                HStack {
                    Text(nomPiste(e.piste)).font(.system(size: 12)).foregroundStyle(Theme.texteDiscret)
                        .lineLimit(1).frame(width: 150, alignment: .leading)
                        .help(e.piste)
                    Text("Épreuve \(e.passage.epreuve) · n° \(e.passage.dossard)").font(.system(size: 13, weight: .semibold))
                    Text([e.passage.cavalier, e.passage.cheval].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.system(size: 12)).foregroundStyle(Theme.texteDiscret).lineLimit(1)
                    Spacer()
                    Pastille(texte: e.termine ? "terminé" : "en piste", genre: e.termine ? .neutre : .ok)
                }
            }
        }
    }

    /// Le nom de la piste dans les réglages (« Indoor »), plutôt que celui du chrono.
    private func nomPiste(_ cle: String) -> String {
        if cle.isEmpty { return "Piste" }
        let sources = Array(r.suivis.keys)
        let reg = etat.reglages
        return reg.pistes.first { ServeurPiste.source(pour: $0.nom, reglages: reg, sources: sources) == cle }?.nom ?? cle
    }

    private var chronoTexte: String {
        guard let c = r.chrono else { return "" }
        if c.liens.count > 1 {
            let ok = c.liens.filter { $0.ok == true }.count
            return "\(c.liens.count) chronos · \(ok) répond\(ok > 1 ? "ent" : "") · \(c.passages) passages"
        }
        let nom = etat.texteChronos
        switch c.ok {
        case .none: return "\(nom) : en attente…"
        case .some(true): return "\(nom) · \(c.passages) passages\(c.erreur.isEmpty ? "" : " · " + c.erreur)"
        case .some(false): return c.erreur
        }
    }

    private var courbe: some View {
        let plusHaut = r.photosParCode.map { $0.photos }.max() ?? 1
        let tri = r.photosParCode.map { $0.photos }.sorted()
        let mediane = tri.isEmpty ? 0 : tri[tri.count / 2]
        return Carte(titre: "Photos par cavalier · épreuve \(r.epreuveCourbe)",
                     sousTitre: "Même nombre de photos à peu près pour chacun : tout va bien. Une barre orange : à regarder.") {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(r.photosParCode, id: \.code) { p in
                    let ecart = mediane > 0 && (Double(p.photos) > Double(mediane) * 2 || Double(p.photos) < Double(mediane) / 2)
                    VStack(spacing: 2) {
                        // barres qui s'élargissent avec la fenêtre (plein écran : plus de graphique minuscule)
                        RoundedRectangle(cornerRadius: 2)
                            .fill(ecart ? Theme.orange : Theme.accent)
                            .frame(minWidth: 4, maxWidth: 32)
                            .frame(height: plusHaut > 0 ? CGFloat(p.photos) / CGFloat(plusHaut) * 120 + 2 : 2)
                            .help("\(p.code) : \(Pluriel.photos(p.photos))")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 126, alignment: .bottom)
        }
    }

    // MARK: - Bandeau : voyants (retours du 29/11)

    /// Heure du chrono si on l'a (les passages sont à l'heure du chrono), sinon celle du Mac.
    private var maintenantChrono: Double { r.heureChrono > 0 ? r.heureChrono : Date().timeIntervalSince1970 }

    /// Les voyants, en entier ou en version courte (fenêtre étroite : premiers mots seulement, le reste au survol).
    @ViewBuilder
    private func voyants(court: Bool) -> some View {
        HStack(spacing: court ? 10 : 16) {
            if r.chrono != nil {
                Voyant(texte: court ? "Chrono" : etat.texteChronos, etat: r.chrono?.ok, aide: r.chrono?.erreur ?? "")
            }
            let nas = etat.reglages.dossierServeurLocal
            // Boîte d'envoi (30/11/2026) : les copies attendent sur le Mac quand le NAS est absent ou lent.
            let attente = r.copiesNASEnAttente
            Voyant(texte: (court ? "NAS" : "NAS du stand") + (attente > 20 ? " · \(attente) en attente" : ""),
                   etat: nas.isEmpty ? false : (attente > 20 && etat.nasPresent == true ? nil : etat.nasPresent),
                   aide: nas.isEmpty ? "Pas réglé"
                       : [nas, r.erreurNAS, attente > 0 ? "\(attente) copie(s) sur le Mac, en route vers le NAS. Le tri et Lightroom continuent." : ""]
                           .filter { !$0.isEmpty }.joined(separator: "\n"))
            if let g = r.galerie { Voyant(texte: court ? "Stand" : "Galerie du stand", etat: g.ok, aide: g.message) }
            Voyant(texte: court ? "LR" : "Lightroom", etat: r.alerteLightroom.isEmpty, aide: r.alerteLightroom.isEmpty ? "Les photos sont bien retrouvées dans le dossier de travail." : r.alerteLightroom)
            if let g = r.galerieEnLigne { Voyant(texte: court ? "En ligne" : "Galerie en ligne", etat: g.ok, aide: g.message) }
            let n = etat.serveur.connectes.count
            let vieux = etat.serveur.iPhoneAMettreAJour
            Voyant(texte: court ? "\(n) 📱" : "\(n) iPhone", etat: n > 0 ? vieux.isEmpty : nil,
                   aide: vieux.isEmpty ? "App Piste connectées à ce Mac"
                       : "À mettre à jour : " + vieux.map { $0.nom.isEmpty ? $0.appareil : $0.nom }.joined(separator: ", "))
        }
    }

    private var bandeau: some View {
        HStack(spacing: 16) {
            if moteur.actif {
                ViewThatFits(in: .horizontal) {
                    voyants(court: false)
                    voyants(court: true)
                }
                .layoutPriority(1)
            } else {
                Text("Tri arrêté").font(.system(size: 12)).foregroundStyle(Theme.texteDiscret)
            }
            Spacer(minLength: 8)
            if etat.test.enCours {
                Button { etat.test.montrer = true } label: {
                    HStack(spacing: 5) { ProgressView().controlSize(.mini); Text("Test de démarrage…") }
                }
                .buttonStyle(BoutonPlat()).font(.system(size: 12)).foregroundStyle(Theme.texteDiscret)
            } else if let f = etat.test.fini {
                Button { etat.test.montrer = true } label: {
                    Text(etat.test.toutVert ? "Test de démarrage ✓ \(f.formatted(date: .omitted, time: .shortened))"
                                            : "Test de démarrage : \(etat.test.problemes.count) problème\(etat.test.problemes.count > 1 ? "s" : "")")
                }
                .buttonStyle(BoutonPlat()).font(.system(size: 12))
                .foregroundStyle(etat.test.toutVert ? Theme.texteDiscret : Theme.erreur)
            } else if moteur.actif {
                Button("Faire le test de démarrage") { etat.test.lancer(etat) }.buttonStyle(BoutonStyle())
            }
            Button { etat.aideRaccourcis = true } label: { Text(etat.largeurFenetre < 1200 ? "?" : "? raccourcis") }
                .buttonStyle(BoutonPlat()).font(.system(size: 12)).foregroundStyle(Theme.texteDiscret)
                .help("Raccourcis clavier (⌘/)")
        }
        .lineLimit(1)
        .padding(.horizontal, etat.largeurFenetre < 1200 ? 14 : 24).padding(.vertical, 7)
        .background(Theme.panneau)
    }

    // MARK: - Toutes les épreuves (retours du 29/11)

    private var pistesVues: [String] {
        Array(Set(r.epreuves.map(\.piste).filter { !$0.isEmpty })).sorted()
    }

    private var epreuvesAffichees: [LigneEpreuve] {
        r.epreuves.filter { e in
            (filtrePiste.isEmpty || e.piste == filtrePiste) && !(masquerFinies && e.statut == .terminee)
        }
    }

    private var toutesEpreuves: some View {
        Carte(titre: "Toutes les épreuves",
              sousTitre: "Barre = avancement d'après le chrono. Un bâton par couple, dans l'ordre de passage : rouge = passé sans photo, orange = peu de photos, pointillés = pas encore passé. Survol : le code et les noms.") {
            HStack(spacing: 6) {
                Button("Toutes") { filtrePiste = "" }.buttonStyle(BoutonStyle(principal: filtrePiste.isEmpty))
                ForEach(pistesVues, id: \.self) { p in
                    Button(p) { filtrePiste = p }.buttonStyle(BoutonStyle(principal: filtrePiste == p))
                }
                Spacer()
                Toggle("Masquer les finies", isOn: $masquerFinies).toggleStyle(.checkbox).font(.system(size: 12))
            }
            ForEach(epreuvesAffichees) { e in ligneEpreuve(e) }
        }
    }

    @ViewBuilder
    private func nomEpreuve(_ e: LigneEpreuve) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            (Text(CodePassage.deuxChiffres(e.numero)).foregroundColor(Theme.accent) + Text(" " + (e.nom.isEmpty ? "Épreuve" : e.nom)))
                .font(.system(size: 13, weight: .semibold)).lineLimit(1)
            Text([e.piste, e.heure, "\(e.engages) engagés"].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.system(size: 11)).foregroundStyle(Theme.texteDiscret).lineLimit(1)
        }
    }

    @ViewBuilder
    private func avancement(_ e: LigneEpreuve) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ProgressView(value: Double(min(e.partis, e.engages)), total: Double(max(1, e.engages)))
                .tint(e.statut == .enCours ? Theme.accent : Theme.texteTresDiscret)
            HStack(spacing: 6) {
                Text("\(e.partis)/\(e.engages) passés").font(.system(size: 11)).foregroundStyle(Theme.texteDiscret)
                switch e.statut {
                case .terminee: Pastille(texte: "terminée", genre: .neutre)
                case .enCours:
                    Pastille(texte: e.finEstimee.map { "en cours · fin vers \(heure($0))" } ?? "en cours", genre: .ok)
                case .aVenir: Pastille(texte: e.heure.isEmpty ? "à venir" : "à \(e.heure)", genre: .neutre)
                }
            }
        }
    }

    @ViewBuilder
    private func batons(_ e: LigneEpreuve) -> some View {
        let sans = e.sansPhoto(maintenant: maintenantChrono)
        let peu = Set(e.peuDePhotos.map(\.dossard))
        let rouges = Set(sans.map(\.dossard))
        let plusHaut = max(1, e.couples.map(\.photos).max() ?? 1)
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(e.couples) { c in
                let couleur: Color = !c.passe ? .clear : rouges.contains(c.dossard) ? Theme.erreur
                    : peu.contains(c.dossard) ? Theme.orange : Theme.accent
                Group {
                    if !c.passe {
                        RoundedRectangle(cornerRadius: 1).strokeBorder(Theme.texteTresDiscret, style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                            .frame(height: 30)
                    } else if c.photos == 0 {
                        RoundedRectangle(cornerRadius: 1).fill(rouges.contains(c.dossard) ? Theme.erreur : Theme.texteTresDiscret).frame(height: 30)
                    } else {
                        RoundedRectangle(cornerRadius: 1).fill(couleur)
                            .frame(height: max(3, CGFloat(c.photos) / CGFloat(plusHaut) * 32))
                    }
                }
                .frame(minWidth: 2, maxWidth: 9)
                .help(bulle(c, epreuve: e))
                .onTapGesture { voirCouple(c, epreuve: e) }
            }
        }
    }

    @ViewBuilder
    private func nombrePhotos(_ e: LigneEpreuve) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(e.photos == 0 ? "—" : "\(e.photos)").font(.system(size: 14, weight: .semibold))
            Text("photos").font(.system(size: 11)).foregroundStyle(Theme.texteDiscret)
        }
    }

    @ViewBuilder
    private func sansPhoto(_ e: LigneEpreuve) -> some View {
        let sans = e.sansPhoto(maintenant: maintenantChrono)
        HStack(spacing: 4) {
            if sans.isEmpty {
                if e.partis > 0 { Text("✓ tous ont des photos").font(.system(size: 11)).foregroundStyle(Theme.ok) }
            } else {
                ForEach(sans.prefix(4)) { c in
                    Text("n° \(CodePassage.deuxChiffres(c.dossard))").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.erreur)
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Theme.erreur.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
                        .help(bulle(c, epreuve: e))
                        .onTapGesture { voirCouple(c, epreuve: e) }
                }
                if sans.count > 4 { Text("+\(sans.count - 4)").font(.system(size: 11)).foregroundStyle(Theme.erreur) }
            }
        }
    }

    /// Une ligne par épreuve. Fenêtre large : tout sur une ligne. Fenêtre étroite (passe de responsivité 30/11) :
    /// nom, photos et dossards sans photo en haut, avancement et bâtons en dessous.
    private func ligneEpreuve(_ e: LigneEpreuve) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 14) {
                nomEpreuve(e).frame(width: 210, alignment: .leading)
                avancement(e).frame(width: 220, alignment: .leading)
                batons(e).frame(minWidth: CGFloat(max(120, e.couples.count * 4)), maxWidth: .infinity, minHeight: 34, maxHeight: 34, alignment: .bottomLeading)
                nombrePhotos(e).frame(width: 60, alignment: .trailing)
                sansPhoto(e).frame(width: 180, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 10) {
                    nomEpreuve(e).frame(maxWidth: .infinity, alignment: .leading)
                    sansPhoto(e).fixedSize()
                    nombrePhotos(e).frame(width: 56, alignment: .trailing)
                }
                HStack(alignment: .center, spacing: 10) {
                    avancement(e).frame(width: 190, alignment: .leading)
                    batons(e).frame(maxWidth: .infinity, minHeight: 34, maxHeight: 34, alignment: .bottomLeading)
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(Theme.panneau, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(epreuveChoisie == e.id ? Theme.accent : Color.clear, lineWidth: 2))
        .contentShape(Rectangle())
        .onTapGesture { epreuveChoisie = epreuveChoisie == e.id ? nil : e.id }
    }

    /// Texte de la bulle au survol d'un bâton : « #07_61 · DUPONT Léa · KALINE — 0 photo · passé à 13:42 ».
    private func bulle(_ c: CoupleTableau, epreuve e: LigneEpreuve) -> String {
        var l = [c.code(epreuve: e.numero), c.cavalier, c.cheval].filter { !$0.isEmpty }.joined(separator: " · ")
        l += "\n" + (c.photos == 0 ? "aucune photo" : "\(c.photos) photo\(c.photos > 1 ? "s" : "")")
        if let p = c.passeA, p > 0 { l += " · passé à \(heure(p))" } else if !c.passe { l += " · pas encore passé" }
        if e.sansPhoto(maintenant: maintenantChrono).contains(c) { l += "\nPassé sans photo : clic pour chercher ses photos" }
        else if c.passe { l += "\nClic : voir ses photos dans la Revue" }
        return l
    }

    private func heure(_ t: Double) -> String {
        // les passages sont à l'heure du chrono : ramenés à l'heure du Mac pour l'affichage
        let decalage = r.heureChrono > 0 ? r.heureChrono - Date().timeIntervalSince1970 : 0
        return Date(timeIntervalSince1970: t - decalage).formatted(date: .omitted, time: .shortened)
    }

    /// Clic sur un couple : ses photos dans la Revue ; sans photo, les photos prises pendant son tour (±2 min).
    private func voirCouple(_ c: CoupleTableau, epreuve e: LigneEpreuve) {
        let code = c.code(epreuve: e.numero)
        if c.photos == 0, let p = c.passeA, p > 0 {
            let decalage = r.heureChrono > 0 ? r.heureChrono - Date().timeIntervalSince1970 : 0
            etat.voirMoment(Date(timeIntervalSince1970: p - decalage), titre: "Photos pendant le tour de \(code) \(c.cavalier) (aucune photo à son code)")
        } else {
            etat.voirCode(code)
        }
    }

    // MARK: - Panneau de droite : l'épreuve choisie

    @ViewBuilder
    private var detailEpreuve: some View {
        if let id = epreuveChoisie, let e = r.epreuves.first(where: { $0.id == id }) {
            let sans = e.sansPhoto(maintenant: maintenantChrono)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Épreuve \(CodePassage.deuxChiffres(e.numero))\(e.nom.isEmpty ? "" : " · " + e.nom)")
                        .font(.system(size: 14, weight: .semibold)).lineLimit(2)
                    Spacer()
                    Button { epreuveChoisie = nil } label: { Image(systemName: "xmark") }.buttonStyle(BoutonPlat())
                }
                Text([e.piste, "\(e.partis)/\(e.engages) passés",
                      e.secondesParCouple.map { "\(Int($0 / 60)) min \(Int($0) % 60) par couple" } ?? ""]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 12)).foregroundStyle(Theme.texteDiscret)
                Text("Passés sans photo").font(.system(size: 13, weight: .semibold)).padding(.top, 4)
                if sans.isEmpty {
                    Text("Aucun.").font(.system(size: 12)).foregroundStyle(Theme.texteDiscret)
                }
                ForEach(sans) { c in
                    Button { voirCouple(c, epreuve: e) } label: {
                        HStack {
                            Text("n° \(CodePassage.deuxChiffres(c.dossard))").foregroundStyle(Theme.erreur)
                            Text("\(c.cavalier) · \(c.cheval)").lineLimit(1)
                            Spacer()
                            if let p = c.passeA, p > 0 { Text(heure(p)).foregroundStyle(Theme.texteDiscret) }
                        }
                        .font(.system(size: 12))
                    }
                    .buttonStyle(BoutonPlat())
                    .help("Chercher ses photos : celles prises pendant son tour")
                }
                let peu = e.peuDePhotos
                if !peu.isEmpty {
                    Text("Peu de photos").font(.system(size: 13, weight: .semibold)).padding(.top, 4)
                    ForEach(peu) { c in
                        Button { voirCouple(c, epreuve: e) } label: {
                            HStack {
                                Text("n° \(CodePassage.deuxChiffres(c.dossard))").foregroundStyle(Theme.orange)
                                Text("\(c.photos) photo\(c.photos > 1 ? "s" : "") · moyenne \(e.medianePhotos)").lineLimit(1)
                            }
                            .font(.system(size: 12))
                        }
                        .buttonStyle(BoutonPlat())
                    }
                }
                let prochains = e.couples.filter { !$0.passe }.prefix(3)
                if !prochains.isEmpty && e.statut != .terminee {
                    Text("Prochains").font(.system(size: 13, weight: .semibold)).padding(.top, 4)
                    ForEach(Array(prochains)) { c in
                        Text("n° \(CodePassage.deuxChiffres(c.dossard)) \(c.cavalier) · \(c.cheval)")
                            .font(.system(size: 11)).foregroundStyle(Theme.texteDiscret).lineLimit(1)
                    }
                }
            }
            Divider().overlay(Theme.bordure)
        }
    }

    // MARK: - Doublons

    private var doublons: some View {
        Carte(titre: "Doublons à décider (\(r.doublons.count))",
              sousTitre: "Même nom qu'une photo déjà reçue. Rien n'est envoyé à Lightroom ni au serveur tant que tu n'as pas choisi.") {
            ForEach(r.doublons.prefix(30), id: \.id) { f in
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(f.origine).font(.system(size: 12, design: .monospaced))
                        Text("\(f.code.isEmpty ? "sans code" : f.code) · \(f.boitier)")
                            .font(.system(size: 11)).foregroundStyle(Theme.texteDiscret)
                    }
                    Spacer()
                    Button("Voir") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: f.chemin)]) }
                        .buttonStyle(BoutonStyle())
                    Button("Comparer…") { comparer = f }.buttonStyle(BoutonStyle(principal: true))
                    Button("Garder (autre nom)") { moteur.garderDoublon(f) }.buttonStyle(BoutonStyle())
                    Button("Jeter") { moteur.jeterDoublon(f) }.buttonStyle(BoutonStyle())
                }
            }
        }
    }

    // MARK: - Boîtiers

    private var boitiers: some View {
        Carte(titre: "Boîtiers", sousTitre: "\(r.boitiers.count) boîtier\(r.boitiers.count > 1 ? "s" : "") aujourd'hui") {
            Button("Synchroniser les boîtiers (photo du QR)…") { etat.montrerSynchro = true }.buttonStyle(BoutonStyle())
            Button("Ajouter un engagé terrain…") { etat.montrerTerrain = true }.buttonStyle(BoutonStyle())
            if r.boitiers.isEmpty {
                Text("Aucune photo reçue pour l'instant.").font(.system(size: 13)).foregroundStyle(Theme.texteDiscret)
            }
            ForEach(r.boitiers) { b in
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(b.nomAffiche).font(.system(size: 13))
                        if let s = b.synchro {
                            Text([s.piste, s.photographe, s.ecartTexte].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.system(size: 11)).foregroundStyle(Theme.texteDiscret)
                        } else {
                            Text("pas de photo de synchro").font(.system(size: 11)).foregroundStyle(Theme.attention)
                        }
                    }
                    Spacer()
                    if etat.reglages.pistes.count > 1 || r.pistesManuelles[b.nom] != nil { choixPiste(b) }
                    Text(Pluriel.photos(b.photos)).font(.system(size: 12)).foregroundStyle(Theme.texteDiscret)
                    if let d = b.derniere {
                        let silence = Date().timeIntervalSince(d)
                        Pastille(texte: silence < 300 ? "dernière il y a \(Self.duree(silence))" : "silencieux depuis \(Self.duree(silence))",
                                 genre: silence < 300 ? .ok : .attention)
                    }
                }
            }
        }
    }

    /// Piste du boîtier (HUGO 06/12/2026) : la correction des codes d'après le chrono ne regarde que cette piste.
    private func choixPiste(_ b: ResumeMoteur.Boitier) -> some View {
        let manuelle = r.pistesManuelles[b.nom]
        let qr = b.synchro?.piste ?? ""
        let titre = manuelle ?? (qr.isEmpty ? "Piste : auto" : qr)
        return Menu(titre) {
            ForEach(etat.reglages.pistes) { p in
                Button((manuelle ?? qr) == p.nom ? "✓ \(p.nom)" : p.nom) {
                    let source = ServeurPiste.source(pour: p.nom, reglages: etat.reglages, sources: Array(r.suivis.keys)) ?? ""
                    moteur.attribuerPiste(boitier: b.nom, piste: p.nom, source: source)
                }
            }
            Divider()
            Button(qr.isEmpty ? "Automatique (mélange les pistes)" : "Celle de la photo du QR (\(qr))") {
                moteur.attribuerPiste(boitier: b.nom, piste: nil, source: "")
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .foregroundStyle(manuelle == nil && qr.isEmpty ? Theme.attention : Theme.texte)
        .help("Les codes de ce boîtier ne sont comparés qu'aux passages du chrono de cette piste.")
    }

    // MARK: - Dernières photos

    private var recentes: some View {
        Carte(titre: "Dernières photos reçues", sousTitre: "Nom · code · boîtier") {
            ForEach(r.recentes) { p in
                HStack {
                    Text(p.nom).font(.system(size: 12, design: .monospaced))
                    Text(p.code.isEmpty ? "sans code" : p.code)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(p.code.isEmpty ? Theme.attention : Theme.texte)
                    Spacer()
                    Text(p.boitier).font(.system(size: 11)).foregroundStyle(Theme.texteDiscret)
                    Pastille(texte: Self.libelle(p.etat), genre: p.etat == .envoyee ? .ok : [.erreur, .aRenvoyer, .doublon, .aValider].contains(p.etat) ? .attention : .neutre)
                }
            }
        }
    }

    // MARK: - Panneau de droite

    private var panneauDroit: some View {
        ScrollView {
        VStack(alignment: .leading, spacing: 14) {
            detailEpreuve
            if !r.historiqueCodes.isEmpty {
                Text("Derniers changements de code").font(.system(size: 14, weight: .semibold))
                ForEach(r.historiqueCodes.prefix(5)) { c in
                    HStack(spacing: 6) {
                        Text(c.heure.formatted(date: .omitted, time: .shortened)).foregroundStyle(Theme.texteDiscret)
                        Text("\(c.ids.count) ph.")
                        Text(c.apres).foregroundStyle(Theme.accent)
                        Spacer()
                        HistoriqueCodesView.etatTexte(c)
                    }
                    .font(.system(size: 11.5))
                    .help("\(c.avant) → \(c.apres) · \(c.par)")
                }
                Button("Historique complet…") { etat.montrerHistoriqueCodes = true }.buttonStyle(BoutonPlat())
                    .font(.system(size: 11.5)).foregroundStyle(Theme.accent)
                Divider().overlay(Theme.bordure)
            }
            Text("Régulateur").font(.system(size: 14, weight: .semibold))
            VStack(alignment: .leading, spacing: 4) {
                Text("Lightroom : \(Int((r.chargeLightroom * 100).rounded())) % du Mac").font(.system(size: 13))
                Text("Photos traitées en même temps : \(r.ouvriers)").font(.system(size: 12)).foregroundStyle(Theme.texteDiscret)
                Text(RegleRegulateur.lightroomOccupe(chargeLightroom: r.chargeLightroom)
                     ? "Lightroom travaille : Groom Pix ralentit, reprise automatique."
                     : "Lightroom est calme : Groom Pix va à pleine vitesse.")
                    .font(.system(size: 11)).foregroundStyle(Theme.texteTresDiscret)
            }
            Divider().overlay(Theme.bordure)
            Text("Photos à renvoyer").font(.system(size: 14, weight: .semibold))
            if r.aRenvoyer.isEmpty {
                Text("Aucune.").font(.system(size: 12)).foregroundStyle(Theme.texteDiscret)
            } else {
                Text("Mal transférées : à redemander au boîtier sous leur nom d'origine. Elles sont dans « _À renvoyer » du dossier de réception ; supprime-les une fois renvoyées.")
                    .font(.system(size: 11)).foregroundStyle(Theme.texteTresDiscret)
                ForEach(r.aRenvoyer.prefix(20), id: \.id) { f in
                    HStack {
                        Text(f.origine).font(.system(size: 12, design: .monospaced))
                        Spacer()
                        Text(f.boitier).font(.system(size: 11)).foregroundStyle(Theme.texteDiscret)
                    }
                }
            }
            if r.enErreur > 0 || !r.message.isEmpty {
                Divider().overlay(Theme.bordure)
                Text("Dernier message").font(.system(size: 14, weight: .semibold))
                if r.enErreur > 0 {
                    Text("\(r.enErreur) photo\(r.enErreur > 1 ? "s" : "") en erreur, nouvel essai automatique.")
                        .font(.system(size: 12)).foregroundStyle(Theme.attention)
                }
                Text(r.message).font(.system(size: 12)).foregroundStyle(Theme.texteDiscret)
            }
            Spacer()
            if moteur.actif {
                Button("Arrêter le tri") { etat.arreterJournee() }.buttonStyle(BoutonStyle())
            }
        }
        .padding(16)
        }
    }

    // MARK: - Outils

    static func duree(_ s: Double) -> String {
        if s < 60 { return "\(Int(s)) s" }
        if s < 3600 { return "\(Int(s / 60)) min" }
        return "\(Int(s / 3600)) h \(Int(s.truncatingRemainder(dividingBy: 3600) / 60)) min"
    }

    static func libelle(_ e: EtatPhoto) -> String {
        switch e {
        case .recue: return "reçue"
        case .copiee: return "copiée"
        case .tampon: return "tampon"
        case .envoyee: return "Lightroom"
        case .aRenvoyer: return "à renvoyer"
        case .erreur: return "erreur"
        case .doublon: return "doublon"
        case .ecartee: return "jetée"
        case .aValider: return "à valider"
        case .photoCode: return "photo de code"
        case .retiree: return "retirée"
        case .synchro: return "synchro"
        }
    }
}

/// Grand chiffre de l'accueil.
struct Tuile: View {
    var titre: String
    var valeur: String
    var detail: String
    var alerte = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(titre).font(.system(size: 12)).foregroundStyle(Theme.texteDiscret)
            Text(valeur).font(.system(size: 28, weight: .semibold)).foregroundStyle(alerte ? Theme.attention : Theme.texte)
            Text(detail).font(.system(size: 11)).foregroundStyle(Theme.texteDiscret).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
        .background(Theme.carte, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(alerte ? Theme.attention.opacity(0.5) : Theme.bordure, lineWidth: 1))
    }
}

/// Petit voyant du bandeau de l'accueil : vert = marche, rouge = problème, gris = on ne sait pas encore.
struct Voyant: View {
    var texte: String
    var etat: Bool?
    var aide = ""

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(etat == true ? Theme.ok : etat == false ? Theme.erreur : Theme.texteTresDiscret).frame(width: 8, height: 8)
            Text(texte).font(.system(size: 12)).lineLimit(1)
        }
        .help(aide)
    }
}
