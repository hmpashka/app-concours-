import Foundation

/// Lecture des commandes de l'admin ACTUEL du stand (serveur local Symfony / Sonata, page « Commandes »),
/// pour la boîte noire (HUGO 02/12/2026). L'admin n'a pas d'API : Groom Pix s'y connecte comme une personne
/// (compte « groompix ») et prend l'export de la liste (`/admin/app/order-order/export?format=json`).
///
/// L'export ne donne pas toujours le statut ni le moyen de paiement (Sonata n'exporte par défaut que les champs
/// simples). On demande donc l'export filtré par statut, puis par moyen de paiement : on sait ainsi le statut et
/// le paiement de chaque commande, quels que soient les champs exportés. Les noms des colonnes sont lus avec
/// souplesse (« Created At », « createdAt », « Date »…).
public enum LecteurAdminStand {
    /// Statuts de l'admin (Commandes › Statuts).
    public static let statuts: [(code: String, libelle: String)] = [
        ("1", "Nouvelle commande"), ("2", "Commande payée"), ("3", "En attente de paiement"), ("4", "Annulée"),
        ("5", "ORGA"), ("7", "PACK PAYEE A FAIRE"), ("8", "PACK PAYEE FAIT ET ENVOYEE"),
    ]
    /// Moyens de paiement de l'admin (Commandes › Moyens de paiement).
    public static let paiements: [(code: String, paiement: VenteNoire.Paiement)] = [("1", .cb), ("2", .es), ("3", .orga)]

    public static func statutPaye(_ code: String) -> Bool { ["2", "7", "8"].contains(code) }
    public static func libelle(statut code: String) -> String { statuts.first { $0.code == code }?.libelle ?? "" }

    /// Une commande lue dans l'export.
    public struct CommandeAdmin: Sendable, Equatable {
        public var numero: String
        public var date: Date?
        public var client: String
        public var mail: String
        public var telephone: String
        public var montant: Double
        public var commentaire: String
        /// Lu dans l'export s'il y est (sinon donné par le filtre).
        public var statut: String
        public var paiement: String
    }

    /// « Created At » → « createdat »
    static func cle(_ s: String) -> String {
        Commandes.normaliser(s).filter { $0.isLetter || $0.isNumber }
    }

    /// Les lignes d'un export JSON Sonata (tableau d'objets, valeurs texte ou nombres).
    public static func lignes(json: Data) throws -> [[String: String]] {
        let o = try JSONSerialization.jsonObject(with: json)
        let tableau: [Any]
        if let t = o as? [Any] { tableau = t }
        else if let d = o as? [String: Any], let t = (d["data"] ?? d["items"] ?? d["rows"]) as? [Any] { tableau = t }
        else { return [] }
        return tableau.compactMap { $0 as? [String: Any] }.map { d in
            var r: [String: String] = [:]
            for (k, v) in d {
                switch v {
                case let s as String: r[cle(k)] = s
                case let n as NSNumber: r[cle(k)] = n.stringValue
                case let x as [String: Any]:
                    // objet imbriqué (client) : on garde ses champs utiles
                    for (k2, v2) in x { if let s = v2 as? String { r[cle(k) + cle(k2)] = s } }
                default: break
                }
            }
            return r
        }
    }

    /// Les champs trouvés, pour le bouton « Tester » des réglages (savoir ce que l'admin exporte vraiment).
    public static func champs(_ lignes: [[String: String]]) -> [String] {
        Array(Set(lignes.flatMap(\.keys))).sorted()
    }

    private static func premier(_ l: [String: String], _ cles: [String]) -> String {
        for c in cles { if let v = l[c], !v.trimmingCharacters(in: .whitespaces).isEmpty { return v.trimmingCharacters(in: .whitespaces) } }
        return ""
    }

    private static func contenant(_ l: [String: String], _ morceaux: [String]) -> String {
        for (k, v) in l.sorted(by: { $0.key < $1.key }) where morceaux.contains(where: { k.contains($0) }) {
            let t = v.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty { return t }
        }
        return ""
    }

