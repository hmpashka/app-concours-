import SwiftUI
import TriPhotoCommun
import TriPhotoMoteur

/// « Liaisons » (HUGO 02/12/2026) : tout ce qui doit marcher pendant un concours, OK ou pas OK, pour HUGO seulement
/// (jamais montré au stand). Ce qui ne va pas passe en haut, expliqué en clair ; ce qui marche tient sur une ligne.
/// Recalculé toutes les 5 s à partir de ce que l'app sait déjà (aucune requête réseau en plus, rien de lourd).
struct Liaison: Identifiable, Equatable {
    enum Statut: Int, Comparable {
        case panne = 0, surveiller = 1, ok = 2, inutile = 3
        static func < (a: Statut, b: Statut) -> Bool { a.rawValue < b.rawValue }
    }
    enum Groupe: String { case photos = "Le travail des photos", stand = "Le stand et la piste", partage = "Le partage" }

    var id: String
    var nom: String
    var groupe: Groupe
    var etat: Statut
    /// Une ligne courte (« copie il y a 12 s »).
    var detail: String
    /// L'explication en clair quand ça ne va pas (vide sinon).
    var explication: String = ""
}

/// Une coupure de la journée : début, fin (nil : en cours).
struct CoupureLiaison: Identifiable, Equatable {
    let id = UUID()
    var liaison: String
    var nom: String
    var debut: Date
    var fin: Date?
    var grave: Bool
    var texte: String
}

@MainActor
final class SuiviLiaisons: ObservableObject {
    @Published private(set) var liste: [Liaison] = []
    @Published private(set) var coupures: [CoupureLiaison] = []
    @Published private(set) var verifieLe: Date?
    private var minuterie: Timer?
    private var avant: [String: Liaison.Statut] = [:]
    /// iPhones / iPad vus depuis l'ouverture : s'ils disparaissent, c'est une coupure (pas un « pas utilisé »).
    private var dejaVu: Set<String> = []

    var enPanne: Int { liste.filter { $0.etat == .panne }.count }
    var aSurveiller: Int { liste.filter { $0.etat == .surveiller }.count }
    var marchent: Int { liste.filter { $0.etat == .ok }.count }

