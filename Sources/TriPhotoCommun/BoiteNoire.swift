import Foundation

// Boîte noire de Groom Pix (HUGO 02/12/2026) : tout ce que le stand a vécu, gardé pour toujours dans iCloud,
// consultable même quand les stands sont éteints. Les ventes (packs Groom Pix + commandes de l'admin du stand),
// les événements (journal technique), l'état des photos et de l'équipe (instantanés), par concours et par remorque.
// Ici : les données et les calculs (stats, fiches cavaliers, pics de vente, prévision), sans interface.

/// Une vente, d'où qu'elle vienne : pack pris dans Groom Pix, ou commande de l'admin du stand (serveur local).
public struct VenteNoire: Codable, Sendable, Equatable, Identifiable, Hashable {
    public enum Source: String, Codable, Sendable { case groomPix, admin }
    public enum Paiement: String, Codable, Sendable, CaseIterable {
        case cb = "CB", es = "ES", orga = "ORGA", cheque = "Chèque", virement = "Virement", aucun = ""
    }

    /// « gp-<id> » ou « admin-<remorque>-<numéro> » (deux admins de remorques différentes peuvent avoir le même numéro).
    public var id: String
    public var source: Source
    public var concours: String
    public var nomConcours: String
    public var remorque: String
    public var date: Date
    public var nom: String
    public var prenom: String
    public var mail: String
    public var telephone: String
    public var chevaux: [String]
    /// Épreuves de la commande : « 07 » (numéro) — retrouvées dans le listing pour une commande de l'admin.
    public var epreuves: [String]
    /// « Pack · 2 chevaux », « Commande admin n° 2911 »
    public var quoi: String
    public var montant: Double
    public var paiement: Paiement
    public var paye: Bool
    public var annulee: Bool
    /// Numéro de la commande dans l'admin (vide pour un pack Groom Pix pas envoyé).
    public var numeroAdmin: String
    /// « iPad », « admin », « Groom Pix » : où le paiement a été noté.
    public var payeVia: String
    /// Statut de l'admin en clair (« Commande payée », « PACK PAYEE A FAIRE »…), vide pour un pack.
    public var statut: String

    public init(id: String, source: Source, concours: String, nomConcours: String, remorque: String, date: Date,
                nom: String, prenom: String, mail: String = "", telephone: String = "", chevaux: [String] = [],
                epreuves: [String] = [], quoi: String, montant: Double, paiement: Paiement, paye: Bool,
                annulee: Bool = false, numeroAdmin: String = "", payeVia: String = "", statut: String = "") {
        self.id = id; self.source = source; self.concours = concours; self.nomConcours = nomConcours
        self.remorque = remorque; self.date = date; self.nom = nom; self.prenom = prenom; self.mail = mail
        self.telephone = telephone; self.chevaux = chevaux; self.epreuves = epreuves; self.quoi = quoi
        self.montant = montant; self.paiement = paiement; self.paye = paye; self.annulee = annulee
        self.numeroAdmin = numeroAdmin; self.payeVia = payeVia; self.statut = statut
    }

    public var client: String { [nom, prenom].filter { !$0.isEmpty }.joined(separator: " ") }
    /// À encaisser : ni payée, ni annulée, ni offerte (ORGA).
    public var aEncaisser: Bool { !paye && !annulee && paiement != .orga }

