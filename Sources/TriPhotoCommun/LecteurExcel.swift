import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// L'Excel des engagés que HUGO fait à la main quand il n'y a pas de fichier XML (FFE), en .xlsx (ou enregistré en .csv).
///
/// Deux formes sont reconnues toutes seules :
/// - avec une ligne de titres n'importe où dans les premières lignes (« Épreuve », « Dossard », « Cavalier » ou
///   « Nom » + « Prénom », « Cheval », et si on veut « Nom de l'épreuve », « Date », « Heure », « Piste ») ;
/// - sans titres, dans l'ordre du fichier d'attribution (comme « 26-11-24_LAMOTTE INDOOR.csv ») :
///   n° épreuve ; nom de l'épreuve ; date ; dossard ; NOM ; Prénom ; … ; club (10e) ; cheval (11e).
/// Les lignes 80 (divers), 00 (inconnu) et 99 (remise des prix) sont ignorées : l'app les remet elle-même.
public enum LecteurExcel {
    public enum Erreur: Error, LocalizedError {
        case illisible(String)
        case vide
        case ancienExcel

        public var errorDescription: String? {
            switch self {
            case .illisible(let d): return "Excel illisible : \(d)"
            case .vide: return "Aucun engagé trouvé dans cet Excel (il faut au moins le n° d'épreuve et le dossard)."
            case .ancienExcel: return "Ancien format Excel (.xls) : enregistre-le en .xlsx (Fichier › Enregistrer sous…)."
            }
        }
    }

    public static func estExcel(_ url: URL) -> Bool { ["xlsx", "xls", "csv"].contains(url.pathExtension.lowercased()) }

    /// Une ligne d'engagé lue dans l'Excel.
    struct Ligne {
        var epreuve = "", nomEpreuve = "", date = "", heure = "", piste = ""
        var dossard = "", nom = "", prenom = "", cavalier = "", cheval = "", club = ""
    }

    // MARK: - Lecture

    public static func lire(fichier url: URL) throws -> Concours {
        let lignes = try lignes(url)
        var epreuves: [Epreuve] = []
        for l in lignes {
            let cavalier = l.cavalier.isEmpty ? [l.prenom, l.nom].filter { !$0.isEmpty }.joined(separator: " ") : l.cavalier
            let i: Int
            if let j = epreuves.firstIndex(where: { CodePassage.cle($0.numero) == CodePassage.cle(l.epreuve) }) {
                i = j
            } else {
                epreuves.append(Epreuve(numero: l.epreuve, nom: l.nomEpreuve, date: l.date, heure: LecteurFFE.heure(l.heure),
                                        piste: l.piste))
                i = epreuves.count - 1
            }
            if epreuves[i].nom.isEmpty { epreuves[i].nom = l.nomEpreuve }
            guard !l.dossard.isEmpty else { continue }
            epreuves[i].engages.append(Engage(dossard: l.dossard, cavalier: cavalier, cheval: l.cheval))
        }
        guard !epreuves.isEmpty else { throw Erreur.vide }
        let nom = (url.deletingPathExtension().lastPathComponent)
        return Concours(numero: "", nom: nom, format: .excel, epreuves: epreuves)
    }

    /// Les mêmes engagés, pour les fichiers d'attribution (début et fin du concours).
    public static func lireEngages(fichier url: URL) throws -> [EpreuveEngages] {
        var r: [EpreuveEngages] = []
        for l in try lignes(url) {
            let date = l.date.contains("-") ? FichierEngages.dateFR(l.date) : l.date
            var nomEp = FichierEngages.nettoyer(l.nomEpreuve.replacingOccurrences(of: " - ", with: " "))
            let j = l.date.contains("-") ? FichierEngages.jour(l.date) : ""
            if !j.isEmpty && !nomEp.hasSuffix(" " + j) { nomEp += " " + j }
            let i: Int
            if let k = r.firstIndex(where: { CodePassage.cle($0.numero) == CodePassage.cle(l.epreuve) }) {
                i = k
            } else {
                r.append(EpreuveEngages(numero: l.epreuve, nom: nomEp, date: date, engages: []))
                i = r.count - 1
            }
            guard !l.dossard.isEmpty else { continue }
            var nom = l.nom, prenom = l.prenom
            if nom.isEmpty && prenom.isEmpty && !l.cavalier.isEmpty {
                let c = EngageTerrain.couper(l.cavalier)
                nom = c.nom; prenom = c.prenom
            }
            r[i].engages.append(LigneEngage(epreuve: l.epreuve, nomEpreuve: r[i].nom, date: r[i].date, dossard: l.dossard,
                                            nom: nom.uppercased(), prenom: FichierEngages.prenomPropre(prenom),
                                            role: "Cavalier", club: l.club, cheval: l.cheval,
                                            titulaire: "Cheval / Poney Titulaire"))
        }
        guard !r.isEmpty else { throw Erreur.vide }
        return r
    }

