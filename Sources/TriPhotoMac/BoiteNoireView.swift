import AppKit
import SwiftUI
import TriPhotoCommun
import TriPhotoMoteur
import UniformTypeIdentifiers

/// Écran « Boîte noire » (HUGO 02/12/2026, maquettes validées) : tout ce que les stands ont vécu, même éteints.
/// À gauche : la vue, le concours, la remorque, le jour. Au centre : chiffres, frise de la journée, ventes ;
/// fiches cavaliers ; pics de vente par épreuve et par heure. À droite : le journal et les exports.
///
/// Mouvement (skill Emil) : rien d'animé sur les choix faits cent fois (filtres, puces, lignes) ; un fondu court
/// (180 ms, sortie rapide) quand on change de concours ou de vue ; appui qui « répond » (échelle 0,97) ; rien de
/// tout ça si « Réduire les animations » est coché sur le Mac.
struct BoiteNoireView: View {
    @EnvironmentObject var etat: Etat
    @ObservedObject var boite: BoiteNoire
    @ObservedObject var archives: Archives
    @ObservedObject var liaisons: SuiviLiaisons
    @ObservedObject private var verrou = VerrouChiffres.partage
    @Environment(\.accessibilityReduceMotion) private var reduire

    enum Vue: String, CaseIterable, Identifiable {
        case liaisons = "Liaisons", concours = "Concours", cavaliers = "Cavaliers", pics = "Pics de vente", mois = "Par mois"
        var id: String { rawValue }
        var icone: String {
            switch self {
            case .liaisons: return "point.3.connected.trianglepath.dotted"
            case .concours: return "calendar"
            case .cavaliers: return "person.2"
            case .pics: return "chart.bar"
            case .mois: return "calendar.badge.clock"
            }
        }
    }
    enum Onglet: String, CaseIterable, Identifiable {
        case resume = "Résumé", ventes = "Ventes", photos = "Photos", incidents = "Incidents", equipe = "Équipe"
        var id: String { rawValue }
    }

    @State private var vue: Vue = .liaisons
    @State private var onglet: Onglet = .resume
    @State private var concoursChoisi: String?
    @State private var remorque: String?            // nil : toutes
    @State private var jour: Date?                  // nil : tout le concours
    @State private var recherche = ""
    @State private var ficheChoisie: String?
    @State private var evenements: [EvenementNoir] = []
    @State private var instantanes: [InstantaneNoir] = []
    @State private var message = ""

    // MARK: - Données

    /// Un concours de la liste : vu par la boîte noire et / ou par ses ventes.
    struct LigneConcours: Identifiable, Hashable {
        var id: String
        var nom: String
        var debut: Date
        var remorques: [String]
    }

    private var toutesVentes: [VenteNoire] { etat.ventesNoires }

    private var listeConcours: [LigneConcours] {
        var parId: [String: LigneConcours] = [:]
        for c in boite.concours {
            var l = parId[c.concours] ?? LigneConcours(id: c.concours, nom: c.nom, debut: c.debut, remorques: [])
            l.debut = min(l.debut, c.debut)
            if l.nom.isEmpty { l.nom = c.nom }
            if !l.remorques.contains(c.remorque) { l.remorques.append(c.remorque) }
            parId[c.concours] = l
        }
        for v in toutesVentes {
            var l = parId[v.concours] ?? LigneConcours(id: v.concours, nom: v.nomConcours, debut: v.date, remorques: [])
            l.debut = min(l.debut, v.date)
            if l.nom.isEmpty { l.nom = v.nomConcours }
            if !v.remorque.isEmpty, !l.remorques.contains(v.remorque) { l.remorques.append(v.remorque) }
            parId[v.concours] = l
        }
        return parId.values.map { var l = $0; l.remorques.sort(); return l }.sorted { $0.debut > $1.debut }
    }

    private var concoursActuel: LigneConcours? {
        let l = listeConcours
        return l.first { $0.id == concoursChoisi } ?? l.first { $0.id == etat.idConcours } ?? l.first
    }

    /// La remorque choisie, seulement si ce concours en a (HUGO 07/12/2026 : écran à 0 € parce que la remorque
    /// choisie, « MacBook Pro de HUGO », n'avait rien dans ce concours).
    private var remorqueFiltre: String? {
        guard let r = remorque else { return nil }
        if vue == .concours, let c = concoursActuel, !c.remorques.contains(r) { return nil }
        return r
    }

    private func garder(_ v: VenteNoire) -> Bool {
        if let r = remorqueFiltre, v.remorque != r { return false }
        if let j = jour, !Calendar.current.isDate(v.date, inSameDayAs: j) { return false }
        return true
    }

    private var ventesConcours: [VenteNoire] {
        guard let c = concoursActuel else { return [] }
        return toutesVentes.filter { $0.concours == c.id && garder($0) }.sorted { $0.date > $1.date }
    }

    private var joursConcours: [Date] {
        guard let c = concoursActuel else { return [] }
        let dates = toutesVentes.filter { $0.concours == c.id }.map(\.date) + evenements.map(\.date) + instantanes.map(\.date)
        return Array(Set(dates.map { Calendar.current.startOfDay(for: $0) })).sorted()
    }

    private var evenementsFiltres: [EvenementNoir] {
        evenements.filter { e in
            (remorqueFiltre == nil || boite.pointDeVente(e.remorque) == remorqueFiltre) && (jour == nil || Calendar.current.isDate(e.date, inSameDayAs: jour!))
        }
    }

    private var instantanesFiltres: [InstantaneNoir] {
        instantanes.filter { i in
            (remorqueFiltre == nil || boite.pointDeVente(i.remorque) == remorqueFiltre) && (jour == nil || Calendar.current.isDate(i.date, inSameDayAs: jour!))
        }
    }

