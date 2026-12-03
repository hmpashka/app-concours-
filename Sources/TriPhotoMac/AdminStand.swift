import CryptoKit
import Foundation
import Security
import TriPhotoCommun

/// Connexion à l'admin ACTUEL du stand (serveur local Symfony / Sonata, https://190.160.40.5/admin), pour la boîte
/// noire (HUGO 02/12/2026). Pas d'API : Groom Pix se connecte comme une personne avec le compte « groompix »
/// (mot de passe tapé par HUGO, gardé dans le trousseau « admin-stand »), puis prend l'export JSON des commandes.
/// Lecture pour la boîte noire. Une seule écriture (HUGO 03/12/2026) : marquer « Payée » (CB ou ES) une commande
/// « Nouvelle » ou « En attente de paiement » encaissée sur l'iPad Comptoir (`encaisser`). Rien d'autre n'est changé.
///
/// Le serveur a un certificat fait maison : il est accepté pour CETTE adresse seulement.
final class ClientAdminStand: NSObject, URLSessionDelegate, @unchecked Sendable {
    let base: URL
    private let identifiant: String
    private let motDePasse: String
    private var session: URLSession!
    private var connecte = false

    enum Erreur: LocalizedError {
        case injoignable(String), refuse, page(Int), certificat, formulaire(String)
        var errorDescription: String? {
            switch self {
            case .injoignable(let t): return "admin injoignable (\(t)) : ce Mac est-il branché sur le réseau du stand ?"
            case .refuse: return "identifiant ou mot de passe refusé par l'admin"
            case .page(let c): return "réponse \(c) de l'admin"
            case .formulaire(let t): return t
            case .certificat: return "le certificat de l'admin a changé : connexion refusée, mot de passe pas envoyé. Si le serveur du stand a été réinstallé : Réglages 9 › « Oublier le certificat »."
            }
        }
    }

    /// « 190.160.40.5 » ou « https://190.160.40.5 » ; nil si l'adresse, l'identifiant ou le mot de passe manque.
    init?(adresse: String, identifiant: String, motDePasse: String) {
        var a = adresse.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !a.isEmpty, !identifiant.isEmpty, !motDePasse.isEmpty else { return nil }
        if !a.lowercased().hasPrefix("http") { a = "https://" + a }
        while a.hasSuffix("/") { a.removeLast() }
        if a.hasSuffix("/admin") { a.removeLast(6) }
        guard let u = URL(string: a), u.host != nil else { return nil }
        base = u
        self.identifiant = identifiant
        self.motDePasse = motDePasse
        super.init()
        let c = URLSessionConfiguration.ephemeral          // cookie de session gardé en mémoire seulement
        c.timeoutIntervalForRequest = 10
        c.waitsForConnectivity = false
        c.httpCookieAcceptPolicy = .always
        session = URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }

    deinit { session?.invalidateAndCancel() }

