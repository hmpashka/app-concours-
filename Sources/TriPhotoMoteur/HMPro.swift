import CryptoKit
import Foundation
import TriPhotoCommun

// Groom Pix → HM Pro (pro.hmphotographie.fr), demande HUGO 03/12/2026.
//
// Groom Pix ne fait QUE remonter des informations : les commandes de pack (créées, modifiées, supprimées, sur le Mac
// ou l'iPhone), un signe de vie du stand chaque minute, et la clôture finale du concours. Pas de mail, pas de calcul :
// HM Pro range les clients et prépare lui-même le brouillon du remerciement.
//
// Contrat : deploiement/GROOMPIX.md du dépôt hm-pro.
// - `POST /api/interne/groompix/{commande|stand|cloture}`, en-têtes `Authorization: Bearer <jeton>` et
//   `Content-Type: application/json`.
// - Corps `{"v":1,"d":"<base64>"}`, `d` = `AES.GCM.seal(json, clé).combined` (nonce 12 | chiffré | tag 16).
//   La réponse a le même format.
// - Le JSON contient toujours `t` (date ISO 8601 de l'envoi réel, avec fuseau) : HM Pro refuse un message de plus
//   de 10 minutes. La date est donc posée au moment de l'envoi, jamais à la mise en file.

// MARK: - Chiffrement

public enum ChiffreHMPro {
    /// Clé de chiffrement (base64, 32 octets). nil si vide ou pas 32 octets.
    public static func cle(base64: String) -> SymmetricKey? {
        let t = base64.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let d = Data(base64Encoded: t), d.count == 32 else { return nil }
        return SymmetricKey(data: d)
    }

    /// Scelle un JSON : nonce 12 | chiffré | tag 16 (la forme `combined` de CryptoKit).
    public static func sceller(_ json: Data, cle: SymmetricKey) throws -> Data {
        guard let c = try AES.GCM.seal(json, using: cle).combined else { throw ErreurHMPro.cleInvalide }
        return c
    }

    public static func ouvrir(_ combine: Data, cle: SymmetricKey) throws -> Data {
        do {
            return try AES.GCM.open(try AES.GCM.SealedBox(combined: combine), using: cle)
        } catch {
            throw ErreurHMPro.cleDifferente
        }
    }

    /// Corps HTTP : `{"v":1,"d":"<base64>"}`.
    public static func corps(_ json: Data, cle: SymmetricKey) throws -> Data {
        let d = try sceller(json, cle: cle).base64EncodedString()
        return try JSONSerialization.data(withJSONObject: ["v": 1, "d": d] as [String: Any])
    }

    /// Ouvre un corps `{"v":1,"d":"…"}` et rend le JSON qu'il contient (dictionnaire).
    public static func ouvrirCorps(_ corps: Data, cle: SymmetricKey) throws -> [String: Any] {
        guard let o = try? JSONSerialization.jsonObject(with: corps) as? [String: Any],
              let d = o["d"] as? String, let brut = Data(base64Encoded: d) else { throw ErreurHMPro.reponseIllisible }
        let clair = try ouvrir(brut, cle: cle)
        guard let v = try? JSONSerialization.jsonObject(with: clair) as? [String: Any] else { throw ErreurHMPro.reponseIllisible }
        return v
    }
}

// MARK: - Dates

public enum DatesHMPro {
    /// « 20/11/2026 » → « 2026-11-20 ». Une date déjà au format « 2026-11-20 » est rendue telle quelle. nil sinon.
    public static func jour(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespaces)
        let p = t.split(separator: "/").map(String.init)
        if p.count == 3, let j = Int(p[0]), let m = Int(p[1]), let a = Int(p[2]),
           (1...31).contains(j), (1...12).contains(m), (1900...2999).contains(a) {
            return String(format: "%04d-%02d-%02d", a, m, j)
        }
        let q = t.split(separator: "-").map(String.init)
        if q.count == 3, q[0].count == 4, let a = Int(q[0]), let m = Int(q[1]), let j = Int(q[2]),
           (1...12).contains(m), (1...31).contains(j), (1900...2999).contains(a) {
            return String(format: "%04d-%02d-%02d", a, m, j)
        }
        return nil
    }

    /// Jour (fuseau du Mac) d'une date : « 2026-12-03 ».
    public static func jour(_ d: Date, fuseau: TimeZone = .current) -> String {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = fuseau
        let x = c.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", x.year ?? 2000, x.month ?? 1, x.day ?? 1)
    }

    /// Relit une date ISO 8601 (« 2026-12-03T08:42:15+01:00 »). nil si illisible.
    public static func iso(_ s: String?) -> Date? {
        guard let s else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    /// ISO 8601 avec fuseau : « 2026-12-03T08:42:15+01:00 ».
    public static func horodatage(_ d: Date, fuseau: TimeZone = .current) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = fuseau
        return f.string(from: d)
    }
}

