import Foundation

/// Le formulaire « Modifier la commande » de l'admin du stand (Sonata), lu dans la page HTML comme le ferait le
/// navigateur, pour marquer une commande « Payée » en CB ou en espèces depuis l'iPad Comptoir (HUGO 03/12/2026).
///
/// Règle : on renvoie EXACTEMENT ce que le navigateur enverrait (tous les champs tels qu'ils sont), en ne changeant
/// que trois champs : statut, moyen de paiement et commentaire (on ajoute une ligne, on n'efface rien).
public struct FormulaireAdmin: Sendable, Equatable {
    /// Adresse d'envoi (« /admin/app/order-order/1234/edit?uniqid=s5f… »), telle qu'écrite dans la page.
    public var action: String
    /// Préfixe des champs Sonata (« s5f… »), lu dans l'adresse d'envoi.
    public var uniqid: String
    /// Les champs dans l'ordre de la page (un même nom peut revenir : cases multiples).
    public var champs: [(nom: String, valeur: String)]

    public static func == (a: FormulaireAdmin, b: FormulaireAdmin) -> Bool {
        a.action == b.action && a.uniqid == b.uniqid && a.champs.map { [$0.nom, $0.valeur] } == b.champs.map { [$0.nom, $0.valeur] }
    }

    /// Valeur d'un champ Sonata (« status » → valeur de « <uniqid>[status] »).
    public func valeur(_ champ: String) -> String? {
        champs.first { $0.nom == "\(uniqid)[\(champ)]" }?.valeur
    }

    public enum Paiement: String, Sendable {
        case cb = "1", especes = "2"
        public var texte: String { self == .cb ? "CB" : "ES" }
    }

    public enum Verdict: Equatable, Sendable {
        /// On peut l'écrire (commande « Nouvelle » ou « En attente de paiement »).
        case aEcrire
        /// Déjà payée (2, 7, 8) : rien à faire.
        case dejaPayee
        /// Annulée, ORGA ou statut inconnu : on n'y touche pas.
        case interdit(String)
    }

    public var verdict: Verdict {
        guard let s = valeur("status") else { return .interdit("champ « statut » introuvable dans la page de l'admin") }
        if LecteurAdminStand.statutPaye(s) { return .dejaPayee }
        if s == "1" || s == "3" { return .aEcrire }
        let l = LecteurAdminStand.libelle(statut: s)
        return .interdit("commande « \(l.isEmpty ? s : l) » dans l'admin : pas touchée")
    }

    /// Les champs à envoyer pour la marquer payée : statut 2, paiement 1 (CB) ou 2 (ES), une ligne ajoutée au commentaire.
    public func payee(_ p: Paiement, note: String) -> [(nom: String, valeur: String)] {
        var l = champs
        func mettre(_ champ: String, _ v: String) {
            let n = "\(uniqid)[\(champ)]"
            if let i = l.firstIndex(where: { $0.nom == n }) { l[i].valeur = v } else { l.append((n, v)) }
        }
        mettre("status", "2")
        mettre("payment", p.rawValue)
        let avant = valeur("comment") ?? ""
        mettre("comment", avant.isEmpty ? note : avant + "\n" + note)
        return l
    }

    /// Corps « application/x-www-form-urlencoded ».
    public static func corps(_ champs: [(nom: String, valeur: String)]) -> Data {
        var ok = CharacterSet.alphanumerics
        ok.insert(charactersIn: "-._~")
        return champs.map { "\(($0.nom.addingPercentEncoding(withAllowedCharacters: ok)) ?? "")=\(($0.valeur.addingPercentEncoding(withAllowedCharacters: ok)) ?? "")" }
            .joined(separator: "&").data(using: .utf8) ?? Data()
    }

    // MARK: - Lecture de la page

    /// Le formulaire de modification (celui dont l'adresse contient « uniqid= »). nil : page inattendue.
    public static func lire(html: String) -> FormulaireAdmin? {
        // le bon formulaire : celui qui porte « uniqid= » (Sonata), sinon le premier en POST
        var cherche = html.startIndex
        var trouve: (Range<String.Index>, [String: String])?
        while let r = html.range(of: "<form", options: .caseInsensitive, range: cherche..<html.endIndex) {
            guard let fin = html.range(of: ">", range: r.upperBound..<html.endIndex) else { break }
            let a = attributs(String(html[r.upperBound..<fin.lowerBound]))
            if (a["action"] ?? "").contains("uniqid=") { trouve = (r.lowerBound..<fin.upperBound, a); break }
            if trouve == nil, (a["method"] ?? "").lowercased() == "post" { trouve = (r.lowerBound..<fin.upperBound, a) }
            cherche = fin.upperBound
        }
        guard let t = trouve else { return nil }
        let (ouverture, attrs) = t
        let action = entites(attrs["action"] ?? "")
        let uniqid = URLComponents(string: action)?.queryItems?.first { $0.name == "uniqid" }?.value ?? ""
        guard !uniqid.isEmpty else { return nil }
        let finForm = html.range(of: "</form>", options: .caseInsensitive, range: ouverture.upperBound..<html.endIndex)?.lowerBound ?? html.endIndex
        let corps = String(html[ouverture.upperBound..<finForm])
        return FormulaireAdmin(action: action, uniqid: uniqid, champs: FormulaireAdmin.champs(corps))
    }