    private func charger() {
        guard let c = concoursActuel else { evenements = []; instantanes = []; return }
        let rem = c.remorques.isEmpty ? [etat.nomRemorque] : c.remorques
        evenements = boite.evenements(concours: c.id, remorques: rem)
        instantanes = boite.instantanes(concours: c.id, remorques: rem)
    }

    /// Clé de ce qui est montré au centre : quand elle change, fondu court.
    private var cleContenu: String { "\(vue.rawValue)|\(concoursActuel?.id ?? "")|\(remorque ?? "*")|\(jour?.timeIntervalSince1970 ?? 0)" }

    // MARK: - Écran

    var body: some View {
        HStack(spacing: 0) {
            if etat.voirGauche {
                panneauGauche.frame(width: 240).background(Theme.panneau).repere("boite.vues")
                Divider().overlay(Theme.bordure)
            }
            ScrollView {
                Group {
                    switch vue {
                    case .liaisons: LiaisonsView(suivi: liaisons, remorque: etat.nomRemorque)
                    case .concours: centreConcours
                    case .cavaliers: centreCavaliers
                    case .pics: centrePics
                    case .mois: centreMois
                    }
                }
                .padding(22)
                .frame(maxWidth: .infinity, alignment: .leading)
                .id(cleContenu)
                .transition(reduire ? AnyTransition.identity : AnyTransition.opacity.combined(with: .offset(y: 6)))
            }
            .animation(reduire ? nil : .easeOut(duration: 0.18), value: cleContenu)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topTrailing) { if vue != .liaisons { BoutonCadenas().padding(14) } }
            .repere("boite.contenu")
            if etat.voirDroit {
                Divider().overlay(Theme.bordure)
                panneauDroit.frame(width: 280).background(Theme.panneau)
            }
        }
        .onAppear { boite.relire(); archives.relire(forcer: false); charger() }
        .onChange(of: concoursChoisi) { _ in jour = nil; charger() }
        .onChange(of: boite.concours) { _ in charger() }
    }

    // MARK: Panneau de gauche

    private func titreSection(_ t: String) -> some View {
        Text(t.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(1.5)
            .foregroundStyle(Theme.texteTresDiscret).padding(.top, 14).padding(.bottom, 4)
    }

    private func element(_ texte: String, detail: String = "", choisi: Bool, icone: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let icone { Image(systemName: icone).font(.system(size: 12)).frame(width: 16) }
                Text(texte).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                if !detail.isEmpty { Text(detail).font(.system(size: 11)).foregroundStyle(choisi ? Theme.surAccent : Theme.texteTresDiscret) }
            }
            .font(.system(size: 13, weight: choisi ? .semibold : .regular))
            .foregroundStyle(choisi ? Theme.surAccent : Theme.texte)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(choisi ? Theme.accent : Color.clear, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(BoutonPresse())
    }

    private var panneauGauche: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                titreSection("Vue")
                ForEach(Vue.allCases) { v in
                    element(v.rawValue, detail: v == .liaisons && liaisons.enPanne > 0 ? "●" : "", choisi: vue == v, icone: v.icone) { vue = v }
                }
                if vue == .concours || vue == .cavaliers {
                    titreSection("Concours")
                    if listeConcours.isEmpty {
                        Text("Rien encore : la boîte noire se remplit dès qu'un concours démarre.")
                            .font(.system(size: 11)).foregroundStyle(Theme.texteDiscret).padding(.horizontal, 10)
                    }
                    ForEach(listeConcours.prefix(40)) { c in
                        element(c.nom.isEmpty ? c.id : c.nom, detail: c.debut.formatted(.dateTime.month(.abbreviated).locale(Locale(identifier: "fr_FR"))),
                                choisi: concoursActuel?.id == c.id) { concoursChoisi = c.id }
                    }
                }
                if vue != .liaisons {
                titreSection("Remorque")
                element("Toutes", choisi: remorqueFiltre == nil) { remorque = nil }
                ForEach(remorquesConnues, id: \.self) { r in element(r, choisi: remorqueFiltre == r) { remorque = r } }
                if vue == .concours, joursConcours.count > 1 {
                    titreSection("Jours")
                    element("Tout le concours", choisi: jour == nil) { jour = nil }
                    ForEach(joursConcours, id: \.self) { j in
                        element(j.formatted(.dateTime.weekday(.wide).day().locale(Locale(identifier: "fr_FR"))).capitalized,
                                choisi: jour == j) { jour = j }
                    }
                }
                }
            }
            .padding(12)
        }
    }

    private var remorquesConnues: [String] {
        // dans un concours : seulement ses remorques (un seul point de vente → une seule ligne)
        if vue == .concours, let c = concoursActuel, !c.remorques.isEmpty { return c.remorques }
        return Array(Set(toutesVentes.map(\.remorque).filter { !$0.isEmpty } + boite.concours.map(\.remorque))).sorted()
    }

    // MARK: Vue « Concours »

    private var centreConcours: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let c = concoursActuel {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(c.nom.isEmpty ? c.id : c.nom).font(.system(size: 20, weight: .semibold))
                    Text(sousTitreConcours(c)).font(.system(size: 12)).foregroundStyle(Theme.texteDiscret).lineLimit(1)
                }
                HStack(spacing: 6) {
                    ForEach(Onglet.allCases) { o in
                        Button { onglet = o } label: {
                            Text(o.rawValue).font(.system(size: 12, weight: onglet == o ? .semibold : .regular))
                                .foregroundStyle(onglet == o ? Theme.surAccent : Theme.texte)
                                .padding(.horizontal, 12).padding(.vertical, 5)
                                .background(onglet == o ? Theme.accent : Theme.bordure, in: Capsule())
                        }
                        .buttonStyle(BoutonPresse())
                    }
                }
                tuiles(StatsNoires.chiffres(ventesConcours))
                switch onglet {
                case .resume:
                    titre("La journée")
                    Frise(ventes: ventesConcours, evenements: evenementsFiltres, instantanes: instantanesFiltres)
                    HStack(alignment: .top, spacing: 16) {
                        VStack(alignment: .leading, spacing: 8) { titre("Dernières ventes"); tableVentes(Array(ventesConcours.prefix(8))) }
                            .frame(maxWidth: .infinity)
                        VStack(alignment: .leading, spacing: 8) { titre("Par concours (chiffre)"); comparaisonConcours }
                            .frame(maxWidth: .infinity)
                    }
                case .ventes:
                    titre("Toutes les ventes · \(ventesConcours.count)")
                    tableVentes(ventesConcours)
                case .photos: photos
                case .incidents:
                    titre("Incidents et événements · \(evenementsFiltres.count)")
                    Carte { listeEvenements(evenementsFiltres, limite: 400) }
                case .equipe: equipe
                }
            } else {
                vide("La boîte noire est vide", "Elle se remplit toute seule dès qu'un concours démarre : ventes, photos, incidents, équipe.")
            }
        }
    }

    private func sousTitreConcours(_ c: LigneConcours) -> String {
        var m: [String] = []
        if let j = jour { m.append(j.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "fr_FR")))) }
        m.append(remorqueFiltre ?? (c.remorques.isEmpty ? "toutes remorques" : c.remorques.joined(separator: " et ")))
        if let d = (instantanesFiltres.first?.date ?? evenementsFiltres.last?.date), let f = (instantanesFiltres.last?.date ?? evenementsFiltres.first?.date) {
            m.append("\(d.formatted(date: .omitted, time: .shortened)) → \(f.formatted(date: .omitted, time: .shortened))")
        }
        m.append("gardé dans iCloud")
        return m.joined(separator: " · ")
    }

    private func titre(_ t: String) -> some View {
        Text(t).font(.system(size: 16, weight: .semibold)).padding(.top, 4)
    }

    private func tuiles(_ c: StatsNoires.Chiffres) -> some View {
        let parRem = StatsNoires.parRemorque(ventesConcours)
        let photos = instantanesFiltres.last?.photos
        let incidents = evenementsFiltres.filter { $0.genre == .alerte }.count
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 6), spacing: 10) {
            TuileNoire(titre: "Chiffre", valeur: VerrouChiffres.euros(c.total), detail: detailChiffre(c, parRem), or: true)
            TuileNoire(titre: "Commandes", valeur: "\(c.commandes)", detail: "\(c.packs) packs · \(c.admin) admin")
            TuileNoire(titre: "Payé", valeur: VerrouChiffres.euros(c.paye), detail: "CB \(VerrouChiffres.euros(c.payeCB)) · ES \(VerrouChiffres.euros(c.payeES))")
            TuileNoire(titre: "Reste à encaisser", valeur: VerrouChiffres.euros(c.reste), detail: "\(c.nbReste) commande\(c.nbReste > 1 ? "s" : "")",
                  couleur: c.reste > 0 ? Theme.orange : nil)
            TuileNoire(titre: "Panier moyen", valeur: VerrouChiffres.euros(c.panierMoyen.rounded()), detail: c.orga > 0 ? "\(c.orga) ORGA à part" : "")
            TuileNoire(titre: photos == nil ? "Incidents" : "Photos", valeur: photos.map { "\($0)" } ?? "\(incidents)",
                  detail: photos == nil ? "" : "\(incidents) incident\(incidents > 1 ? "s" : "")")
        }
    }

    /// Sous le chiffre : l'objectif du week-end (en euros, caché par le code) ou le chiffre de chaque remorque.
    private func detailChiffre(_ c: StatsNoires.Chiffres, _ parRem: [(remorque: String, chiffres: StatsNoires.Chiffres)]) -> String {
        if let id = concoursActuel?.id, let o = boite.objectifsCA[id], o > 0 {
            return verrou.cache ? "objectif •••• €" : "objectif \(Commande.euros(o)) · \(Int((c.total / o * 100).rounded())) %"
        }
        return parRem.count > 1 ? parRem.map { "\($0.remorque) \(VerrouChiffres.euros($0.chiffres.total))" }.joined(separator: " · ") : ""
    }

    private func tableVentes(_ ventes: [VenteNoire]) -> some View {
        Carte {
            if ventes.isEmpty {
                Text("Aucune vente ici.").font(.system(size: 12)).foregroundStyle(Theme.texteDiscret)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                    GridRow {
                        ForEach(["Heure", "Client", "Quoi", "Rem.", "Montant", "Paiement"], id: \.self) {
                            Text($0).font(.system(size: 11)).foregroundStyle(Theme.texteDiscret)
                        }
                    }
                    ForEach(ventes) { v in
                        GridRow {
                            Text(v.date.formatted(date: jour == nil ? .numeric : .omitted, time: .shortened)).monospacedDigit()
                            Button { ficheChoisie = Commandes.normaliser(v.nom + " " + v.prenom); vue = .cavaliers } label: {
                                Text(v.client.isEmpty ? v.mail : v.client).lineLimit(1)
                            }
                            .buttonStyle(BoutonPresse()).help("Voir la fiche du cavalier")
                            Text(v.quoi + (v.chevaux.isEmpty ? "" : " · " + v.chevaux.joined(separator: ", "))).lineLimit(1)
                                .foregroundStyle(Theme.texteDiscret)
                            Text(v.remorque.isEmpty ? "?" : String(v.remorque.split(separator: " ").last ?? ""))
                            Text(VerrouChiffres.euros(v.montant)).monospacedDigit()
                            PastillePaiement(vente: v)
                        }
                        .font(.system(size: 12))
                    }
                }
            }
        }
    }

    private var comparaisonConcours: some View {
        // les 6 derniers concours, une barre par remorque
        let derniers = Array(listeConcours.prefix(6).reversed())
        let barres: [(String, String, Double)] = derniers.flatMap { c -> [(String, String, Double)] in
            let v = toutesVentes.filter { $0.concours == c.id }
            return StatsNoires.parRemorque(v).map { (c.nom.isEmpty ? c.id : c.nom, $0.remorque, $0.chiffres.total) }
        }
        let maxi = max(barres.map { $0.2 }.max() ?? 1, 1)
        let rems = Array(Set(barres.map { $0.1 })).sorted()
        return Carte {
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(Array(barres.enumerated()), id: \.offset) { _, b in
                    VStack(spacing: 4) {
                        Text(VerrouChiffres.euros(b.2)).font(.system(size: 9)).foregroundStyle(Theme.texteDiscret).lineLimit(1)
                        RoundedRectangle(cornerRadius: 3)
                            .fill(rems.first == b.1 ? Theme.accent : Color(hex: 0x5B8FC7))
                            .frame(height: CGFloat(max(4, 110 * b.2 / maxi)))
                        Text(b.0).font(.system(size: 9)).foregroundStyle(Theme.texteTresDiscret).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .help("\(b.0) · \(b.1) : \(VerrouChiffres.euros(b.2))")
                }
            }
            .frame(height: 150, alignment: .bottom)
            .blur(radius: verrou.cache ? 8 : 0)
            Text(rems.count > 1 ? "Or = \(rems[0]) · bleu = \(rems.dropFirst().joined(separator: ", "))" : "Chiffre des derniers concours")
                .font(.system(size: 11)).foregroundStyle(Theme.texteDiscret)
        }
    }

    private var photos: some View {
        let dernier = instantanesFiltres.last
        return VStack(alignment: .leading, spacing: 10) {
            titre("Épreuves")
            Carte {
                if let d = dernier, !d.epreuves.isEmpty {
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                        GridRow { ForEach(["Épreuve", "Piste", "Engagés", "Partis", "Photos", "Ventes"], id: \.self) { Text($0).font(.system(size: 11)).foregroundStyle(Theme.texteDiscret) } }
                        ForEach(d.epreuves, id: \.numero) { e in
                            GridRow {
                                Text("\(e.numero) · \(e.nom)").lineLimit(1)
                                Text(e.piste)
                                Text("\(e.engages)").monospacedDigit()
                                Text("\(e.partis)").monospacedDigit()
                                Text("\(e.photos)").monospacedDigit()
                                Text("\(ventesConcours.filter { $0.epreuves.contains(e.numero) }.count)").monospacedDigit()
                            }
                            .font(.system(size: 12))
                        }
                    }
                } else {
                    Text("Pas encore d'état des photos pour ce choix (il est pris toutes les 5 minutes pendant le tri).")
                        .font(.system(size: 12)).foregroundStyle(Theme.texteDiscret)
                }
            }
        }
    }

    private var equipe: some View {
        // qui était sur quelle piste, de quelle heure à quelle heure (d'après les états toutes les 5 min)
        var periodes: [String: (piste: String, nom: String, de: Date, a: Date, photos: Int)] = [:]
        for i in instantanesFiltres {
            for p in i.pistes where p.photographe != "personne" && p.etat != "absent" {
                let k = p.piste + "|" + p.photographe
                if var x = periodes[k] { x.a = i.date; x.photos = max(x.photos, p.photos); periodes[k] = x }
                else { periodes[k] = (p.piste, p.photographe, i.date, i.date, p.photos) }
            }
        }
        let l = periodes.values.sorted { ($0.piste, $0.de) < ($1.piste, $1.de) }
        return VStack(alignment: .leading, spacing: 10) {
            titre("Équipe")
            Carte {
                if l.isEmpty {
                    Text("Personne de noté pour ce choix.").font(.system(size: 12)).foregroundStyle(Theme.texteDiscret)
                } else {
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                        ForEach(Array(l.enumerated()), id: \.offset) { _, p in
                            GridRow {
                                Text(p.piste).foregroundStyle(Theme.texteDiscret)
                                Text(p.nom).fontWeight(.semibold)
                                Text("\(p.de.formatted(date: .omitted, time: .shortened)) → \(p.a.formatted(date: .omitted, time: .shortened))").monospacedDigit()
                                Text("\(p.photos) photos").foregroundStyle(Theme.texteDiscret)
                            }
                            .font(.system(size: 12))
                        }
                    }
                }
            }
        }
    }

    // MARK: Vue « Cavaliers »

    private var fiches: [StatsNoires.Fiche] { StatsNoires.fiches(toutesVentes.filter { remorque == nil || $0.remorque == remorque }, listings: archives.listings) }

    private var centreCavaliers: some View {
        let toutes = fiches
        let trouvees = StatsNoires.chercher(recherche, dans: toutes)
        let choisie = toutes.first { $0.id == ficheChoisie } ?? trouvees.first
        return HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                titre("Cavaliers · \(toutes.count)")
                TextField("Rechercher un cavalier, un cheval ou un mail", text: $recherche).textFieldStyle(.roundedBorder)
                VStack(spacing: 2) {
                    ForEach(trouvees.prefix(80)) { f in
                        Button { ficheChoisie = f.id } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(f.nomComplet).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                    Text(f.chevaux.prefix(3).joined(separator: " · ")).font(.system(size: 11)).foregroundStyle(Theme.texteDiscret).lineLimit(1)
                                }
                                Spacer()
                                Text(VerrouChiffres.euros(f.total)).font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.accent)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(choisie?.id == f.id ? Theme.selection : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(BoutonPresse())
                    }
                }
            }
            .frame(width: 300)
            if let f = choisie { fiche(f).frame(maxWidth: .infinity) }
            else { vide("Aucun cavalier", "Les fiches se font toutes seules avec les commandes (mail, nom, chevaux).").frame(maxWidth: .infinity) }
        }
    }

    private func fiche(_ f: StatsNoires.Fiche) -> some View {
        Carte {
            Text(f.nomComplet).font(.system(size: 20, weight: .semibold))
            HStack(spacing: 18) {
                if !f.mails.isEmpty { Label(f.mails.joined(separator: ", "), systemImage: "envelope").textSelection(.enabled) }
                if !f.telephones.isEmpty { Label(f.telephones.joined(separator: ", "), systemImage: "phone").textSelection(.enabled) }
            }
            .font(.system(size: 12)).foregroundStyle(Theme.texteDiscret)
            if !f.chevaux.isEmpty {
                HStack(spacing: 6) {
                    ForEach(f.chevaux.prefix(8), id: \.self) { c in
                        Text(c).font(.system(size: 12)).padding(.horizontal, 10).padding(.vertical, 4).background(Theme.bordure, in: Capsule())
                    }
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                TuileNoire(titre: "Concours vus", valeur: "\(f.concoursVus.count)")
                TuileNoire(titre: "Commandes", valeur: "\(f.ventes.filter { !$0.annulee }.count)")
                TuileNoire(titre: "Total dépensé", valeur: VerrouChiffres.euros(f.total), or: true)
                TuileNoire(titre: "Dernier achat", valeur: f.derniere.map { $0.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "fr_FR"))) } ?? "—")
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 7) {
                GridRow { ForEach(["Date", "Concours", "Chevaux", "Quoi", "Montant", ""], id: \.self) { Text($0).font(.system(size: 11)).foregroundStyle(Theme.texteDiscret) } }
                ForEach(f.ventes) { v in
                    GridRow {
                        Text(v.date.formatted(.dateTime.day().month(.twoDigits).year(.twoDigits))).monospacedDigit()
                        Text(v.nomConcours).lineLimit(1)
                        Text(v.chevaux.joined(separator: ", ")).lineLimit(1)
                        Text(v.source == .admin ? "Admin n° \(v.numeroAdmin)" : "Pack").foregroundStyle(Theme.texteDiscret)
                        Text(VerrouChiffres.euros(v.montant)).monospacedDigit()
                        PastillePaiement(vente: v)
                    }
                    .font(.system(size: 12))
                }
            }
            if let t = StatsNoires.conseil(f, listingEnCours: archives.listing(etat.idConcours)) {
                Conseil(texte: t)
            }
        }
    }

    // MARK: Vue « Pics de vente »

    private var ventesPics: [VenteNoire] { toutesVentes.filter { remorque == nil || $0.remorque == remorque } }

    private var centrePics: some View {
        let ep = StatsNoires.parEpreuve(ventesPics, listings: archives.listings).prefix(15)
        let maxi = max(ep.map(\.montant).max() ?? 1, 1)
        let carte = StatsNoires.carteHeures(ventesPics)
        let jours = carte.keys.sorted { ($0 + 5) % 7 < ($1 + 5) % 7 }        // du lundi au dimanche
        let heures = Array(8...20)
        let maxCase = max(carte.values.flatMap(\.values).max() ?? 1, 1)
        let noms = Calendar.current.weekdaySymbols
        let prev = StatsNoires.prevision(ventesPics)
        return VStack(alignment: .leading, spacing: 14) {
            titre("Ventes par épreuve · tous concours")
            Carte {
                if ep.isEmpty {
                    Text("Pas encore assez de ventes reliées à une épreuve.").font(.system(size: 12)).foregroundStyle(Theme.texteDiscret)
                }
                ForEach(Array(ep)) { e in
                    HStack(spacing: 10) {
                        Text(e.nom).font(.system(size: 12)).lineLimit(1).frame(width: 220, alignment: .leading)
                        GeometryReader { g in
                            RoundedRectangle(cornerRadius: 3).fill(Theme.accent)
                                .frame(width: max(3, g.size.width * CGFloat(e.montant / maxi)), height: 12)
                                .frame(maxHeight: .infinity, alignment: .center)
                        }
                        .frame(height: 18)
                        .blur(radius: verrou.cache ? 6 : 0)
                        Text("\(Int((e.part * 100).rounded())) % · \(VerrouChiffres.euros(e.montant.rounded()))")
                            .font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.texteDiscret).frame(width: 120, alignment: .trailing)
                    }
                    .help("\(e.acheteurs) acheteurs sur \(e.engages) engagés")
                }
                Text("% = part des engagés de l'épreuve qui ont acheté").font(.system(size: 11)).foregroundStyle(Theme.texteTresDiscret)
            }
            titre("Pics de vente par heure")
            Carte {
                Grid(horizontalSpacing: 3, verticalSpacing: 3) {
                    GridRow {
                        Text("")
                        ForEach(heures, id: \.self) { h in Text("\(h) h").font(.system(size: 10)).foregroundStyle(Theme.texteTresDiscret) }
                    }
                    ForEach(jours, id: \.self) { j in
                        GridRow {
                            Text(noms[j - 1].capitalized).font(.system(size: 11)).foregroundStyle(Theme.texteDiscret).frame(width: 70, alignment: .leading)
                            ForEach(heures, id: \.self) { h in
                                let v = carte[j]?[h] ?? 0
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(Theme.accent.opacity(v == 0 ? 0.06 : 0.15 + 0.85 * v / maxCase))
                                    .frame(height: 22)
                                    .blur(radius: verrou.cache ? 5 : 0)
                                    .help("\(noms[j - 1].capitalized) \(h) h : \(VerrouChiffres.euros(v.rounded()))")
                            }
                        }
                    }
                }
                ForEach(prev, id: \.jour) { p in
                    Conseil(texte: "\(noms[p.jour - 1].capitalized) : le pic est entre \(p.de) h et \(p.a) h (\(Int((p.part * 100).rounded())) % du chiffre de la journée). Prévoir du monde au comptoir et l'iPad dès \(p.de) h moins le quart.")
                }
            }
        }
    }

    // MARK: Vue « Par mois »

    private var centreMois: some View {
        let mois = StatsNoires.parMois(ventesPics)
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "yyyy-MM"
        let affiche = DateFormatter()
        affiche.locale = Locale(identifier: "fr_FR")
        affiche.dateFormat = "LLLL yyyy"
        return VStack(alignment: .leading, spacing: 12) {
            titre("Tout l'historique, mois par mois")
            tuiles(StatsNoires.chiffres(ventesPics))
            Carte {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 7) {
                    GridRow { ForEach(["Mois", "Commandes", "Chiffre", "CB", "ES", "Reste", "Panier moyen"], id: \.self) { Text($0).font(.system(size: 11)).foregroundStyle(Theme.texteDiscret) } }
                    ForEach(Array(mois.enumerated()), id: \.offset) { _, m in
                        GridRow {
                            Text(f.date(from: m.mois).map { affiche.string(from: $0).capitalized } ?? m.mois).fontWeight(.semibold)
                            Text("\(m.chiffres.commandes)")
                            Text(VerrouChiffres.euros(m.chiffres.total)).foregroundStyle(Theme.accent)
                            Text(VerrouChiffres.euros(m.chiffres.payeCB))
                            Text(VerrouChiffres.euros(m.chiffres.payeES))
                            Text(VerrouChiffres.euros(m.chiffres.reste)).foregroundStyle(m.chiffres.reste > 0 ? Theme.orange : Theme.texteDiscret)
                            Text(VerrouChiffres.euros(m.chiffres.panierMoyen.rounded()))
                        }
                        .font(.system(size: 12)).monospacedDigit()
                    }
                }
            }
        }
    }

    // MARK: Panneau de droite

    private var coupuresDuJour: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            if liaisons.coupures.isEmpty {
                Text("Aucune coupure aujourd'hui.").font(.system(size: 11)).foregroundStyle(Theme.texteDiscret).padding(.vertical, 6)
            }
            ForEach(liaisons.coupures) { c in
                HStack(alignment: .top, spacing: 8) {
                    Text(c.debut.formatted(date: .omitted, time: .shortened)).font(.system(size: 11)).monospacedDigit()
                        .foregroundStyle(Theme.texteTresDiscret).frame(width: 40, alignment: .leading)
                    Circle().fill(c.fin != nil ? Theme.ok : (c.grave ? Theme.erreur : Theme.orange)).frame(width: 7, height: 7).padding(.top, 4)
                    Text(c.fin.map { f in "\(c.nom) revenu après \(max(1, Int(f.timeIntervalSince(c.debut) / 60))) min" } ?? "\(c.nom) : \(c.texte)")
                        .font(.system(size: 12)).foregroundStyle(Theme.texteDiscret).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 6)
                Divider().overlay(Theme.bordure)
            }
        }
    }

    private var panneauDroit: some View {
        VStack(alignment: .leading, spacing: 0) {
            titreSection(vue == .liaisons ? "Coupures du jour" : "Journal de la boîte noire").padding(.horizontal, 14)
            ScrollView {
                Group {
                    if vue == .liaisons { coupuresDuJour } else { listeEvenements(evenementsFiltres, limite: 150) }
                }
                .padding(.horizontal, 14)
            }
            Divider().overlay(Theme.bordure)
            VStack(alignment: .leading, spacing: 6) {
                titreSection("Exporter")
                Button { exporterCSV() } label: { Label("Ventes (tableur)", systemImage: "tablecells") }.buttonStyle(BoutonStyle())
                    .disabled(verrou.cache).help(verrou.cache ? "Ouvre d'abord les chiffres (cadenas)" : "")
                Button { exporterPDF() } label: { Label("Bilan du concours (PDF)", systemImage: "doc.richtext") }.buttonStyle(BoutonStyle())
                    .disabled(concoursActuel == nil || verrou.cache)
                titreSection("Historique")
                Button { Task { await boite.reprendreHistorique(etat) } } label: {
                    Label("Reprendre l'historique", systemImage: "clock.arrow.circlepath")
                }
                .buttonStyle(BoutonStyle())
                .disabled(boite.etatReprise.hasSuffix("…"))
                .help("Toutes les anciennes commandes de l'admin du stand et les anciens journaux de ce Mac, rangés par concours (d'après les listings, sinon par week-end). Peut se refaire : rien n'est doublé.")
                if !boite.etatReprise.isEmpty {
                    Text(boite.etatReprise).font(.system(size: 11)).foregroundStyle(Theme.texteDiscret).fixedSize(horizontal: false, vertical: true)
                }
                if !boite.etatAdmin.isEmpty {
                    titreSection("Admin du stand")
                    Text(boite.etatAdmin).font(.system(size: 11)).foregroundStyle(Theme.texteDiscret).fixedSize(horizontal: false, vertical: true)
                }
                if !message.isEmpty { Text(message).font(.system(size: 11)).foregroundStyle(Theme.texteDiscret) }
            }
            .padding(14)
        }
    }

    private func listeEvenements(_ l: [EvenementNoir], limite: Int) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            if l.isEmpty {
                Text("Aucun événement noté pour ce choix.").font(.system(size: 11)).foregroundStyle(Theme.texteDiscret).padding(.vertical, 6)
            }
            ForEach(l.prefix(limite)) { e in
                HStack(alignment: .top, spacing: 8) {
                    Text(e.date.formatted(date: .omitted, time: .shortened)).font(.system(size: 11)).monospacedDigit()
                        .foregroundStyle(Theme.texteTresDiscret).frame(width: 40, alignment: .leading)
                    Circle().fill(couleur(e.genre)).frame(width: 7, height: 7).padding(.top, 4)
                    Text("\(e.sujet) · \(e.texte)").font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 5)
                Divider().overlay(Theme.bordure)
            }
        }
    }

    private func couleur(_ g: EvenementNoir.Genre) -> Color {
        switch g {
        case .vente: return Theme.accent
        case .alerte: return Theme.erreur
        case .ok: return Theme.ok
        case .info: return Color(hex: 0x8FC2FF)
        }
    }

    private func vide(_ t: String, _ d: String) -> some View {
        VStack(spacing: 6) {
            Text(t).font(.system(size: 18, weight: .semibold))
            Text(d).font(.system(size: 12)).foregroundStyle(Theme.texteDiscret).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(.top, 80)
    }

    // MARK: Exports

    private func exporterCSV() {
        let ventes = vue == .concours ? ventesConcours : ventesPics
        let p = NSSavePanel()
        p.allowedContentTypes = [.commaSeparatedText]
        p.nameFieldStringValue = "Ventes \(vue == .concours ? (concoursActuel?.nom ?? "") : "tout l'historique").csv"
        guard p.runModal() == .OK, let u = p.url else { return }
        do {
            try StatsNoires.csv(ventes).write(to: u, atomically: true, encoding: .utf8)
            message = "\(ventes.count) ventes enregistrées dans « \(u.lastPathComponent) »."
        } catch {
            message = error.localizedDescription
        }
    }

    private func exporterPDF() {
        guard let c = concoursActuel else { return }
        let p = NSSavePanel()
        p.allowedContentTypes = [.pdf]
        p.nameFieldStringValue = "Bilan \(c.nom).pdf"
        guard p.runModal() == .OK, let u = p.url else { return }
        let bilan = BilanPDF(nom: c.nom.isEmpty ? c.id : c.nom, sousTitre: sousTitreConcours(c),
                             chiffres: StatsNoires.chiffres(ventesConcours), parRemorque: StatsNoires.parRemorque(ventesConcours),
                             ventes: ventesConcours, incidents: evenementsFiltres.filter { $0.genre == .alerte })
        let r = ImageRenderer(content: bilan.frame(width: 595))
        r.render { taille, dessiner in
            var boite = CGRect(origin: .zero, size: taille)
            guard let ctx = CGContext(u as CFURL, mediaBox: &boite, nil) else { return }
            ctx.beginPDFPage(nil)
            dessiner(ctx)
            ctx.endPDFPage()
            ctx.closePDF()
        }
        message = "Bilan enregistré dans « \(u.lastPathComponent) »."
    }
}