    /// Un pack pris dans Groom Pix (Mac, iPhone).
    public static func depuis(_ k: Commande) -> VenteNoire {
        var paiement: Paiement = .aucun
        var via = ""
        if k.paiementComptoir != nil {
            paiement = .cb; via = "iPad"
        } else if let v = k.vente, v.paye {
            let m = Commandes.normaliser(v.moyen ?? "")
            paiement = m.contains("esp") ? .es : m.contains("orga") ? .orga : .cb
            via = "admin"
        } else {
            // payé à la main dans Groom Pix ? Le règlement choisi ne dit pas que c'est payé : on garde « à encaisser ».
            switch k.reglement {
            case .cb: paiement = .cb
            case .especes: paiement = .es
            case .cheque: paiement = .cheque
            case .virement: paiement = .virement
            }
        }
        let n = k.chevaux.count
        return VenteNoire(id: "gp-" + k.id, source: .groomPix, concours: k.concours, nomConcours: k.nomConcours,
                          remorque: k.remorque ?? "", date: k.creeeLe, nom: k.nom, prenom: k.prenom, mail: k.mail,
                          telephone: k.telephone, chevaux: k.chevaux,
                          epreuves: Array(Set(k.lignes.map { CodePassage.deuxChiffres($0.epreuve) })).sorted(),
                          quoi: "Pack · \(n) \(n > 1 ? "chevaux" : "cheval")", montant: k.prix, paiement: paiement,
                          paye: k.payee, annulee: k.vente?.annulee == true, numeroAdmin: k.vente?.numero ?? "",
                          payeVia: k.payee ? via : "")
    }
}

/// Un événement du stand (ligne du journal technique, clôture, ouverture…).
public struct EvenementNoir: Codable, Sendable, Equatable, Identifiable, Hashable {
    public enum Genre: String, Codable, Sendable { case info, vente, alerte, ok }
    public var id: String { "\(date.timeIntervalSince1970)|\(sujet)|\(texte)" }
    public var date: Date
    public var remorque: String
    public var sujet: String
    public var texte: String

    public init(date: Date, remorque: String, sujet: String, texte: String) {
        self.date = date; self.remorque = remorque; self.sujet = sujet; self.texte = texte
    }

    /// Couleur de la pastille : d'après le sujet et les mots du texte.
    public var genre: Genre {
        let s = Commandes.normaliser(sujet + " " + texte)
        if s.contains("comptoir") || s.contains("paiement") || s.contains("commande") || s.contains("vente") { return .vente }
        if ["absent", "injoignable", "erreur", "silencieux", "refuse", "perdu", "plein", "ne repond", "echec", "bloque"]
            .contains(where: { s.contains($0) }) { return .alerte }
        if ["ok", "cloture", "revenu", "ouvert", "repris"].contains(where: { s.contains($0) }) { return .ok }
        return .info
    }
}

/// L'état du stand à un moment (pris toutes les 5 min quand quelque chose a changé) : photos, épreuves, équipe.
public struct InstantaneNoir: Codable, Sendable, Equatable {
    public struct Piste: Codable, Sendable, Equatable, Hashable {
        public var piste: String
        public var photographe: String
        public var photos: Int
        public var etat: String
        public init(piste: String, photographe: String, photos: Int, etat: String) {
            self.piste = piste; self.photographe = photographe; self.photos = photos; self.etat = etat
        }
    }
    public struct Epreuve: Codable, Sendable, Equatable, Hashable {
        public var numero: String
        public var nom: String
        public var piste: String
        public var engages: Int
        public var partis: Int
        public var statut: String
        public var photos: Int
        public init(numero: String, nom: String, piste: String, engages: Int, partis: Int, statut: String, photos: Int) {
            self.numero = numero; self.nom = nom; self.piste = piste; self.engages = engages; self.partis = partis
            self.statut = statut; self.photos = photos
        }
    }

    public var date: Date
    public var remorque: String
    public var photos: Int
    public var aValider: Int
    public var pistes: [Piste]
    public var epreuves: [Epreuve]
    public var alertes: Int

    public init(date: Date, remorque: String, photos: Int, aValider: Int, pistes: [Piste], epreuves: [Epreuve], alertes: Int) {
        self.date = date; self.remorque = remorque; self.photos = photos; self.aValider = aValider
        self.pistes = pistes; self.epreuves = epreuves; self.alertes = alertes
    }

    /// Fait depuis l'état du stand envoyé aux iPhone (mêmes chiffres que le mode Stand).
    public static func depuis(_ s: StandPiste, remorque: String, date: Date = Date()) -> InstantaneNoir {
        InstantaneNoir(date: date, remorque: remorque, photos: s.photos, aValider: s.aValider,
                       pistes: s.equipe.map { Piste(piste: $0.piste, photographe: $0.nom, photos: $0.photos, etat: $0.etat) },
                       epreuves: s.epreuves.map { Epreuve(numero: $0.numero, nom: $0.nom, piste: $0.piste, engages: $0.engages,
                                                          partis: $0.partis, statut: $0.statut, photos: $0.photos) },
                       alertes: s.alertes.count)
    }