    /// Certificat fait maison : accepté seulement s'il est CELUI vu la première fois pour cette adresse (empreinte
    /// gardée sur ce Mac). Un autre certificat (machine qui se fait passer pour l'admin) est refusé avant d'envoyer
    /// le mot de passe. Serveur réinstallé : Réglages 9 › « Oublier le certificat ».
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let host = base.host, challenge.protectionSpace.host == host,
              let t = challenge.protectionSpace.serverTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        // certificat valide pour macOS : rien de spécial
        if SecTrustEvaluateWithError(t, nil) { completionHandler(.useCredential, URLCredential(trust: t)); return }
        guard let e = Self.empreinte(t) else { completionHandler(.cancelAuthenticationChallenge, nil); return }
        let cle = Self.cleEmpreinte(host)
        if let connue = UserDefaults.standard.string(forKey: cle) {
            if connue == e {
                completionHandler(.useCredential, URLCredential(trust: t))
            } else {
                certificatChange = true
                completionHandler(.cancelAuthenticationChallenge, nil)
            }
        } else {
            UserDefaults.standard.set(e, forKey: cle)      // première fois : on retient ce certificat
            completionHandler(.useCredential, URLCredential(trust: t))
        }
    }

    /// Vrai si le certificat présenté n'est plus celui retenu (la requête a été refusée).
    private(set) var certificatChange = false

    static func cleEmpreinte(_ host: String) -> String { "empreinte-admin-stand-" + host }

    /// Oublie le certificat retenu pour cette adresse (serveur du stand réinstallé).
    static func oublierCertificat(adresse: String) {
        var a = adresse.trimmingCharacters(in: .whitespacesAndNewlines)
        if !a.lowercased().hasPrefix("http") { a = "https://" + a }
        if let h = URL(string: a)?.host { UserDefaults.standard.removeObject(forKey: cleEmpreinte(h)) }
    }

    /// SHA-256 du certificat du serveur (le premier de la chaîne), en hexadécimal.
    static func empreinte(_ t: SecTrust) -> String? {
        guard let chaine = SecTrustCopyCertificateChain(t) as? [SecCertificate], let c = chaine.first else { return nil }
        let d = SecCertificateCopyData(c) as Data
        return SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined()
    }

    private func obtenir(_ chemin: String, requete: [URLQueryItem] = []) async throws -> (Data, HTTPURLResponse) {
        var c = URLComponents(url: base.appendingPathComponent(chemin), resolvingAgainstBaseURL: false)!
        if !requete.isEmpty { c.queryItems = requete }
        do {
            let (d, r) = try await session.data(from: c.url!)
            return (d, r as! HTTPURLResponse)
        } catch {
            if certificatChange { throw Erreur.certificat }
            throw Erreur.injoignable(error.localizedDescription)
        }
    }

    /// Connexion par le formulaire (jeton anti-rejeu lu sur la page de connexion).
    func connecter() async throws {
        let (page, _) = try await obtenir("admin/login")
        let html = String(decoding: page, as: UTF8.self)
        var champs: [(String, String)] = [("_username", identifiant), ("_password", motDePasse)]
        if let j = LecteurAdminStand.jetonConnexion(html: html) { champs.append(("_csrf_token", j)) }
        var r = URLRequest(url: base.appendingPathComponent("admin/login_check"))
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var autorises = CharacterSet.alphanumerics
        autorises.insert(charactersIn: "-._~")
        r.httpBody = champs.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: autorises) ?? "")" }
            .joined(separator: "&").data(using: .utf8)
        let reponse: URLResponse
        do { (_, reponse) = try await session.data(for: r) } catch {
            if certificatChange { throw Erreur.certificat }
            throw Erreur.injoignable(error.localizedDescription)
        }
        // refusé : Symfony renvoie vers /admin/login
        if let u = reponse.url?.path, u.hasSuffix("/login") { throw Erreur.refuse }
        connecte = true
    }

    /// Export JSON de la liste des commandes, avec un filtre (« status » → « 2 »). Reconnecte une fois si la
    /// session est tombée (page de connexion renvoyée à la place du JSON).
    func export(filtre: (String, String)? = nil) async throws -> [[String: String]] {
        if !connecte { try await connecter() }
        var q = [URLQueryItem(name: "format", value: "json")]
        if let (champ, valeur) = filtre { q.append(URLQueryItem(name: "filter[\(champ)][value]", value: valeur)) }
        for essai in 0..<2 {
            let (d, r) = try await obtenir("admin/app/order-order/export", requete: q)
            let json = (r.value(forHTTPHeaderField: "Content-Type") ?? "").contains("json") || d.first == UInt8(ascii: "[")
            if r.statusCode == 200, json { return try LecteurAdminStand.lignes(json: d) }
            if essai == 0, r.url?.path.hasSuffix("/login") == true || r.statusCode == 302 || !json {
                connecte = false
                try await connecter()
                continue
            }
            throw Erreur.page(r.statusCode)
        }
        throw Erreur.refuse
    }

    /// Toutes les commandes : l'export complet (sans filtre, « bêtement », HUGO 02/12/2026), puis par statut et par
    /// moyen de paiement pour savoir ce que l'export complet ne dit pas (voir `LecteurAdminStand`).
    func toutLire() async throws -> (tout: [[String: String]], parStatut: [String: [[String: String]]], parPaiement: [String: [[String: String]]]) {
        let tout = try await export()
        var s: [String: [[String: String]]] = [:]
        var p: [String: [[String: String]]] = [:]
        for st in LecteurAdminStand.statuts { s[st.code] = try await export(filtre: ("status", st.code)) }
        for pa in LecteurAdminStand.paiements { p[pa.code] = try await export(filtre: ("payment", pa.code)) }
        // filtre ignoré par l'admin (il renvoie alors toutes les commandes pour chaque statut) : on ne s'y fie pas
        if !tout.isEmpty, s.values.allSatisfy({ $0.count == tout.count }) { s = [:] }
        if !tout.isEmpty, p.values.allSatisfy({ $0.count == tout.count }) { p = [:] }
        return (tout, s, p)
    }

    // MARK: - Comptoir (HUGO 03/12/2026)

    /// Les commandes à encaisser : « Nouvelle » et « En attente de paiement » des `jours` derniers jours.
    /// Vide si l'admin ignore le filtre (il renverrait alors toutes les commandes).
    func aEncaisser(jours: Int = 7) async throws -> [LecteurAdminStand.CommandeAdmin] {
        let nouvelles = try await export(filtre: ("status", "1"))
        let attente = try await export(filtre: ("status", "3"))
        let annulees = try await export(filtre: ("status", "4"))
        if !nouvelles.isEmpty, nouvelles.count == attente.count, attente.count == annulees.count { return [] }
        let depuis = Date().addingTimeInterval(-Double(jours) * 24 * 3600)
        var vues = Set<String>()
        return (nouvelles + attente).compactMap(LecteurAdminStand.commande).filter { c in
            // statut lu dans la ligne s'il y est (et pas « payée »), date des derniers jours
            if !c.statut.isEmpty, !["1", "3"].contains(LecteurAdminStand.codeStatut(c.statut)) { return false }
            guard let d = c.date, d >= depuis, c.montant > 0 else { return false }
            return vues.insert(c.numero).inserted
        }
        .sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    enum Ecriture: Equatable { case ecrite, dejaPayee }

    /// Marque la commande « Payée » (CB ou ES) dans l'admin, comme si HUGO cliquait « Modifier » puis « Mettre à jour »,
    /// et relit la page pour vérifier. Ne touche qu'au statut, au moyen de paiement et ajoute une ligne au commentaire.
    func encaisser(numero: String, paiement: FormulaireAdmin.Paiement, note: String) async throws -> Ecriture {
        if !connecte { try await connecter() }
        let chemin = "admin/app/order-order/\(numero)/edit"
        var (page, r) = try await obtenir(chemin)
        if r.url?.path.hasSuffix("/login") == true {
            connecte = false
            try await connecter()
            (page, r) = try await obtenir(chemin)
        }
        guard r.statusCode == 200 else { throw Erreur.page(r.statusCode) }
        guard let f = FormulaireAdmin.lire(html: String(decoding: page, as: UTF8.self)) else {
            throw Erreur.formulaire("page « Modifier » de la commande \(numero) pas reconnue (droit de modifier les commandes ?)")
        }
        switch f.verdict {
        case .dejaPayee: return .dejaPayee
        case .interdit(let t): throw Erreur.formulaire(t)
        case .aEcrire: break
        }
        guard let cible = URL(string: f.action, relativeTo: base.appendingPathComponent(chemin)) else {
            throw Erreur.formulaire("adresse d'envoi illisible")
        }
        var req = URLRequest(url: cible.absoluteURL)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = FormulaireAdmin.corps(f.payee(paiement, note: note))
        do { _ = try await session.data(for: req) } catch {
            if certificatChange { throw Erreur.certificat }
            throw Erreur.injoignable(error.localizedDescription)
        }
        // vérification : on relit la commande
        let (apres, r2) = try await obtenir(chemin)
        guard r2.statusCode == 200, let f2 = FormulaireAdmin.lire(html: String(decoding: apres, as: UTF8.self)) else {
            throw Erreur.formulaire("vérification impossible après l'envoi")
        }
        guard f2.valeur("status") == "2", f2.valeur("payment") == paiement.rawValue else {
            throw Erreur.formulaire("l'admin n'a pas pris la modification (statut \(f2.valeur("status") ?? "?"))")
        }
        return .ecrite
    }
}