// MARK: - Morceaux

/// Appui qui répond (skill Emil) : légère réduction à l'appui, retour rapide ; toute la surface est cliquable.
struct BoutonPresse: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduire
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed && !reduire ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct TuileNoire: View {
    var titre: String
    var valeur: String
    var detail: String = ""
    var or = false
    var couleur: Color?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(titre).font(.system(size: 11)).foregroundStyle(Theme.texteDiscret).lineLimit(1)
            Text(valeur).font(.system(size: 28, weight: .semibold)).monospacedDigit().foregroundStyle(couleur ?? (or ? Theme.accent : Theme.texte))
                .lineLimit(1).minimumScaleFactor(0.6).monospacedDigit()
                .blur(radius: valeur.contains("•") ? 5 : 0)
            if !detail.isEmpty {
                Text(detail).font(.system(size: 11)).foregroundStyle(Theme.texteDiscret).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.carte, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.bordure, lineWidth: 1))
    }
}

struct PastillePaiement: View {
    var vente: VenteNoire

    private var style: (texte: String, fond: Color, encre: Color) {
            if vente.annulee { return ("Annulée", Theme.bordure, Theme.texteDiscret) }
            if vente.paiement == .orga { return ("ORGA", Theme.bordure, Theme.texteDiscret) }
            if !vente.paye { return ("À encaisser", Theme.attentionFond, Theme.attention) }
            switch vente.paiement {
            case .cb: return ("CB", Color(hex: 0x1F3D5E), Color(hex: 0x8FC2FF))
            case .es: return ("ES", Color(hex: 0x3D3A1C), Color(hex: 0xE6CF6A))
            default: return (vente.paiement.rawValue.isEmpty ? "Payé" : vente.paiement.rawValue, Theme.okFond, Theme.ok)
            }
    }

