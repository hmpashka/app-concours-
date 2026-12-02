import Foundation
import TriPhotoCommun

/// Connexion à l'admin ACTUEL du stand (serveur local Symfony / Sonata, https://190.160.40.5/admin), pour la boîte
/// noire (HUGO 02/12/2026). Pas d'API : Groom Pix se connecte comme une personne avec le compte « groompix »
/// (mot de passe tapé par HUGO, gardé dans le trousseau « admin-stand »), puis prend l'export JSON des commandes.
/// LECTURE SEULE : rien n'est changé dans l'admin.
///
/// Le serveur a un certificat fait maison : il est accepté pour CETTE adresse seulement.
final class ClientAdminStand: NSObject, URLSessionDelegate, @unchecked Sendable {
    let base: URL
    private let identifiant: String
    private let motDePasse: String
    private var session: URLSession!
    private var connecte = false

    enum Erreur: LocalizedError {
        case injoignable(String), refuse, page(Int)
        var errorDescription: String? {
            switch self {
            case .injoignable(let t): return "admin injoignable (\(t)) : ce Mac est-il branché sur le réseau du stand ?"
            case .refuse: return "identifiant ou mot de passe refusé par l'admin"
            case .page(let c): return "réponse \(c) de l'admin"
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

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           challenge.protectionSpace.host == base.host, let t = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: t))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }

    private func obtenir(_ chemin: String, requete: [URLQueryItem] = []) async throws -> (Data, HTTPURLResponse) {
        var c = URLComponents(url: base.appendingPathComponent(chemin), resolvingAgainstBaseURL: false)!
        if !requete.isEmpty { c.queryItems = requete }
        do {
            let (d, r) = try await session.data(from: c.url!)
            return (d, r as! HTTPURLResponse)
        } catch {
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
        do { (_, reponse) = try await session.data(for: r) } catch { throw Erreur.injoignable(error.localizedDescription) }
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
}