    /// « 130 », « 130.50 », « 130,50 € », « 1 240,00 »
    public static func montant(_ s: String) -> Double {
        var t = s.replacingOccurrences(of: "€", with: "").replacingOccurrences(of: "\u{a0}", with: "")
            .replacingOccurrences(of: " ", with: "").trimmingCharacters(in: .whitespaces)
        if t.contains(",") { t = t.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".") }
        return Double(t) ?? 0
    }

    public static func date(_ s: String) -> Date? {
        let t = s.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return nil }
        let iso = ISO8601DateFormatter()
        if let d = iso.date(from: t) { return d }
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.timeZone = .current
        for format in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ssZZZZZ", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm",
                       "dd/MM/yyyy HH:mm:ss", "dd/MM/yyyy HH:mm", "dd/MM/yyyy à HH:mm", "d MMMM yyyy HH:mm", "d MMM yyyy HH:mm",
                       "yyyy-MM-dd", "dd/MM/yyyy"] {
            f.dateFormat = format
            if let d = f.date(from: t) { return d }
        }
        // Export Sonata : dates au format RFC 2822 par défaut (« Sun, 29 Nov 2026 17:42:00 +0100 »), en anglais.
        f.locale = Locale(identifier: "en_US_POSIX")
        for format in ["EEE, dd MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm:ss Z", "dd MMM yyyy HH:mm:ss Z", "MMM d, yyyy HH:mm",
                       "MMM d, yyyy, h:mm a", "MMM d, yyyy"] {
            f.dateFormat = format
            if let d = f.date(from: t) { return d }
        }
        return nil
    }

    public static func commande(_ l: [String: String]) -> CommandeAdmin? {
        let numero = premier(l, ["id", "numero", "number", "reference"])
        guard !numero.isEmpty else { return nil }
        let brut = premier(l, ["totaldiscountedprice", "totalremise", "totalprice", "total", "montant", "prix", "price"])
        var client = premier(l, ["user", "client", "orderuser", "customer", "username", "usernom", "username", "nom", "name"])
        if client.isEmpty {
            client = [premier(l, ["userlastname", "usernom", "lastname"]), premier(l, ["userfirstname", "userprenom", "firstname", "prenom"])]
                .filter { !$0.isEmpty }.joined(separator: " ")
        }
        var mail = contenant(l, ["mail"])
        if mail.isEmpty, client.contains("@") { mail = client; client = "" }
        // date : colonne connue, sinon la première colonne qui ressemble à une date (les noms changent selon l'admin)
        var quand = date(premier(l, ["createdat", "date", "datedecreation", "datecreation", "creele", "created", "updatedat"]))
        if quand == nil {
            for (k, v) in l.sorted(by: { $0.key < $1.key }) where k.contains("date") || k.hasSuffix("at") || k.contains("cree") {
                if let d = date(v) { quand = d; break }
            }
        }
        return CommandeAdmin(numero: numero,
                             date: quand,
                             client: client, mail: mail.lowercased(),
                             telephone: contenant(l, ["phone", "telephone", "tel", "mobile"]),
                             montant: montant(brut), commentaire: premier(l, ["comment", "commentaire", "note"]),
                             statut: premier(l, ["status", "statut", "orderstatus"]),
                             paiement: premier(l, ["payment", "paiement", "paymenttype", "moyen"]))
    }

    /// Statut lu dans l'export (« 2 » ou « Commande payée ») → code.
    public static func codeStatut(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespaces)
        if statuts.contains(where: { $0.code == t }) { return t }
        let n = Commandes.normaliser(t)
        return statuts.first { Commandes.normaliser($0.libelle) == n }?.code ?? ""
    }

    public static func paiement(_ s: String) -> VenteNoire.Paiement? {
        let t = s.trimmingCharacters(in: .whitespaces)
        if let p = paiements.first(where: { $0.code == t }) { return p.paiement }
        let n = Commandes.normaliser(t)
        if n.isEmpty || n == "aucun" { return nil }
        if n == "cb" || n.contains("carte") { return .cb }
        if n == "es" || n.contains("esp") { return .es }
        if n.contains("orga") { return .orga }
        if n.contains("cheq") { return .cheque }
        if n.contains("vir") { return .virement }
        return nil
    }

    /// Assemble les exports : `parStatut` (code → lignes de l'export filtré sur ce statut), `parPaiement` (pareil
    /// pour les moyens de paiement), `tout` (export sans filtre, s'il a été pris). Garde les commandes depuis `depuis`.
    /// Un client « Nom Prénom » est découpé d'après le listing plus tard (`StatsNoires.rattacher`).
    public static func ventes(parStatut: [String: [[String: String]]], parPaiement: [String: [[String: String]]],
                              tout: [[String: String]] = [], depuis: Date, concours: String, nomConcours: String,
                              remorque: String) -> [VenteNoire] {
        var commandes: [String: CommandeAdmin] = [:]
        var statut: [String: String] = [:]
        var paye: [String: VenteNoire.Paiement] = [:]
        for l in tout { if let c = commande(l) { commandes[c.numero] = c } }
        for (code, ls) in parStatut {
            for l in ls { if let c = commande(l) { commandes[c.numero] = commandes[c.numero] ?? c; statut[c.numero] = code } }
        }
        for (code, ls) in parPaiement {
            guard let p = paiements.first(where: { $0.code == code })?.paiement else { continue }
            for l in ls { if let c = commande(l) { commandes[c.numero] = commandes[c.numero] ?? c; paye[c.numero] = p } }
        }
        return commandes.values.compactMap { c -> VenteNoire? in
            // sans date lisible : gardée seulement quand on reprend TOUT l'historique (rangée dans « Commandes sans date »)
            guard let d = c.date ?? (depuis == .distantPast ? Date.distantPast : nil), d >= depuis else { return nil }
            let code = statut[c.numero] ?? codeStatut(c.statut)
            var p = paye[c.numero] ?? paiement(c.paiement) ?? .aucun
            if code == "5" { p = .orga }
            let estPaye = statutPaye(code) || (p != .aucun && code != "4" && code != "1" && code != "3")
            return VenteNoire(id: "admin-\(remorque)-\(c.numero)", source: .admin, concours: concours, nomConcours: nomConcours,
                              remorque: remorque, date: d, nom: c.client, prenom: "", mail: c.mail, telephone: c.telephone,
                              quoi: "Commande admin n° \(c.numero)", montant: c.montant, paiement: p,
                              paye: estPaye && p != .orga, annulee: code == "4", numeroAdmin: c.numero,
                              payeVia: estPaye ? "admin" : "", statut: libelle(statut: code))
        }
        .sorted { $0.date > $1.date }
    }

    /// Jeton anti-rejeu du formulaire de connexion (`<input name="_csrf_token" value="…">`).
    public static func jetonConnexion(html: String) -> String? {
        for motif in [#"name="_csrf_token"[^>]*value="([^"]+)""#, #"value="([^"]+)"[^>]*name="_csrf_token""#] {
            if let r = html.range(of: motif, options: .regularExpression) {
                let bout = String(html[r])
                if let v = bout.range(of: #"value="([^"]+)""#, options: .regularExpression) {
                    return String(bout[v].dropFirst(7).dropLast())
                }
            }
        }
        return nil
    }
}