    var body: some View {
        HStack(spacing: 5) {
            Text(style.texte).font(.system(size: 10, weight: .bold)).foregroundStyle(style.encre)
                .padding(.horizontal, 7).padding(.vertical, 2).background(style.fond, in: Capsule()).fixedSize()
            if vente.paye, !vente.payeVia.isEmpty { Text(vente.payeVia).font(.system(size: 10)).foregroundStyle(Theme.texteTresDiscret) }
        }
    }
}

struct Conseil: View {
    var texte: String
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "lightbulb").foregroundStyle(Theme.accent)
            Text(texte).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.accent.opacity(0.35), lineWidth: 1))
    }
}

/// La frise de la journée : une ligne par piste (photos qui arrivent), les ventes de chaque remorque, les incidents.
struct Frise: View {
    @ObservedObject private var verrou = VerrouChiffres.partage
    var ventes: [VenteNoire]
    var evenements: [EvenementNoir]
    var instantanes: [InstantaneNoir]

    private struct Ligne: Identifiable {
        var id: String { nom }
        var nom: String
        var segments: [(Date, Date)]
        var points: [(Date, Color, String)]
    }

    private var lignes: [Ligne] {
        var l: [Ligne] = []
        // pistes : actives entre deux états où leurs photos ont augmenté
        let pistes = Array(Set(instantanes.flatMap { $0.pistes.map(\.piste) })).sorted()
        for p in pistes {
            var segs: [(Date, Date)] = []
            var avant: (Date, Int)?
            for i in instantanes {
                guard let x = i.pistes.first(where: { $0.piste == p }) else { continue }
                if let a = avant, x.photos > a.1 {
                    let d = a.0
                    if let last = segs.last, d.timeIntervalSince(last.1) <= 1 { segs[segs.count - 1].1 = i.date } else { segs.append((d, i.date)) }
                }
                avant = (i.date, x.photos)
            }
            l.append(Ligne(nom: p, segments: segs, points: []))
        }
        for r in Array(Set(ventes.map(\.remorque))).sorted() {
            l.append(Ligne(nom: "Ventes " + (r.isEmpty ? "?" : String(r.split(separator: " ").last ?? "")), segments: [],
                           points: ventes.filter { $0.remorque == r && !$0.annulee }.map { ($0.date, Theme.accent, "\($0.client) · \(VerrouChiffres.euros($0.montant))") }))
        }
        let alertes = evenements.filter { $0.genre == .alerte }
        if !alertes.isEmpty {
            l.append(Ligne(nom: "Incidents", segments: [], points: alertes.map { ($0.date, Theme.erreur, "\($0.sujet) · \($0.texte)") }))
        }
        return l
    }