    /// Même contenu (sans l'heure) : inutile de le garder deux fois.
    public func memeQue(_ a: InstantaneNoir?) -> Bool {
        guard let a else { return false }
        return a.photos == photos && a.aValider == aValider && a.pistes == pistes && a.epreuves == epreuves && a.alertes == alertes
    }
}

/// Un concours vu par une remorque : nom, premier et dernier signe de vie.
public struct ConcoursNoir: Codable, Sendable, Equatable, Identifiable, Hashable {
    public var id: String { concours + "|" + remorque }
    public var concours: String
    public var nom: String
    public var remorque: String
    public var debut: Date
    public var fin: Date

    public init(concours: String, nom: String, remorque: String, debut: Date, fin: Date) {
        self.concours = concours; self.nom = nom; self.remorque = remorque; self.debut = debut; self.fin = fin
    }
}

// MARK: - Calculs

public enum StatsNoires {
    public struct Chiffres: Sendable, Equatable {
        public var commandes = 0
        public var packs = 0
        public var admin = 0
        /// Chiffre d'affaires : tout sauf les annulées et l'ORGA.
        public var total: Double = 0
        public var payeCB: Double = 0
        public var payeES: Double = 0
        public var payeAutre: Double = 0
        public var reste: Double = 0
        public var nbReste = 0
        public var orga = 0
        public init() {}
        public var paye: Double { payeCB + payeES + payeAutre }
        public var panierMoyen: Double {
            let n = commandes - orga
            return n > 0 ? total / Double(n) : 0
        }
    }

    public static func chiffres(_ ventes: [VenteNoire]) -> Chiffres {
        var c = Chiffres()
        for v in ventes where !v.annulee {
            c.commandes += 1
            if v.source == .groomPix { c.packs += 1 } else { c.admin += 1 }
            if v.paiement == .orga { c.orga += 1; continue }
            c.total += v.montant
            if v.paye {
                switch v.paiement {
                case .cb: c.payeCB += v.montant
                case .es: c.payeES += v.montant
                default: c.payeAutre += v.montant
                }
            } else {
                c.reste += v.montant
                c.nbReste += 1
            }
        }
        return c
    }

    /// Chiffres par remorque (« Remorque A » → …), dans l'ordre des noms.
    public static func parRemorque(_ ventes: [VenteNoire]) -> [(remorque: String, chiffres: Chiffres)] {
        Dictionary(grouping: ventes) { $0.remorque.isEmpty ? "?" : $0.remorque }
            .map { (remorque: $0.key, chiffres: chiffres($0.value)) }
            .sorted { $0.remorque < $1.remorque }
    }