// MARK: - Reprise de l'historique (HUGO 02/12/2026 : « importer un historique »)

/// Rattache une date (commande ancienne, ligne de journal) à un concours : celui du listing dont les dates
/// l'encadrent (un jour de marge de chaque côté), sinon le week-end de cette date (« Week-end du 21/11/2026 »).
public enum HistoriqueNoir {
    public struct Cible: Sendable, Equatable, Hashable {
        public var concours: String
        public var nom: String
        /// Vrai : trouvé dans un listing ; faux : rangé par week-end.
        public var listing: Bool
    }

    public static func cible(_ date: Date, listings: [ListingConcours], calendrier: Calendar = .current) -> Cible {
        let jour = calendrier.startOfDay(for: date)
        var meilleur: (ListingConcours, TimeInterval)?
        for l in listings {
            guard let d = FichierEngages.dateDepuisFR(l.debut).map({ calendrier.startOfDay(for: $0) }) else { continue }
            let f = FichierEngages.dateDepuisFR(l.fin).map { calendrier.startOfDay(for: $0) } ?? d
            guard let a = calendrier.date(byAdding: .day, value: -1, to: d),
                  let b = calendrier.date(byAdding: .day, value: 1, to: f), jour >= a, jour <= b else { continue }
            let ecart = abs(jour.timeIntervalSince(d))
            if meilleur == nil || ecart < meilleur!.1 { meilleur = (l, ecart) }
        }
        if let m = meilleur { return Cible(concours: m.0.id, nom: m.0.nom, listing: true) }
        // pas de listing : le samedi de la semaine (lundi → dimanche)
        var c = calendrier
        c.firstWeekday = 2
        let debutSemaine = c.dateInterval(of: .weekOfYear, for: jour)?.start ?? jour
        let samedi = c.date(byAdding: .day, value: 5, to: debutSemaine) ?? jour
        let f = DateFormatter()
        f.calendar = calendrier
        f.dateFormat = "yyyy-MM-dd"
        let affiche = DateFormatter()
        affiche.calendar = calendrier
        affiche.dateFormat = "dd/MM/yyyy"
        return Cible(concours: "week-end-" + f.string(from: samedi), nom: "Week-end du \(affiche.string(from: samedi))", listing: false)
    }

    /// Toutes les commandes de l'admin (tout son historique), chacune rangée dans son concours.
    public static func ventes(parStatut: [String: [[String: String]]], parPaiement: [String: [[String: String]]],
                              tout: [[String: String]] = [],
                              listings: [ListingConcours], remorque: String, calendrier: Calendar = .current) -> [VenteNoire] {
        LecteurAdminStand.ventes(parStatut: parStatut, parPaiement: parPaiement, tout: tout, depuis: .distantPast, concours: "",
                                 nomConcours: "", remorque: remorque)
            .map { v in
                var n = v
                if v.date == .distantPast {
                    n.concours = "sans-date"
                    n.nomConcours = "Commandes sans date"
                    return n
                }
                let c = cible(v.date, listings: listings, calendrier: calendrier)
                n.concours = c.concours
                n.nomConcours = c.nom
                return n
            }
    }

    /// Lignes d'un ancien journal technique (« 14:03:12 · NAS · absent ») du jour `jour`.
    public static func evenements(journal texte: String, jour: Date, remorque: String, calendrier: Calendar = .current) -> [EvenementNoir] {
        texte.split(separator: "\n").compactMap { l -> EvenementNoir? in
            let morceaux = l.components(separatedBy: " · ")
            guard morceaux.count >= 3 else { return nil }
            let h = morceaux[0].split(separator: ":").compactMap { Int($0) }
            guard h.count == 3, let d = calendrier.date(bySettingHour: h[0], minute: h[1], second: h[2], of: jour) else { return nil }
            return EvenementNoir(date: d, remorque: remorque, sujet: morceaux[1], texte: morceaux.dropFirst(2).joined(separator: " · "))
        }
    }
}