    func demarrer() {
        minuterie?.invalidate()
        minuterie = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
            Task { @MainActor in if let e = Etat.courant { e.liaisons.verifier(e) } }
        }
    }

    /// Un tour : quelques lectures en mémoire et un appel « espace libre » au disque.
    func verifier(_ e: Etat) {
        let l = SuiviLiaisons.calculer(e, dejaVu: &dejaVu)
        let maintenant = Date()
        for x in l {
            let a = avant[x.id]
            avant[x.id] = x.etat
            guard let a, a != x.etat else { continue }
            let tombe = (x.etat == .panne || x.etat == .surveiller) && a >= .ok
            let revient = x.etat == .ok && (a == .panne || a == .surveiller)
            if tombe {
                coupures.insert(CoupureLiaison(liaison: x.id, nom: x.nom, debut: maintenant, grave: x.etat == .panne,
                                               texte: x.explication.isEmpty ? x.detail : x.explication), at: 0)
                if x.etat == .panne {
                    Notifieur.partage.signaler(.liaison, titre: "\(x.nom) en panne", texte: x.explication.isEmpty ? x.detail : x.explication,
                                               id: "liaison-\(x.id)")
                }
            } else if revient, let i = coupures.firstIndex(where: { $0.liaison == x.id && $0.fin == nil }) {
                coupures[i].fin = maintenant
            }
            JournalTechnique.partage.suivre("Liaison · \(x.nom)", x.etat == .ok || x.etat == .inutile ? "" : (x.explication.isEmpty ? x.detail : x.explication))
        }
        // les coupures d'un autre jour ne sont plus « du jour »
        coupures.removeAll { !Calendar.current.isDateInToday($0.fin ?? maintenant) && !Calendar.current.isDateInToday($0.debut) }
        if l != liste { liste = l }
        verifieLe = maintenant
    }

    /// « Réessayer maintenant » sur une liaison en rouge ou orange : tout est retenté tout de suite, puis revérifié.
    func reessayer(_ id: String, _ e: Etat) {
        e.verifierNAS()
        e.moteur.reessayerMaintenant()
        if id == "admin" { Task { await e.boiteNoire.lireAdmin(e) } }
        Task { @MainActor [weak self] in
            for d: UInt64 in [1, 3, 6] {
                try? await Task.sleep(nanoseconds: d * 1_000_000_000)
                self?.verifier(e)
            }
        }
    }

    /// Coupures du jour d'une liaison, pour sa frise.
    func coupuresDuJour(_ id: String) -> [CoupureLiaison] { coupures.filter { $0.liaison == id } }

    // MARK: - Les liaisons

    private static func ilYa(_ d: Date?) -> String {
        guard let d else { return "" }
        let s = max(0, Int(Date().timeIntervalSince(d)))
        if s < 60 { return "il y a \(max(1, s)) s" }
        if s < 3600 { return "il y a \(s / 60) min" }
        return "à " + d.formatted(date: .omitted, time: .shortened)
    }

    static func calculer(_ e: Etat, dejaVu: inout Set<String>) -> [Liaison] {
        let r = e.moteur.resume
        let reg = e.reglages
        let actif = e.moteur.actif
        var l: [Liaison] = []

        // Lightroom
        l.append(Liaison(id: "lightroom", nom: "Lightroom", groupe: .photos,
                         etat: !actif ? .inutile : (r.alerteLightroom.isEmpty ? .ok : .surveiller),
                         detail: r.alerteLightroom.isEmpty ? (r.recues > 0 ? "photos bien retrouvées" : "en attente des premières photos") : "photos pas retrouvées",
                         explication: r.alerteLightroom))

        // Serveur local (NAS)
        let nas = reg.dossierServeurLocal
        var etatNAS: Liaison.Statut = nas.isEmpty || !actif ? .inutile : .ok
        var explNAS = ""
        if !nas.isEmpty, actif {
            if e.nasPresent == false {
                etatNAS = .panne
                explNAS = "Le serveur local ne répond pas. \(r.copiesNASEnAttente) copies attendent sur le Mac, elles partiront seules au retour. Le tri et Lightroom continuent."
            } else if r.copiesNASEnAttente > 20 {
                etatNAS = .surveiller
                explNAS = "\(r.copiesNASEnAttente) copies attendent sur le Mac : le serveur local est lent."
            }
            if !r.erreurNAS.isEmpty, etatNAS == .ok { etatNAS = .surveiller; explNAS = r.erreurNAS }
        }
        l.append(Liaison(id: "nas", nom: "Serveur local", groupe: .photos, etat: etatNAS,
                         detail: r.copiesNASEnAttente > 0 ? "\(r.copiesNASEnAttente) en attente" : "à jour", explication: explNAS))

        // Galerie du stand
        if let g = r.galerie {
            l.append(Liaison(id: "galerie", nom: "Galerie du stand", groupe: .photos,
                             etat: g.ok == false ? .panne : .ok,
                             detail: g.le.map { "rafraîchie " + ilYa($0) } ?? "pas encore rafraîchie",
                             explication: g.ok == false ? (g.message.isEmpty ? "La galerie du stand ne répond pas." : g.message) : ""))
        }

        // Galerie en ligne
        if let g = r.galerieEnLigne {
            var et: Liaison.Statut = g.ok == false ? .panne : .ok
            var ex = g.ok == false ? "\(g.message.isEmpty ? "Le serveur de la galerie en ligne refuse la connexion." : g.message) \(g.aFaire) photos attendent, elles partiront seules au retour." : ""
            if et == .ok, g.pauseManuelle { et = .surveiller; ex = "En pause (bouton Pause). \(g.aFaire) photos attendent." }
            l.append(Liaison(id: "enligne", nom: "Galerie en ligne", groupe: .photos, etat: et,
                             detail: g.attendLaNuit ? "envoi cette nuit · \(g.aFaire) à faire"
                                 : (g.aFaire > 0 ? "\(g.aFaire) à envoyer" : (g.derniereReussite.map { "envoi " + ilYa($0) } ?? "à jour")),
                             explication: ex))
        }

        // Sauvegarde 2e disque
        if reg.sauvegardeActive, !reg.dossierSauvegarde.isEmpty {
            let ok = FileManager.default.fileExists(atPath: reg.dossierSauvegarde)
            l.append(Liaison(id: "sauvegarde", nom: "Sauvegarde 2e disque", groupe: .photos, etat: ok ? .ok : .panne,
                             detail: ok ? (libre(reg.dossierSauvegarde).map { "\($0) Go libres" } ?? "branché") : "débranché",
                             explication: ok ? "" : "Le disque de sauvegarde n'est pas branché : les originaux ne sont plus copiés en double."))
        }

        // Disque du Mac (dossier de réception)
        if let go = libre(reg.dossierReception.isEmpty ? NSHomeDirectory() : reg.dossierReception) {
            let et: Liaison.Statut = go < 15 ? .panne : (go < 50 ? .surveiller : .ok)
            l.append(Liaison(id: "disque", nom: "Disque du Mac", groupe: .photos, etat: actif ? et : (et == .ok ? .ok : et),
                             detail: "\(go) Go libres",
                             explication: et == .ok ? "" : "Plus que \(go) Go libres sur le disque du Mac. Libère de la place avant qu'il soit plein."))
        }

        // Chrono
        if let ch = r.chrono {
            l.append(Liaison(id: "chrono", nom: ch.liens.count > 1 ? "Chronos" : "Chrono", groupe: .stand,
                             etat: !actif ? .inutile : (ch.ok == false ? .panne : .ok),
                             detail: ch.vu.map { "passage " + ilYa($0) } ?? "pas encore de passage",
                             explication: ch.ok == false ? (ch.erreur.isEmpty ? "Le chrono ne répond pas : les codes ne sont plus corrigés d'après les passages." : ch.erreur) : ""))
        }

        // iPhones Piste
        let photographes = e.serveur.connectes.filter { !$0.comptoir && !$0.stand && !$0.piste.isEmpty }
        let vieux = e.serveur.iPhoneAMettreAJour
        if !photographes.isEmpty { dejaVu.insert("iphones") }
        if !photographes.isEmpty || dejaVu.contains("iphones") {
            l.append(Liaison(id: "iphones", nom: "iPhones Piste", groupe: .stand,
                             etat: photographes.isEmpty ? .surveiller : (vieux.isEmpty ? .ok : .surveiller),
                             detail: photographes.isEmpty ? "plus aucun relié" : "\(photographes.count) relié\(photographes.count > 1 ? "s" : "")",
                             explication: photographes.isEmpty ? "Plus aucun iPhone de piste n'est relié au Mac (wifi du stand ?)."
                                 : (vieux.isEmpty ? "" : "À mettre à jour : " + vieux.map { $0.nom.isEmpty ? $0.appareil : $0.nom }.joined(separator: ", "))))
        }

        // iPad Comptoir
        let ipad = e.serveur.connectes.filter(\.comptoir)
        if !ipad.isEmpty { dejaVu.insert("ipad") }
        if !ipad.isEmpty || dejaVu.contains("ipad") {
            l.append(Liaison(id: "ipad", nom: "iPad Comptoir", groupe: .stand, etat: ipad.isEmpty ? .panne : .ok,
                             detail: ipad.isEmpty ? "plus relié" : "relié",
                             explication: ipad.isEmpty ? "L'iPad du comptoir n'est plus relié : les paiements carte attendent sur l'iPad et partiront à son retour." : ""))
        }

        // Admin du stand
        if !reg.adresseAdminStand.isEmpty {
            let t = e.boiteNoire.etatAdmin
            let ok = t.isEmpty || t.hasPrefix("Lu à")
            l.append(Liaison(id: "admin", nom: "Admin du stand", groupe: .stand,
                             etat: e.motDePasseAdminStand.isEmpty ? .surveiller : (ok ? .ok : .panne),
                             detail: t.isEmpty ? "pas encore lu" : (ok ? t.components(separatedBy: " · ").first ?? t : "pas lu"),
                             explication: e.motDePasseAdminStand.isEmpty ? "Mot de passe du compte à saisir dans Réglages 9." : (ok ? "" : t)))
        }

        // Réseau UniFi
        if let u = StandsUniFi.partages.udmIci {
            l.append(Liaison(id: "unifi", nom: "Réseau UniFi", groupe: .stand, etat: .ok, detail: u.nom))
        }

        // Internet (licence)
        let lic = Licence.partagee
        let contact = lic.dernierContact
        let horsLigne = contact.map { Date().timeIntervalSince($0) > 30 * 60 } ?? true
        var etLic: Liaison.Statut = horsLigne ? .surveiller : .ok
        var exLic = horsLigne ? "Pas de contact avec internet depuis \(contact.map { ilYa($0) } ?? "l'ouverture"). L'app continue (6 jours sans connexion tolérés)." : ""
        if case .avertissement(let j) = lic.verdict { etLic = .surveiller; exLic = "\(j) jours sans contact avec le serveur des licences." }
        l.append(Liaison(id: "internet", nom: "Internet", groupe: .stand, etat: etLic,
                         detail: horsLigne ? "pas de contact" : "licence active", explication: exLic))

        // iCloud
        let icloud = FileManager.default.ubiquityIdentityToken != nil
        l.append(Liaison(id: "icloud", nom: "iCloud", groupe: .partage, etat: icloud ? .ok : .surveiller,
                         detail: icloud ? "mémoire, listings et boîte noire" : "pas connecté",
                         explication: icloud ? "" : "iCloud n'est pas connecté sur ce Mac : la mémoire, les listings et la boîte noire ne se partagent plus."))

        // Google Drive (remises des prix)
        if reg.remisesActives {
            let ok = !reg.dossierRemises.isEmpty && FileManager.default.fileExists(atPath: reg.dossierRemises)
            let copiees = r.remises.copiees.values.reduce(0, +)
            l.append(Liaison(id: "drive", nom: "Google Drive", groupe: .partage, etat: ok ? .ok : .panne,
                             detail: ok ? (copiees > 0 ? "\(copiees) photos de remise" : "dossier prêt") : "dossier introuvable",
                             explication: ok ? "" : "Le dossier Google Drive des remises des prix est introuvable sur ce Mac."))
        }
        return l
    }

    /// Go libres sur le disque d'un dossier (nil : illisible).
    private static func libre(_ chemin: String) -> Int? {
        let u = URL(fileURLWithPath: chemin)
        guard let v = try? u.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
              let o = v.volumeAvailableCapacityForImportantUsage else { return nil }
        return Int(o / 1_000_000_000)
    }
}