    /// Une commande de l'admin ne dit ni le cheval ni l'épreuve : on les retrouve dans le listing du concours
    /// d'après le nom du client. Une vente déjà remplie n'est pas touchée.
    public static func rattacher(_ ventes: [VenteNoire], listings: [ListingConcours]) -> [VenteNoire] {
        let parId = Dictionary(listings.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return ventes.map { v in
            guard v.epreuves.isEmpty || v.chevaux.isEmpty || (v.source == .admin && v.prenom.isEmpty),
                  let l = parId[v.concours] else { return v }
            let cle = Commandes.normaliser(v.nom + " " + v.prenom)
            guard !cle.isEmpty else { return v }
            let couples = l.couples.filter {
                let c = Commandes.normaliser($0.nom + " " + $0.prenom)
                return c == cle || Commandes.normaliser($0.prenom + " " + $0.nom) == cle
            }
            guard !couples.isEmpty else { return v }
            var n = v
            // l'admin donne « Prénom Nom » ou « NOM Prénom » d'un bloc : on reprend l'écriture du listing
            if n.source == .admin && n.prenom.isEmpty { n.nom = couples[0].nom; n.prenom = couples[0].prenom }
            if n.chevaux.isEmpty { n.chevaux = Array(Set(couples.map(\.cheval))).sorted() }
            if n.epreuves.isEmpty { n.epreuves = Array(Set(couples.map { CodePassage.deuxChiffres($0.epreuve) })).sorted() }
            return n
        }
    }

    // MARK: Fiches cavaliers

    public struct Fiche: Sendable, Equatable, Identifiable {
        public var id: String
        public var nom: String
        public var prenom: String
        public var mails: [String]
        public var telephones: [String]
        public var chevaux: [String]
        /// Concours où il était engagé (listings), achat ou pas.
        public var concoursVus: [String]
        public var ventes: [VenteNoire]
        public var total: Double { ventes.filter { !$0.annulee && $0.paiement != .orga }.reduce(0) { $0 + $1.montant } }
        public var derniere: Date? { ventes.map(\.date).max() }
        public var nomComplet: String { [nom, prenom].filter { !$0.isEmpty }.joined(separator: " ") }
    }

    /// Une fiche par cavalier : ses commandes de tous les concours (rattachées par le mail, sinon par le nom),
    /// ses chevaux et les concours où il était engagé. Les plus gros acheteurs d'abord.
    public static func fiches(_ ventes: [VenteNoire], listings: [ListingConcours]) -> [Fiche] {
        var parCle: [String: Fiche] = [:]
        var cleDuMail: [String: String] = [:]
        func cleNom(_ nom: String, _ prenom: String) -> String { Commandes.normaliser(nom + " " + prenom) }

        for v in ventes.sorted(by: { $0.date < $1.date }) {
            let mail = v.mail.trimmingCharacters(in: .whitespaces).lowercased()
            var cle = cleNom(v.nom, v.prenom)
            if !mail.isEmpty, let c = cleDuMail[mail] { cle = c }       // même mail, nom écrit autrement
            if cle.isEmpty { cle = mail }
            guard !cle.isEmpty else { continue }
            if !mail.isEmpty, cleDuMail[mail] == nil { cleDuMail[mail] = cle }
            var f = parCle[cle] ?? Fiche(id: cle, nom: v.nom, prenom: v.prenom, mails: [], telephones: [], chevaux: [],
                                         concoursVus: [], ventes: [])
            if !mail.isEmpty, !f.mails.contains(mail) { f.mails.append(mail) }
            let tel = v.telephone.trimmingCharacters(in: .whitespaces)
            if !tel.isEmpty, !f.telephones.contains(tel) { f.telephones.append(tel) }
            for c in v.chevaux where !f.chevaux.contains(where: { Commandes.normaliser($0) == Commandes.normaliser(c) }) {
                f.chevaux.append(c)
            }
            if !f.concoursVus.contains(v.concours) { f.concoursVus.append(v.concours) }
            f.ventes.append(v)
            parCle[cle] = f
        }
        // concours où ils étaient engagés sans rien acheter, et leurs autres chevaux
        for l in listings {
            for c in l.couples {
                let cle = cleNom(c.nom, c.prenom)
                guard var f = parCle[cle] else { continue }
                if !f.concoursVus.contains(l.id) { f.concoursVus.append(l.id) }
                if !f.chevaux.contains(where: { Commandes.normaliser($0) == Commandes.normaliser(c.cheval) }) { f.chevaux.append(c.cheval) }
                parCle[cle] = f
            }
        }
        return parCle.values.map { f in
            var g = f
            g.ventes.sort { $0.date > $1.date }
            return g
        }
        .sorted { ($0.total, $0.nomComplet) > ($1.total, $1.nomComplet) }
    }

    /// Fiches dont le nom, le prénom, un cheval ou un mail commence par chaque mot tapé.
    public static func chercher(_ texte: String, dans fiches: [Fiche]) -> [Fiche] {
        let mots = Commandes.normaliser(texte).split(separator: " ").map(String.init)
        guard !mots.isEmpty else { return fiches }
        return fiches.filter { f in
            let siens = (Commandes.normaliser(f.nom + " " + f.prenom + " " + f.chevaux.joined(separator: " ")).split(separator: " ").map(String.init)
                         + f.mails)
            return mots.allSatisfy { m in siens.contains { $0.hasPrefix(m) } }
        }
    }

    /// Le petit conseil de la fiche : « Achète à 4 concours sur 5 », « Engagé(e) au concours en cours (épreuve 05) ».
    public static func conseil(_ f: Fiche, listingEnCours: ListingConcours?) -> String? {
        var phrases: [String] = []
        let achats = Set(f.ventes.filter { !$0.annulee }.map(\.concours)).count
        if f.concoursVus.count >= 2, achats > 0 {
            phrases.append(achats * 2 >= f.concoursVus.count
                           ? "Achète souvent : \(achats) concours sur \(f.concoursVus.count)."
                           : "Achète parfois : \(achats) concours sur \(f.concoursVus.count).")
        }
        if let favori = Dictionary(grouping: f.ventes.flatMap(\.chevaux), by: { $0 }).max(by: { $0.value.count < $1.value.count }),
           favori.value.count >= 2 {
            phrases.append("Surtout avec \(favori.key).")
        }
        if let l = listingEnCours {
            let cle = Commandes.normaliser(f.nom + " " + f.prenom)
            let eps = Array(Set(l.couples.filter { Commandes.normaliser($0.nom + " " + $0.prenom) == cle }
                .map { CodePassage.deuxChiffres($0.epreuve) })).sorted()
            let dejaPris = f.ventes.contains { $0.concours == l.id && !$0.annulee }
            if !eps.isEmpty && !dejaPris {
                phrases.append("Engagé(e) sur ce concours (épreuve\(eps.count > 1 ? "s" : "") \(eps.joined(separator: ", "))) : pas encore de commande.")
            }
        }
        return phrases.isEmpty ? nil : phrases.joined(separator: " ")
    }

    // MARK: Pics de vente

    public struct ParEpreuve: Sendable, Equatable, Identifiable {
        public var id: String { nom }
        /// Nom de l'épreuve tel quel (« Grand Prix 1m35 ») : on compare les épreuves de même nom entre concours.
        public var nom: String
        public var engages: Int
        public var acheteurs: Int
        public var montant: Double
        public var part: Double { engages > 0 ? Double(acheteurs) / Double(engages) : 0 }
    }

    /// Pour chaque épreuve (regroupée par nom sur tous les concours) : engagés, cavaliers qui ont acheté, chiffre.
    /// Le montant d'une commande sur plusieurs épreuves est partagé entre elles.
    public static func parEpreuve(_ ventes: [VenteNoire], listings: [ListingConcours]) -> [ParEpreuve] {
        let concoursVendus = Set(ventes.map(\.concours))
        var engages: [String: Int] = [:]
        var nomAffiche: [String: String] = [:]
        var nomDe: [String: String] = [:]          // « concours|07 » → clé du nom
        for l in listings where concoursVendus.contains(l.id) {
            for c in l.couples {
                let cle = Commandes.normaliser(c.nomEpreuve.isEmpty ? "Épreuve \(c.epreuve)" : c.nomEpreuve)
                engages[cle, default: 0] += 1
                if nomAffiche[cle] == nil { nomAffiche[cle] = c.nomEpreuve.isEmpty ? "Épreuve \(c.epreuve)" : c.nomEpreuve }
                nomDe[l.id + "|" + CodePassage.deuxChiffres(c.epreuve)] = cle
            }
        }
        var acheteurs: [String: Set<String>] = [:]
        var montant: [String: Double] = [:]
        for v in ventes where !v.annulee && v.paiement != .orga && !v.epreuves.isEmpty {
            let cles = v.epreuves.compactMap { nomDe[v.concours + "|" + $0] }
            guard !cles.isEmpty else { continue }
            for k in Set(cles) {
                acheteurs[k, default: []].insert(v.concours + "|" + Commandes.normaliser(v.nom + " " + v.prenom))
                montant[k, default: 0] += v.montant / Double(Set(cles).count)
            }
        }
        return engages.keys.map { k in
            ParEpreuve(nom: nomAffiche[k] ?? k, engages: engages[k] ?? 0, acheteurs: acheteurs[k]?.count ?? 0, montant: montant[k] ?? 0)
        }
        .filter { $0.acheteurs > 0 || $0.engages >= 5 }
        .sorted { ($0.montant, $0.part) > ($1.montant, $1.part) }
    }

    /// Chiffre de vente par jour de la semaine (1 = dimanche … 7 = samedi) et par heure (0-23).
    public static func carteHeures(_ ventes: [VenteNoire], calendrier: Calendar = .current) -> [Int: [Int: Double]] {
        var r: [Int: [Int: Double]] = [:]
        for v in ventes where !v.annulee && v.paiement != .orga {
            let j = calendrier.component(.weekday, from: v.date)
            let h = calendrier.component(.hour, from: v.date)
            r[j, default: [:]][h, default: 0] += v.montant
        }
        return r
    }

    public struct Prevision: Sendable, Equatable {
        /// Jour de la semaine (1 = dimanche), début et fin du pic (heures).
        public var jour: Int
        public var de: Int
        public var a: Int
        /// Part du chiffre de ce jour-là faite pendant le pic.
        public var part: Double
    }

    /// Pour chaque jour de la semaine où l'on a vendu : les deux heures de suite qui font le plus de chiffre.
    public static func prevision(_ ventes: [VenteNoire], calendrier: Calendar = .current) -> [Prevision] {
        carteHeures(ventes, calendrier: calendrier).compactMap { jour, heures in
            let total = heures.values.reduce(0, +)
            guard total > 0 else { return nil }
            let meilleur = (0...22).max { (heures[$0, default: 0] + heures[$0 + 1, default: 0]) < (heures[$1, default: 0] + heures[$1 + 1, default: 0]) } ?? 0
            let pic = heures[meilleur, default: 0] + heures[meilleur + 1, default: 0]
            return Prevision(jour: jour, de: meilleur, a: meilleur + 2, part: pic / total)
        }
        .sorted { $0.jour < $1.jour }
    }

    /// Chiffre par mois (« 2026-11 » → chiffres), les plus récents d'abord.
    public static func parMois(_ ventes: [VenteNoire], calendrier: Calendar = .current) -> [(mois: String, chiffres: Chiffres)] {
        Dictionary(grouping: ventes) { v -> String in
            let c = calendrier.dateComponents([.year, .month], from: v.date)
            return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
        }
        .map { (mois: $0.key, chiffres: chiffres($0.value)) }
        .sorted { $0.mois > $1.mois }
    }

    /// Les ventes en tableur (CSV « ; », UTF-8 avec BOM pour Excel / Numbers).
    public static func csv(_ ventes: [VenteNoire]) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "dd/MM/yyyy;HH:mm"
        func champ(_ s: String) -> String {
            let t = s.replacingOccurrences(of: "\"", with: "\"\"")
            return t.contains(";") || t.contains("\n") || t.contains("\"") ? "\"\(t)\"" : t
        }
        var lignes = ["Date;Heure;Concours;Remorque;Source;N° admin;Nom;Prénom;Mail;Téléphone;Chevaux;Épreuves;Quoi;Montant;Paiement;Payé;Annulée;Payé via"]
        for v in ventes.sorted(by: { $0.date < $1.date }) {
            lignes.append([f.string(from: v.date), champ(v.nomConcours), champ(v.remorque),
                           v.source == .admin ? "Admin" : "Groom Pix", v.numeroAdmin, champ(v.nom), champ(v.prenom), champ(v.mail),
                           champ(v.telephone), champ(v.chevaux.joined(separator: ", ")), v.epreuves.joined(separator: ", "),
                           champ(v.quoi), String(format: "%.2f", v.montant).replacingOccurrences(of: ".", with: ","),
                           v.paiement.rawValue, v.paye ? "oui" : "non", v.annulee ? "oui" : "non", v.payeVia]
                .joined(separator: ";"))
        }
        return "\u{FEFF}" + lignes.joined(separator: "\r\n") + "\r\n"
    }
}
