import Foundation

/// Plusieurs concours au même endroit le même jour (Hunter + Club, Club + Amateur…) : un fichier par concours,
/// tous réunis en un seul pour l'app.
///
/// Règle de HUGO (02/12/2026) : l'Amateur garde ses numéros ; le 2e fichier prend +100 sur le numéro d'épreuve,
/// le 3e +200, le 4e +300… Ainsi un code #épreuve_dossard ne désigne jamais deux couples. HM Timing, lui, envoie les
/// numéros d'origine : `TraducteurEpreuves` les remet à la bonne épreuve (voir plus bas).
public enum ReunionConcours {
    /// Décalage du fichier à cette place (0 pour le premier).
    public static func decalage(place: Int) -> Int { max(0, place) * 100 }

    /// « 5 » + 100 → « 105 », « 5A » + 200 → « 205A ». Un numéro sans chiffres devant reçoit le rang devant (« A » → « 1A »).
    public static func decaler(_ numero: String, de d: Int) -> String {
        guard d != 0 else { return numero }
        let t = numero.trimmingCharacters(in: .whitespaces)
        let chiffres = t.prefix(while: \.isNumber)
        guard let n = Int(chiffres) else { return String(d / 100) + t }
        return String(n + d) + t.dropFirst(chiffres.count)
    }

    /// Le concours est-il un Amateur ? Il passe alors en premier (il garde ses numéros).
    public static func estAmateur(_ c: Concours) -> Bool {
        if c.nom.lowercased().contains("amateur") { return true }
        let n = c.epreuves.filter { $0.nom.lowercased().contains("amateur") }.count
        return !c.epreuves.isEmpty && n * 2 >= c.epreuves.count
    }

    /// Nom court du concours pour l'écran (« Club », « Amateur », « Hunter »…), d'après ses épreuves sinon son nom.
    public static func genre(_ c: Concours) -> String {
        let mots = ["Amateur", "Club", "Hunter", "Poney", "Pro", "Dressage", "CCE", "Jeunes chevaux"]
        var compte: [String: Int] = [:]
        for e in c.epreuves {
            let n = e.nom.lowercased()
            if let m = mots.first(where: { n.contains($0.lowercased()) }) { compte[m, default: 0] += 1 }
        }
        if let m = compte.max(by: { $0.value < $1.value })?.key { return m }
        return c.nom.isEmpty ? "Concours" : c.nom
    }

    /// Les concours réunis, dans l'ordre des fichiers. Un seul : rendu tel quel.
    public static func reunir(_ liste: [Concours]) -> Concours? {
        guard let premier = liste.first else { return nil }
        if liste.count == 1 { return premier }
        var epreuves: [Epreuve] = []
        for (i, c) in liste.enumerated() {
            let d = decalage(place: i)
            let g = genre(c)
            for var e in c.epreuves {
                if d != 0 {
                    e.numeroFFE = e.numeroOrigine
                    e.numero = decaler(e.numeroOrigine, de: d)
                }
                e.nomConcours = g
                epreuves.append(e)
            }
        }
        let noms = liste.map(\.nom).filter { !$0.isEmpty }
        return Concours(numero: premier.numero, nom: noms.first ?? premier.nom, format: premier.format, epreuves: epreuves)
    }

    /// Même règle pour les épreuves du fichier d'attribution (début et fin du concours).
    public static func reunir(engages liste: [[EpreuveEngages]]) -> [EpreuveEngages] {
        var r: [EpreuveEngages] = []
        for (i, eps) in liste.enumerated() {
            let d = decalage(place: i)
            for var e in eps {
                e.numero = decaler(e.numero, de: d)
                for j in e.engages.indices { e.engages[j].epreuve = decaler(e.engages[j].epreuve, de: d) }
                r.append(e)
            }
        }
        return r
    }
}

/// Remet les passages de HM Timing (numéros d'origine : « 1 ») sur l'épreuve renumérotée de l'app (« 101 »).
///
/// Quand deux concours ont la même épreuve « 1 », le bon est celui où le couple est engagé : le dossard, puis le nom
/// du cheval et du cavalier départagent. Un couple inconnu (engagé terrain) reste sur l'épreuve choisie juste avant
/// sur la même piste ; à défaut, sur le premier fichier.
public struct TraducteurEpreuves: Sendable {
    struct Candidat: Sendable {
        var numero: String
        var dossards: Set<String>
        var chevaux: [String: String]     // dossard → cheval (en minuscules, sans espaces en trop)
        var cavaliers: [String: String]
    }
    /// Numéro d'origine (clé) → épreuves possibles, dans l'ordre des fichiers.
    let candidats: [String: [Candidat]]

    /// nil quand aucune épreuve n'a été renumérotée (un seul fichier) : rien à traduire.
    public init?(concours: Concours?) {
        guard let c = concours, c.epreuves.contains(where: { $0.numeroFFE != nil }) else { return nil }
        var m: [String: [Candidat]] = [:]
        func simple(_ t: String) -> String { Engage.nettoyer(t).lowercased() }
        for e in c.epreuves {
            var ch: [String: String] = [:], cav: [String: String] = [:]
            for g in e.engages {
                let d = CodePassage.cle(g.dossard)
                ch[d] = simple(g.cheval)
                cav[d] = simple(g.cavalier)
            }
            m[CodePassage.cle(e.numeroOrigine), default: []].append(
                Candidat(numero: e.numero, dossards: Set(ch.keys), chevaux: ch, cavaliers: cav))
        }
        candidats = m
    }

    /// Les passages, épreuve remise au numéro de l'app. L'ordre et tout le reste sont gardés.
    public func traduire(_ passages: [Passage]) -> [Passage] {
        var dernier: [String: String] = [:]        // « piste|numéro d'origine » → numéro choisi
        func simple(_ t: String) -> String { Engage.nettoyer(t).lowercased() }
        var r = passages
        for i in r.indices.sorted(by: { r[$0].debut < r[$1].debut }) {
            let p = r[i]
            let brut = CodePassage.cle(p.epreuve)
            guard let liste = candidats[brut], !liste.isEmpty else { continue }   // déjà au numéro de l'app (capture H&C)
            let cle = p.source + "|" + brut
            let choisi: String
            if liste.count == 1 {
                choisi = liste[0].numero
            } else {
                let d = CodePassage.cle(p.dossard)
                let cheval = simple(p.cheval), cavalier = simple(p.cavalier)
                func note(_ c: Candidat) -> Int {
                    guard c.dossards.contains(d) else { return 0 }
                    var n = 2
                    if !cheval.isEmpty, c.chevaux[d] == cheval { n += 3 }
                    if !cavalier.isEmpty, let cv = c.cavaliers[d], !cv.isEmpty,
                       Set(cv.split(separator: " ")) == Set(cavalier.split(separator: " ")) { n += 1 }
                    return n
                }
                let notes = liste.map { (c: $0, n: note($0)) }
                let meilleure = notes.map(\.n).max() ?? 0
                let premiers = notes.filter { $0.n == meilleure }.map(\.c.numero)
                if premiers.count == 1 && meilleure > 0 {
                    choisi = premiers[0]
                } else if let avant = dernier[cle], premiers.contains(avant) || meilleure == 0 {
                    choisi = avant
                } else {
                    choisi = premiers.first ?? liste[0].numero
                }
            }
            dernier[cle] = choisi
            r[i].epreuve = choisi
        }
        return r
    }
}