// MARK: - Messages (JSON attendu par HM Pro)

public enum MessagesHMPro {
    /// Coupe un texte à la longueur que HM Pro accepte (sinon tout le message serait refusé).
    static func court(_ s: String, _ n: Int) -> String {
        String(s.trimmingCharacters(in: .whitespacesAndNewlines).prefix(n))
    }

    /// Concours d'un message : clé, nom et dates « AAAA-MM-JJ ». Sans date connue : `secours` (jour de la commande).
    public static func concours(cle: String, nom: String, debut: String, fin: String, secours: Date) -> [String: Any] {
        let d = jour(debut) ?? DatesHMPro.jour(secours)
        var f = jour(fin) ?? d
        if f < d { f = d }
        return ["concoursCle": court(cle, 80), "nomConcours": court(nom.isEmpty ? cle : nom, 160), "debut": d, "fin": f]
    }

    private static func jour(_ s: String) -> String? { DatesHMPro.jour(s) }

    /// Une commande créée, modifiée (`supprimee` faux) ou supprimée. `majLe` : date de cette version (une suppression
    /// porte la date de la suppression, pour passer devant la dernière version reçue).
    public static func commande(_ k: Commande, stand: String, listing: ListingConcours?, supprimee: Bool = false,
                                majLe: Date? = nil) -> [String: Any] {
        var m = concours(cle: k.concours, nom: listing?.nom ?? k.nomConcours, debut: listing?.debut ?? "", fin: listing?.fin ?? "",
                         secours: k.creeeLe)
        m["id"] = k.id
        m["stand"] = court(stand, 60)
        m["prenom"] = court(k.prenom, 80)
        m["nom"] = court(k.nom, 80)
        m["mail"] = court(k.mail, 160)
        m["telephone"] = court(k.telephone, 40)
        m["chevaux"] = Array(k.chevaux.map { court($0, 80) }.filter { !$0.isEmpty }.prefix(30))
        m["prix"] = (k.prix * 100).rounded() / 100
        m["reglement"] = k.reglement.rawValue
        m["statut"] = k.statut.rawValue
        m["par"] = court(k.par, 60)
        m["creeeLe"] = DatesHMPro.horodatage(k.creeeLe)
        m["majLe"] = DatesHMPro.horodatage(majLe ?? k.majLe)
        m["supprimee"] = supprimee
        return m
    }

    /// Signe de vie du stand (toutes les minutes, jamais mis en file).
    public static func stand(stand: String, concoursCle: String, nomConcours: String, version: String,
                             photosRecues: Int, enAttente: Int) -> [String: Any] {
        ["stand": court(stand, 60), "concoursCle": court(concoursCle, 80), "nomConcours": court(nomConcours, 160),
         "version": court(version, 40), "infos": ["photos reçues": photosRecues, "en attente": enAttente]]
    }

    /// Clôture finale du concours : HM Pro prépare le brouillon du remerciement (rien ne part sans HUGO).
    public static func cloture(stand: String, cle: String, nom: String, debut: String, fin: String, nomGalerie: String,
                               jour: Date = Date()) -> [String: Any] {
        var m = concours(cle: cle, nom: nom, debut: debut, fin: fin, secours: jour)
        m["stand"] = court(stand, 60)
        m["nomGalerie"] = court(nomGalerie, 160)
        return m
    }

    /// Ajoute la date d'envoi `t` et rend le JSON prêt à sceller.
    public static func dater(_ contenu: [String: Any], maintenant: Date = Date()) throws -> Data {
        var c = contenu
        c["t"] = DatesHMPro.horodatage(maintenant)
        return try JSONSerialization.data(withJSONObject: c, options: [.sortedKeys])
    }
}

// MARK: - Erreurs

public enum ErreurHMPro: LocalizedError, Equatable {
    case pasRegle
    case cleInvalide
    case cleDifferente
    case jetonRefuse
    case reponseIllisible
    /// Code HTTP et texte de HM Pro.
    case refus(Int, String)
    case reseau(String)