    var body: some View {
        let dates = ventes.map(\.date) + evenements.map(\.date) + instantanes.map(\.date)
        let debut = dates.min() ?? Date(), fin = max(dates.max() ?? Date(), debut.addingTimeInterval(3600))
        let duree = fin.timeIntervalSince(debut)
        let ls = lignes
        return Carte {
            if ls.isEmpty {
                Text("Rien à montrer pour ce choix.").font(.system(size: 12)).foregroundStyle(Theme.texteDiscret)
            } else {
                VStack(spacing: 6) {
                    ForEach(ls) { ligne in
                        HStack(spacing: 10) {
                            Text(ligne.nom).font(.system(size: 11)).foregroundStyle(Theme.texteDiscret).frame(width: 90, alignment: .leading).lineLimit(1)
                            GeometryReader { g in
                                let x = { (d: Date) -> CGFloat in g.size.width * CGFloat(d.timeIntervalSince(debut) / duree) }
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Theme.bordure.opacity(0.5)).frame(height: 2)
                                    ForEach(Array(ligne.segments.enumerated()), id: \.offset) { _, s in
                                        RoundedRectangle(cornerRadius: 3).fill(Color(hex: 0x5B8FC7))
                                            .frame(width: max(4, x(s.1) - x(s.0)), height: 10).offset(x: x(s.0))
                                    }
                                    ForEach(Array(ligne.points.enumerated()), id: \.offset) { _, p in
                                        Circle().fill(p.1).frame(width: 9, height: 9).offset(x: x(p.0) - 4.5).help(p.2)
                                    }
                                }
                                .frame(maxHeight: .infinity)
                            }
                            .frame(height: 16)
                        }
                    }
                    HStack {
                        Spacer().frame(width: 100)
                        Text(debut.formatted(date: .omitted, time: .shortened))
                        Spacer()
                        Text(debut.addingTimeInterval(duree / 2).formatted(date: .omitted, time: .shortened))
                        Spacer()
                        Text(fin.formatted(date: .omitted, time: .shortened))
                    }
                    .font(.system(size: 10)).foregroundStyle(Theme.texteTresDiscret)
                }
            }
        }
    }
}