    static func lignes(_ url: URL) throws -> [Ligne] {
        let ext = url.pathExtension.lowercased()
        if ext == "xls" { throw Erreur.ancienExcel }
        let tableau: [[String]]
        if ext == "csv" {
            let data = try Data(contentsOf: url)
            let texte = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
            tableau = lireCSV(texte)
        } else {
            tableau = try lireXLSX(url)
        }
        return analyser(tableau)
    }

    // MARK: - Colonnes

    static func simple(_ t: String) -> String {
        t.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
            .replacingOccurrences(of: "°", with: "").replacingOccurrences(of: "'", with: " ")
            .replacingOccurrences(of: "’", with: " ").replacingOccurrences(of: ".", with: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    enum Colonne: CaseIterable { case epreuve, nomEpreuve, date, heure, piste, dossard, nom, prenom, cavalier, cheval, club }

    /// Le rôle d'une colonne d'après son titre, nil si inconnu.
    static func colonne(_ titre: String) -> Colonne? {
        let t = simple(titre)
        if t.isEmpty { return nil }
        if t.contains("dossard") || t == "dos" { return .dossard }
        if t.contains("cheval") || t.contains("equide") || t.contains("poney") || t == "monture" { return .cheval }
        if t.contains("prenom") { return .prenom }
        if t.contains("cavalier") || t.contains("concurrent") { return t.contains("nom") ? .nom : .cavalier }
        if t.contains("club") || t.contains("proprietaire") { return .club }
        if t.contains("piste") || t.contains("carriere") { return .piste }
        if t.contains("heure") || t.contains("horaire") { return .heure }
        if t == "date" || t.hasPrefix("date ") || t == "jour" { return .date }
        if t.contains("epreuve") || t == "ep" || t == "n" || t == "num" || t == "no" {
            let estNom = t.contains("nom") || t.contains("libelle") || t.contains("intitule") || t.contains("categorie")
            return estNom ? .nomEpreuve : .epreuve
        }
        if t.contains("libelle") || t.contains("intitule") || t.contains("categorie") { return .nomEpreuve }
        if t == "nom" { return .nom }
        return nil
    }

    static func analyser(_ tableau: [[String]]) -> [Ligne] {
        // Ligne de titres : dans les 15 premières lignes, celle qui donne au moins le dossard et l'épreuve.
        var titres: [Colonne: Int]?
        var debut = 0
        for (i, rangee) in tableau.prefix(15).enumerated() {
            var m: [Colonne: Int] = [:]
            for (j, v) in rangee.enumerated() {
                guard var c = colonne(v) else { continue }
                // deux colonnes « épreuve » : la 2e est le nom (« Épreuve » | « Épreuve » libellé)
                if c == .epreuve, m[.epreuve] != nil { c = .nomEpreuve }
                if m[c] == nil { m[c] = j }
            }
            if m[.dossard] != nil && m[.epreuve] != nil { titres = m; debut = i + 1; break }
        }
        // « Épreuve » (les noms) avant « N° » (les numéros) : on remet les numéros à leur place.
        if var m = titres, let a = m[.epreuve], let b = m[.nomEpreuve] {
            func numerique(_ j: Int) -> Int {
                tableau.dropFirst(debut).prefix(50).filter { j < $0.count && $0[j].first?.isNumber == true }.count
            }
            if numerique(a) < numerique(b) { m[.epreuve] = b; m[.nomEpreuve] = a; titres = m }
        }
        // Sans titres utilisables : deux ordres connus.
        // - « LISTING VIERGE.xlsx » de HUGO (02/12/2026) : n° épreuve ; nom ; date ; dossard ; cavalier ; club ; cheval ; coach
        //   (les titres de la ligne 8 sont ceux de l'export FFE et ne correspondent pas : on ne s'y fie pas) ;
        // - le fichier d'attribution : n° ; nom ; date ; dossard ; NOM ; Prénom ; … ; club (10e) ; cheval (11e).
        func remplie(_ j: Int) -> Int {
            tableau.dropFirst(debut).filter { $0.first?.first?.isNumber == true && j < $0.count && !$0[j].isEmpty }.count
        }
        let listing: [Colonne: Int] = [.epreuve: 0, .nomEpreuve: 1, .date: 2, .dossard: 3, .cavalier: 4, .club: 5, .cheval: 6]
        let attribution: [Colonne: Int] = [.epreuve: 0, .nomEpreuve: 1, .date: 2, .dossard: 3, .nom: 4, .prenom: 5, .club: 9, .cheval: 10]
        var positions: [Colonne: Int]
        if let t = titres, let ch = t[.cheval], remplie(ch) * 5 >= remplie(t[.dossard] ?? 0) {
            positions = t
        } else {
            if titres != nil { debut = 0 }
            positions = remplie(10) * 2 < remplie(6) ? listing : attribution
        }
        var r: [Ligne] = []
        for rangee in tableau.dropFirst(debut) {
            func v(_ c: Colonne) -> String {
                guard let j = positions[c], j < rangee.count else { return "" }
                return rangee[j].trimmingCharacters(in: .whitespacesAndNewlines)
            }
            var ep = v(.epreuve).replacingOccurrences(of: "#", with: "")
            if ep.hasSuffix(".0") { ep.removeLast(2) }
            var dos = v(.dossard)
            if dos.hasSuffix(".0") { dos.removeLast(2) }
            guard !ep.isEmpty, ep.first?.isNumber == true, ep.count <= 4 else { continue }
            let k = CodePassage.cle(ep), d = CodePassage.cle(dos)
            if k == "80" { continue }                                   // ligne « divers » du fichier d'attribution
            var l = Ligne()
            l.epreuve = ep
            l.nomEpreuve = v(.nomEpreuve)
            l.date = date(v(.date))
            l.heure = heure(v(.heure))
            l.piste = v(.piste)
            if d != "0" && d != "99" && !dos.isEmpty {
                l.dossard = dos
                l.nom = v(.nom); l.prenom = v(.prenom); l.cavalier = v(.cavalier); l.cheval = v(.cheval); l.club = v(.club)
            }
            r.append(l)
        }
        return r
    }

    /// « 06/12/2026 », « 2026-12-06 » ou un nombre Excel (jours depuis le 30/12/1899) → « 2026-12-06 » ; sinon tel quel.
    static func date(_ t: String) -> String {
        if let n = Double(t), n > 20000, n < 80000 {
            let d = Date(timeIntervalSince1970: (n - 25569) * 86400)
            let f = DateFormatter()
            f.timeZone = TimeZone(identifier: "UTC")
            f.dateFormat = "yyyy-MM-dd"
            return f.string(from: d)
        }
        let p = t.split(whereSeparator: { $0 == "/" || $0 == "." })
        if p.count == 3, let j = Int(p[0]), let m = Int(p[1]), var a = Int(p[2].prefix(4)) {
            if a < 100 { a += 2000 }
            return String(format: "%04d-%02d-%02d", a, m, j)
        }
        return String(t.prefix(10))
    }

    /// Heure Excel (fraction de jour) → « 09:15 » ; texte gardé (« 9h15 », lu ensuite par LecteurFFE.heure).
    static func heure(_ t: String) -> String {
        if let n = Double(t), n >= 0, n < 1, t.contains(".") {
            let min = Int((n * 1440).rounded())
            return String(format: "%02d:%02d", min / 60, min % 60)
        }
        return t
    }

    // MARK: - CSV

    static func lireCSV(_ texte: String) -> [[String]] {
        let lignes = texte.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        // séparateur choisi sur les 20 premières lignes (la 1re peut être un titre : « Liste des engagés: »)
        let debut = lignes.prefix(20)
        let sep: Character = debut.contains { $0.contains(";") } ? ";" : (debut.contains { $0.contains("\t") } ? "\t" : ",")
        return lignes.map { l in
            var champs: [String] = [], cur = "", guillemets = false
            for c in l {
                if c == "\"" { guillemets.toggle() } else if c == sep && !guillemets { champs.append(cur); cur = "" } else { cur.append(c) }
            }
            champs.append(cur)
            return champs
        }
    }

    // MARK: - XLSX (un .zip de fichiers XML)

    static func lireXLSX(_ url: URL) throws -> [[String]] {
        let partages = (try? extraire(url, "xl/sharedStrings.xml")).map(LecteurPartages.lire) ?? []
        let nomFeuille = (try? extraire(url, "xl/workbook.xml")).flatMap(LecteurClasseur.premiereFeuille)
        var feuille: Data?
        if let id = nomFeuille, let rels = try? extraire(url, "xl/_rels/workbook.xml.rels"),
           let cible = LecteurClasseur.cible(rels, id: id) {
            feuille = try? extraire(url, cible.hasPrefix("/") ? String(cible.dropFirst()) : "xl/" + cible)
        }
        if feuille == nil { feuille = try extraire(url, "xl/worksheets/sheet1.xml") }
        guard let f = feuille else { throw Erreur.vide }
        return LecteurFeuille.lire(f, partages: partages)
    }

    /// Un fichier du .zip, extrait par l'outil « unzip » du Mac.
    static func extraire(_ zip: URL, _ chemin: String) throws -> Data {
        #if os(macOS)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        p.arguments = ["-p", zip.path, chemin]
        let sortie = Pipe()
        p.standardOutput = sortie
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { throw Erreur.illisible(error.localizedDescription) }
        let data = sortie.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0, !data.isEmpty else { throw Erreur.illisible("\(chemin) absent") }
        return data
        #else
        throw Erreur.illisible("lecture Excel seulement sur le Mac")
        #endif
    }
}

/// xl/sharedStrings.xml : les textes de l'Excel, dans l'ordre.
private final class LecteurPartages: NSObject, XMLParserDelegate {
    var textes: [String] = []
    private var cur = "", dansT = false, dansSI = false, dansRPh = false

    static func lire(_ d: Data) -> [String] {
        let l = LecteurPartages()
        let p = XMLParser(data: d)
        p.delegate = l
        p.parse()
        return l.textes
    }

    func parser(_ parser: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        switch e {
        case "si": dansSI = true; cur = ""
        case "t": dansT = true
        case "rPh": dansRPh = true
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters s: String) { if dansSI && dansT && !dansRPh { cur += s } }

    func parser(_ parser: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
        switch e {
        case "si": textes.append(cur); dansSI = false
        case "t": dansT = false
        case "rPh": dansRPh = false
        default: break
        }
    }
}

/// xl/workbook.xml (+ ses liens) : où est la première feuille.
private final class LecteurClasseur: NSObject, XMLParserDelegate {
    var premiere: String?
    var cibles: [String: String] = [:]

    static func premiereFeuille(_ d: Data) -> String? {
        let l = LecteurClasseur()
        let p = XMLParser(data: d)
        p.delegate = l
        p.parse()
        return l.premiere
    }

    static func cible(_ d: Data, id: String) -> String? {
        let l = LecteurClasseur()
        let p = XMLParser(data: d)
        p.delegate = l
        p.parse()
        return l.cibles[id]
    }

    func parser(_ parser: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?,
                attributes a: [String: String] = [:]) {
        if e == "sheet", premiere == nil { premiere = a["r:id"] ?? a.first(where: { $0.key.hasSuffix(":id") })?.value }
        if e == "Relationship", let id = a["Id"], let t = a["Target"] { cibles[id] = t }
    }
}

/// Une feuille : les cellules rangées en lignes et colonnes (« B3 » → ligne 3, colonne 2).
private final class LecteurFeuille: NSObject, XMLParserDelegate {
    var partages: [String] = []
    var lignes: [Int: [Int: String]] = [:]
    private var ref = "", type = "", valeur = "", dansV = false, dansT = false

    static func lire(_ d: Data, partages: [String]) -> [[String]] {
        let l = LecteurFeuille()
        l.partages = partages
        let p = XMLParser(data: d)
        p.delegate = l
        p.parse()
        guard let maxL = l.lignes.keys.max() else { return [] }
        return (1...maxL).map { i in
            let c = l.lignes[i] ?? [:]
            guard let maxC = c.keys.max() else { return [] }
            return (1...maxC).map { c[$0] ?? "" }
        }
    }

    static func position(_ ref: String) -> (ligne: Int, colonne: Int)? {
        var col = 0, chiffres = ""
        for ch in ref.uppercased() {
            if let a = ch.asciiValue, a >= 65, a <= 90, chiffres.isEmpty { col = col * 26 + Int(a - 64) } else if ch.isNumber { chiffres.append(ch) }
        }
        guard col > 0, let l = Int(chiffres) else { return nil }
        return (l, col)
    }

    func parser(_ parser: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?,
                attributes a: [String: String] = [:]) {
        switch e {
        case "c": ref = a["r"] ?? ""; type = a["t"] ?? ""; valeur = ""
        case "v": dansV = true
        case "t": dansT = true
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters s: String) { if dansV || dansT { valeur += s } }

    func parser(_ parser: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
        switch e {
        case "v": dansV = false
        case "t": dansT = false
        case "c":
            var v = valeur
            if type == "s", let i = Int(v), i >= 0, i < partages.count { v = partages[i] }
            if type.isEmpty || type == "n", let n = Double(v), n == n.rounded(), abs(n) < 1e12 { v = String(Int(n)) }
            if let p = LecteurFeuille.position(ref), !v.isEmpty { lignes[p.ligne, default: [:]][p.colonne] = v }
        default: break
        }
    }
}