// MARK: - Écran

/// Ce qui ne va pas en haut (une ligne qui s'agrandit en place au clic, avec la frise du jour), ce qui marche en
/// deux colonnes calmes. Mouvement : seul l'agrandissement s'anime (ressort sans rebond), rien ne bouge tout seul.
struct LiaisonsView: View {
    @ObservedObject var suivi: SuiviLiaisons
    var remorque: String
    @Environment(\.accessibilityReduceMotion) private var reduire
    @State private var ouverte: String?

    private var aRegler: [Liaison] { suivi.liste.filter { $0.etat == .panne || $0.etat == .surveiller }.sorted { $0.etat < $1.etat } }
    private var marchent: [Liaison] { suivi.liste.filter { $0.etat == .ok } }
    private var ressort: Animation? { reduire ? nil : .spring(response: 0.3, dampingFraction: 1) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            entete
            if !aRegler.isEmpty {
                titre("À régler")
                VStack(spacing: 0) {
                    ForEach(aRegler) { x in
                        ligneProbleme(x)
                        if x.id != aRegler.last?.id { Divider().overlay(Theme.bordure) }
                    }
                }
                .background(Theme.carte, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.bordure, lineWidth: 1))
            }
            if !marchent.isEmpty {
                titre("Tout va bien")
                let moitie = (marchent.count + 1) / 2
                HStack(alignment: .top, spacing: 12) {
                    colonne(Array(marchent.prefix(moitie)))
                    colonne(Array(marchent.dropFirst(moitie)))
                }
            }
            Text("Une liaison qui tombe passe en haut et envoie une notification (Réglages 9, « Liaison en panne »). Une liaison inutile sur ce concours n'est pas affichée.")
                .font(.system(size: 11)).foregroundStyle(Theme.texteTresDiscret).padding(.top, 18)
                .fixedSize(horizontal: false, vertical: true)
        }
        .animation(ressort, value: ouverte)
        .animation(ressort, value: suivi.liste.map(\.etat))
    }

    private var entete: some View {
        let p = suivi.enPanne, s = suivi.aSurveiller
        let couleur = p > 0 ? Theme.erreur : (s > 0 ? Theme.orange : Theme.ok)
        let phrase = p > 0 ? (p == 1 ? "Une liaison en panne" : "\(p) liaisons en panne")
            : (s > 0 ? (s == 1 ? "Une liaison à surveiller" : "\(s) liaisons à surveiller") : "Tout marche")
        var sous = ["\(suivi.marchent) marche\(suivi.marchent > 1 ? "nt" : "")"]
        if p > 0, s > 0 { sous.append("\(s) à surveiller") }
        sous.append(remorque)
        if let v = suivi.verifieLe { sous.append("vérifié à " + v.formatted(date: .omitted, time: .standard)) }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Circle().fill(couleur).frame(width: 12, height: 12)
                    .background(Circle().fill(couleur.opacity(0.18)).frame(width: 22, height: 22))
                Text(phrase).font(.system(size: 20, weight: .semibold))
            }
            Text(sous.joined(separator: " · ")).font(.system(size: 12)).foregroundStyle(Theme.texteDiscret).padding(.leading, 24)
        }
    }

    private func titre(_ t: String) -> some View {
        Text(t).font(.system(size: 16, weight: .semibold))
            .padding(.top, 24).padding(.bottom, 8).padding(.leading, 2)
    }

    private func couleur(_ e: Liaison.Statut) -> Color {
        switch e { case .panne: return Theme.erreur; case .surveiller: return Theme.orange; default: return Theme.ok }
    }

    /// Ligne « à régler » : toute la ligne est cliquable (loi de Fitts) ; elle s'agrandit en place avec la frise.
    private func ligneProbleme(_ x: Liaison) -> some View {
        let depuis = suivi.coupuresDuJour(x.id).first { $0.fin == nil }?.debut
        return VStack(alignment: .leading, spacing: 0) {
        Button { ouverte = ouverte == x.id ? nil : x.id } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Circle().fill(couleur(x.etat)).frame(width: 9, height: 9)
                    Text(x.nom).font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text(depuis.map { "depuis " + $0.formatted(date: .omitted, time: .shortened) } ?? (x.etat == .panne ? "en panne" : "à surveiller"))
                        .font(.system(size: 12)).foregroundStyle(Theme.texteDiscret).monospacedDigit()
                }
                Text(x.explication.isEmpty ? x.detail : x.explication)
                    .font(.system(size: 12)).foregroundStyle(Theme.texteDiscret)
                    .fixedSize(horizontal: false, vertical: true).padding(.leading, 19)
                if ouverte == x.id {
                    FriseLiaison(coupures: suivi.coupuresDuJour(x.id)).padding(.leading, 19).padding(.top, 4)
                        .transition(reduire ? .opacity : .opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(BoutonPresse())
        // Problème réglé en coulisse (HUGO 06/12/2026) : on force un nouvel essai tout de suite.
        Button {
            if let e = Etat.courant { suivi.reessayer(x.id, e) }
        } label: {
            Label("Réessayer maintenant", systemImage: "arrow.clockwise")
        }
        .buttonStyle(BoutonStyle())
        .padding(.leading, 35).padding(.bottom, 12)
        .help("Problème réglé de ton côté ? L'app réessaie tout de suite au lieu d'attendre le prochain essai.")
        }
    }

    private func colonne(_ l: [Liaison]) -> some View {
        VStack(spacing: 0) {
            ForEach(l) { x in
                Button { ouverte = ouverte == x.id ? nil : x.id } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 10) {
                            Circle().fill(Theme.ok).frame(width: 7, height: 7)
                            Text(x.nom).font(.system(size: 13))
                            Spacer(minLength: 8)
                            Text(x.detail).font(.system(size: 12)).foregroundStyle(Theme.texteTresDiscret).lineLimit(1).monospacedDigit()
                        }
                        if ouverte == x.id {
                            FriseLiaison(coupures: suivi.coupuresDuJour(x.id)).padding(.leading, 17)
                                .transition(.opacity)
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(BoutonPresse())
                if x.id != l.last?.id { Divider().overlay(Theme.bordure) }
            }
        }
        .background(Theme.carte, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.bordure, lineWidth: 1))
        .frame(maxWidth: .infinity, alignment: .top)
    }
}