    public var errorDescription: String? {
        switch self {
        case .pasRegle: return "adresse, jeton et clé à remplir"
        case .cleInvalide: return "clé de chiffrement invalide (il faut le texte base64 de 32 octets, copié tel quel)"
        case .cleDifferente: return "clé différente de celle de HM Pro (recopie GROOMPIX_CLE)"
        case .jetonRefuse: return "jeton refusé par HM Pro (recopie GROOMPIX_JETON)"
        case .reponseIllisible: return "réponse illisible de HM Pro (adresse juste ?)"
        case .refus(let c, let t): return t.isEmpty ? "HM Pro a répondu \(c)" : "HM Pro : \(t)"
        case .reseau(let t): return "pas de réseau vers HM Pro (\(t))"
        }
    }

    /// Le message est refusé pour son contenu : le renvoyer ne servirait à rien (il est retiré de la file).
    public var definitif: Bool {
        if case .refus(let c, _) = self { return c == 422 || c == 413 }
        return false
    }
}

// MARK: - Client

/// Un envoi chiffré vers HM Pro. Délai court : HM Pro ne doit jamais faire attendre Groom Pix.
public struct ClientHMPro: Sendable {
    public let base: URL
    public let jeton: String
    public let cle: SymmetricKey

    /// nil si l'adresse, le jeton ou la clé manque ; `ErreurHMPro.cleInvalide` si la clé n'a pas 32 octets.
    public init(adresse: String, jeton: String, cle: String) throws {
        var a = adresse.trimmingCharacters(in: .whitespacesAndNewlines)
        let j = jeton.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !a.isEmpty, !j.isEmpty, !cle.trimmingCharacters(in: .whitespaces).isEmpty else { throw ErreurHMPro.pasRegle }
        guard let k = ChiffreHMPro.cle(base64: cle) else { throw ErreurHMPro.cleInvalide }
        if !a.lowercased().hasPrefix("http://") && !a.lowercased().hasPrefix("https://") { a = "https://" + a }
        while a.hasSuffix("/") { a.removeLast() }
        guard let u = URL(string: a) else { throw ErreurHMPro.pasRegle }
        base = u
        self.jeton = j
        self.cle = k
    }

    public static let adresseParDefaut = "https://pro.hmphotographie.fr"

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 15
        c.timeoutIntervalForResource = 30
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()

    /// La requête complète (testable sans réseau).
    public func requete(_ route: String, contenu: [String: Any], maintenant: Date = Date()) throws -> URLRequest {
        var r = URLRequest(url: base.appendingPathComponent("api/interne/groompix/\(route)"))
        r.httpMethod = "POST"
        r.setValue("Bearer \(jeton)", forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        r.httpBody = try ChiffreHMPro.corps(try MessagesHMPro.dater(contenu, maintenant: maintenant), cle: cle)
        return r
    }

    /// Envoie un message (`route` = commande, stand ou cloture) et rend la réponse ouverte.
    public func envoyer(_ route: String, contenu: [String: Any]) async throws -> [String: Any] {
        let r = try requete(route, contenu: contenu)
        let d: Data, rep: URLResponse
        do {
            (d, rep) = try await ClientHMPro.session.data(for: r)
        } catch {
            throw ErreurHMPro.reseau(error.localizedDescription)
        }
        let code = (rep as? HTTPURLResponse)?.statusCode ?? 0
        return try ClientHMPro.lireReponse(code: code, corps: d, cle: cle)
    }

    /// Réponse de HM Pro : scellée (200, 422, 500) ou en clair (401, 400, 503 : refusée avant d'ouvrir le message).
    public static func lireReponse(code: Int, corps d: Data, cle: SymmetricKey) throws -> [String: Any] {
        if code == 401 || code == 403 { throw ErreurHMPro.jetonRefuse }
        let clair = try? JSONSerialization.jsonObject(with: d) as? [String: Any]
        if let e = clair?["erreur"] as? String {
            if e.contains("clé différente") { throw ErreurHMPro.cleDifferente }
            throw ErreurHMPro.refus(code, e)
        }
        let v: [String: Any]
        do {
            v = try ChiffreHMPro.ouvrirCorps(d, cle: cle)
        } catch {
            if (200..<300).contains(code) { throw error }
            throw ErreurHMPro.refus(code, "")
        }
        guard (200..<300).contains(code) else {
            let details = (v["details"] as? [String])?.joined(separator: " ; ") ?? ""
            let e = (v["erreur"] as? String) ?? ""
            throw ErreurHMPro.refus(code, [e, details].filter { !$0.isEmpty }.joined(separator: " : "))
        }
        return v
    }
}

// MARK: - File d'attente sur disque

/// Un message en attente : sa route, sa clé de dédoublonnage (« commande-<id> », « cloture-<concours> ») et son
/// contenu sans date (la date `t` est posée à l'envoi réel).
public struct MessageHMPro: Codable, Equatable, Sendable {
    public var route: String
    public var cle: String
    public var concoursCle: String
    public var contenu: Data
    public var ajouteLe: Date