/// Le bilan imprimable d'un concours (page A4, fond blanc).
struct BilanPDF: View {
    var nom: String
    var sousTitre: String
    var chiffres: StatsNoires.Chiffres
    var parRemorque: [(remorque: String, chiffres: StatsNoires.Chiffres)]
    var ventes: [VenteNoire]
    var incidents: [EvenementNoir]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Bilan · \(nom)").font(.system(size: 22, weight: .heavy)).italic()
            Text(sousTitre).font(.system(size: 10)).foregroundColor(.gray)
            HStack(spacing: 18) {
                chiffre("Chiffre", Commande.euros(chiffres.total))
                chiffre("Commandes", "\(chiffres.commandes)")
                chiffre("Payé CB", Commande.euros(chiffres.payeCB))
                chiffre("Payé ES", Commande.euros(chiffres.payeES))
                chiffre("Reste", Commande.euros(chiffres.reste))
                chiffre("Panier moyen", Commande.euros(chiffres.panierMoyen.rounded()))
            }
            if parRemorque.count > 1 {
                ForEach(Array(parRemorque.enumerated()), id: \.offset) { _, r in
                    Text("\(r.remorque) : \(Commande.euros(r.chiffres.total)) · \(r.chiffres.commandes) commandes").font(.system(size: 10))
                }
            }
            Divider()
            Text("Ventes").font(.system(size: 13, weight: .bold))
            ForEach(ventes.prefix(60)) { v in
                HStack {
                    Text(v.date.formatted(date: .numeric, time: .shortened)).frame(width: 95, alignment: .leading)
                    Text(v.client).frame(width: 150, alignment: .leading).lineLimit(1)
                    Text(v.quoi).frame(width: 150, alignment: .leading).lineLimit(1)
                    Text(Commande.euros(v.montant)).frame(width: 60, alignment: .trailing)
                    Text(v.annulee ? "annulée" : v.paye ? v.paiement.rawValue : "à encaisser").frame(width: 70, alignment: .leading)
                }
                .font(.system(size: 9))
            }
            if ventes.count > 60 { Text("… et \(ventes.count - 60) autres (voir l'export tableur)").font(.system(size: 9)).foregroundColor(.gray) }
            if !incidents.isEmpty {
                Divider()
                Text("Incidents").font(.system(size: 13, weight: .bold))
                ForEach(incidents.prefix(30)) { e in
                    Text("\(e.date.formatted(date: .omitted, time: .shortened)) · \(e.sujet) · \(e.texte)").font(.system(size: 9))
                }
            }
        }
        .padding(36)
        .foregroundColor(.black)
        .background(Color.white)
    }

    private func chiffre(_ t: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(t).font(.system(size: 9)).foregroundColor(.gray)
            Text(v).font(.system(size: 15, weight: .bold))
        }
    }
}