    /// Les champs que le navigateur enverrait : input (sauf boutons, fichiers ; cases cochées seulement), textarea,
    /// select (options choisies, sinon la première d'une liste simple).
    static func champs(_ corps: String) -> [(nom: String, valeur: String)] {
        var l: [(nom: String, valeur: String)] = []
        var i = corps.startIndex
        while let r = corps.range(of: "<", range: i..<corps.endIndex) {
            guard let fin = corps.range(of: ">", range: r.upperBound..<corps.endIndex) else { break }
            let balise = String(corps[r.upperBound..<fin.lowerBound])
            let nomBalise = balise.prefix { $0.isLetter }.lowercased()
            i = fin.upperBound
            switch nomBalise {
            case "input":
                let a = attributs(String(balise.dropFirst(5)))
                guard let n = a["name"], !n.isEmpty, a["disabled"] == nil else { continue }
                let type = (a["type"] ?? "text").lowercased()
                if ["submit", "button", "image", "reset", "file"].contains(type) { continue }
                if type == "checkbox" || type == "radio" {
                    if a["checked"] != nil { l.append((entites(n), entites(a["value"] ?? "on"))) }
                    continue
                }
                l.append((entites(n), entites(a["value"] ?? "")))
            case "textarea":
                let a = attributs(String(balise.dropFirst(8)))
                let finT = corps.range(of: "</textarea>", options: .caseInsensitive, range: i..<corps.endIndex)
                let texte = String(corps[i..<(finT?.lowerBound ?? corps.endIndex)])
                if let finT { i = finT.upperBound }
                guard let n = a["name"], !n.isEmpty, a["disabled"] == nil else { continue }
                var v = entites(texte)
                if v.hasPrefix("\r\n") { v.removeFirst() } else if v.hasPrefix("\n") { v.removeFirst() }  // comme le navigateur
                l.append((entites(n), v))
            case "select":
                let a = attributs(String(balise.dropFirst(6)))
                let finS = corps.range(of: "</select>", options: .caseInsensitive, range: i..<corps.endIndex)
                let options = String(corps[i..<(finS?.lowerBound ?? corps.endIndex)])
                if let finS { i = finS.upperBound }
                guard let n = a["name"], !n.isEmpty, a["disabled"] == nil else { continue }
                let o = optionsDe(options)
                let choisies = o.filter(\.choisie)
                if !choisies.isEmpty {
                    for c in choisies { l.append((entites(n), c.valeur)) }
                } else if a["multiple"] == nil, let p = o.first {
                    l.append((entites(n), p.valeur))
                }
            default: continue
            }
        }
        return l
    }

    private static func optionsDe(_ s: String) -> [(valeur: String, choisie: Bool)] {
        var l: [(valeur: String, choisie: Bool)] = []
        var i = s.startIndex
        while let r = s.range(of: "<option", options: .caseInsensitive, range: i..<s.endIndex) {
            guard let fin = s.range(of: ">", range: r.upperBound..<s.endIndex) else { break }
            let a = attributs(String(s[r.upperBound..<fin.lowerBound]))
            let finO = s.range(of: "<", range: fin.upperBound..<s.endIndex)?.lowerBound ?? s.endIndex
            let texte = String(s[fin.upperBound..<finO]).trimmingCharacters(in: .whitespacesAndNewlines)
            if a["disabled"] == nil { l.append((entites(a["value"] ?? texte), a["selected"] != nil)) }
            i = fin.upperBound
        }
        return l
    }

    /// `name="x" value='y' checked` → ["name": "x", "value": "y", "checked": ""]
    static func attributs(_ s: String) -> [String: String] {
        var d: [String: String] = [:]
        let c = Array(s)
        var i = 0
        func passerEspaces() { while i < c.count, c[i].isWhitespace || c[i] == "/" { i += 1 } }
        while i < c.count {
            passerEspaces()
            var nom = ""
            while i < c.count, !c[i].isWhitespace, c[i] != "=", c[i] != ">", c[i] != "/" { nom.append(c[i]); i += 1 }
            if nom.isEmpty { i += 1; continue }
            while i < c.count, c[i].isWhitespace { i += 1 }
            var valeur = ""
            if i < c.count, c[i] == "=" {
                i += 1
                while i < c.count, c[i].isWhitespace { i += 1 }
                if i < c.count, c[i] == "\"" || c[i] == "'" {
                    let q = c[i]; i += 1
                    while i < c.count, c[i] != q { valeur.append(c[i]); i += 1 }
                    i += 1
                } else {
                    while i < c.count, !c[i].isWhitespace, c[i] != ">" { valeur.append(c[i]); i += 1 }
                }
            }
            let k = nom.lowercased()
            if d[k] == nil { d[k] = valeur }
        }
        return d
    }

    /// &amp; &lt; &gt; &quot; &#39; &#233; &#xE9; &nbsp;
    static func entites(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var r = ""
        var i = s.startIndex
        while i < s.endIndex {
            if s[i] == "&", let fin = s[i...].firstIndex(of: ";"), s.distance(from: i, to: fin) <= 10 {
                let code = String(s[s.index(after: i)..<fin])
                var rempl: String?
                switch code {
                case "amp": rempl = "&"
                case "lt": rempl = "<"
                case "gt": rempl = ">"
                case "quot": rempl = "\""
                case "apos": rempl = "'"
                case "nbsp": rempl = "\u{a0}"
                default:
                    if code.hasPrefix("#x") || code.hasPrefix("#X"), let n = UInt32(code.dropFirst(2), radix: 16), let u = Unicode.Scalar(n) { rempl = String(u) }
                    else if code.hasPrefix("#"), let n = UInt32(code.dropFirst()), let u = Unicode.Scalar(n) { rempl = String(u) }
                }
                if let rempl { r += rempl; i = s.index(after: fin); continue }
            }
            r.append(s[i])
            i = s.index(after: i)
        }
        return r
    }
}