    public init(route: String, cle: String, concoursCle: String, contenu: [String: Any], ajouteLe: Date = Date()) throws {
        self.route = route
        self.cle = cle
        self.concoursCle = concoursCle
        self.contenu = try JSONSerialization.data(withJSONObject: contenu, options: [.sortedKeys])
        self.ajouteLe = ajouteLe
    }

    public var dictionnaire: [String: Any] { (try? JSONSerialization.jsonObject(with: contenu) as? [String: Any]) ?? [:] }
}

/// File d'attente des messages pour HM Pro, dans un fichier du Mac (Application Support, jamais iCloud).
/// Sans internet au stand, tout attend ici et part dans l'ordre au retour du réseau. Pour une même commande, seule
/// la dernière version est gardée (elle prend la place de la fin de file). Sûre entre fils.
public final class FileHMPro: @unchecked Sendable {
    public let fichier: URL
    private let verrou = NSLock()
    private var messages: [MessageHMPro]
    /// Échecs de suite (pour espacer les essais) et prochain essai permis.
    private var echecs = 0
    private var prochainEssai = Date.distantPast

    public init(fichier: URL) {
        self.fichier = fichier
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        messages = (try? dec.decode([MessageHMPro].self, from: Data(contentsOf: fichier))) ?? []
    }

    /// Délai avant le prochain essai après `n` échecs de suite : 30 s, 1 min, 2 min, 4 min, 8 min, puis 10 min.
    public static func delai(echecs n: Int) -> TimeInterval {
        guard n > 0 else { return 0 }
        return min(600, 30 * pow(2, Double(min(n, 10) - 1)))
    }

    public var nombre: Int { verrou.lock(); defer { verrou.unlock() }; return messages.count }
    public var tous: [MessageHMPro] { verrou.lock(); defer { verrou.unlock() }; return messages }

    public func enAttente(concours: String, route: String? = nil) -> Int {
        verrou.lock(); defer { verrou.unlock() }
        return messages.filter { $0.concoursCle == concours && (route == nil || $0.route == route) }.count
    }

    public func contient(cle: String) -> Bool {
        verrou.lock(); defer { verrou.unlock() }
        return messages.contains { $0.cle == cle }
    }

    /// Ajoute un message ; un message de même clé déjà en attente est remplacé (seule la dernière version compte).
    public func ajouter(_ m: MessageHMPro) {
        verrou.lock()
        messages.removeAll { $0.cle == m.cle }
        messages.append(m)
        // un nouveau message n'attend pas la fin d'une longue pause : on retente bientôt
        if echecs > 0 { prochainEssai = min(prochainEssai, Date().addingTimeInterval(30)) }
        sauver()
        verrou.unlock()
    }

    /// Le premier message à envoyer maintenant, ou nil (file vide, ou pause après un échec).
    public func prochain(maintenant: Date = Date()) -> MessageHMPro? {
        verrou.lock(); defer { verrou.unlock() }
        guard maintenant >= prochainEssai else { return nil }
        return messages.first
    }

    /// Message parti (ou refusé pour de bon) : retiré, sauf s'il a été remplacé par une version plus récente entre-temps.
    public func retirer(_ m: MessageHMPro) {
        verrou.lock()
        if let i = messages.firstIndex(where: { $0.cle == m.cle }), messages[i] == m { messages.remove(at: i) }
        echecs = 0
        prochainEssai = .distantPast
        sauver()
        verrou.unlock()
    }

    /// Échec (réseau, HM Pro absent…) : le message reste en tête, prochain essai plus tard.
    public func echec(maintenant: Date = Date()) {
        verrou.lock()
        echecs += 1
        prochainEssai = maintenant.addingTimeInterval(FileHMPro.delai(echecs: echecs))
        verrou.unlock()
    }

    /// Réseau revenu, réglages changés, bouton « Tester » réussi : on retente tout de suite.
    public func reprendre() {
        verrou.lock()
        echecs = 0
        prochainEssai = .distantPast
        verrou.unlock()
    }

    public var prochainEssaiLe: Date? {
        verrou.lock(); defer { verrou.unlock() }
        return prochainEssai > Date() ? prochainEssai : nil
    }

    private func sauver() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        try? FileManager.default.createDirectory(at: fichier.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? enc.encode(messages).write(to: fichier, options: .atomic)
    }
}