/// La journée d'une liaison, de 7 h à maintenant (au moins 19 h) : vert = marche, rouge = coupure.
struct FriseLiaison: View {
    var coupures: [CoupureLiaison]

    var body: some View {
        let cal = Calendar.current
        let maintenant = Date()
        let debut = cal.date(bySettingHour: 7, minute: 0, second: 0, of: maintenant) ?? maintenant
        let fin = max(maintenant, cal.date(bySettingHour: 19, minute: 0, second: 0, of: maintenant) ?? maintenant)
        let total = max(1, fin.timeIntervalSince(debut))
        let ecoule = max(0, min(1, maintenant.timeIntervalSince(debut) / total))
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.bordure)
                    Capsule().fill(Theme.ok.opacity(0.45)).frame(width: g.size.width * ecoule)
                    ForEach(coupures) { c in
                        let a = max(0, c.debut.timeIntervalSince(debut) / total)
                        let b = min(1, (c.fin ?? maintenant).timeIntervalSince(debut) / total)
                        Capsule().fill(c.grave ? Theme.erreur : Theme.orange)
                            .frame(width: max(3, g.size.width * (b - a)))
                            .offset(x: g.size.width * a)
                    }
                }
            }
            .frame(height: 4)
            HStack {
                Text("7 h"); Spacer(); Text("11 h"); Spacer(); Text("15 h"); Spacer()
                Text(fin > (cal.date(bySettingHour: 19, minute: 0, second: 0, of: maintenant) ?? fin) ? "maintenant" : "19 h")
            }
            .font(.system(size: 10)).foregroundStyle(Theme.texteTresDiscret).monospacedDigit()
        }
    }
}
