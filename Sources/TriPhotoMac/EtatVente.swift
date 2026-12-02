import Foundation
import TriPhotoCommun
import TriPhotoMoteur

/// Serveur de vente du stand (STANDPHOTO, dépôt hmpashka/STAND-PHOTO) : les packs pris dans Groom Pix
/// (Mac ou iPhone Piste) y sont envoyés. On les encaisse au comptoir avec l'appli Comptoir et le lecteur
/// Zettle (montant exact, lien automatique), ou en espèces. Toutes les 30 s, Groom Pix envoie les commandes
/// nouvelles ou changées, puis relit leur état (payée, envoyée) et prévient quand un pack est payé.
///
/// Contrat : STAND-PHOTO/docs/contrat-groompix.md › Commandes de packs. Jeton : celui d'un poste créé dans
/// l'admin du serveur (Postes, bouton 🔑), gardé dans le trousseau du Mac.
struct ClientServeurVente: Sendable {
    let base: URL
    let jeton: String

    /// « 192.168.1.10 », « 192.168.1.10:8080 » ou une adresse complète ; nil si vide ou illisible.
    init?(adresse: String, jeton: String) {
        var a = adresse.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !a.isEmpty, !jeton.isEmpty else { return nil }
        if !a.lowercased().hasPrefix("http://") && !a.lowercased().hasPrefix("https://") { a = "http://" + a }
        while a.hasSuffix("/") { a.removeLast() }
        guard let u = URL(string: a) else { return nil }
        base = u
        self.jeton = jeton
    }

    enum Erreur: LocalizedError {
        case reponse(Int, String)
        var errorDescription: String? {
            switch self {
            case .reponse(401, _): return "jeton refusé (vérifie le poste dans l'admin du serveur, bouton 🔑)"
            case .reponse(let c, let t): return t.isEmpty ? "réponse \(c) du serveur" : t
            }
        }
    }

    /// Ce que le serveur renvoie pour une commande.
    struct EtatDistant: Decodable {
        let id: String?
        let numero: String
        let libelle: String
        let paye: Bool
        let moyen: String?
        let payeLe: String?
        let envoye: Bool
        let annulee: Bool
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 8
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()

    private func appeler(_ chemin: String, corps: Data) async throws -> Data {
        var r = URLRequest(url: base.appendingPathComponent(chemin))
        r.httpMethod = "POST"
        r.setValue("Bearer \(jeton)", forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        r.httpBody = corps
        let (d, rep) = try await ClientServeurVente.session.data(for: r)
        let code = (rep as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            let t = (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["erreur"] as? String
            throw Erreur.reponse(code, t ?? "")
        }
        return d
    }

    /// Envoie une commande (création ou mise à jour : même identifiant, jamais de doublon).
    func envoyer(_ k: Commande, tarif: TarifConcours?, annulee: Bool = false) async throws -> EtatDistant {
        let iso = ISO8601DateFormatter()
        var d: [String: Any] = [
            "id": k.id, "concours": k.concours, "nomConcours": k.nomConcours, "nom": k.nom, "prenom": k.prenom,
            "mail": k.mail, "telephone": k.telephone, "prix": k.prix, "reglement": k.reglement.rawValue,
            "statut": k.statut.rawValue, "note": k.note, "par": k.par, "creeeLe": iso.string(from: k.creeeLe),
            "lignes": k.lignes.map { ["epreuve": $0.epreuve, "nomEpreuve": $0.nomEpreuve, "dossard": $0.dossard, "cheval": $0.cheval] },
        ]
        if annulee { d["annulee"] = true }
        if let t = tarif { d["tarif"] = ["pack": t.pack, "chevalEnPlus": t.chevalEnPlus] }
        let r = try await appeler("api/groompix/commandes", corps: try JSONSerialization.data(withJSONObject: d))
        return try JSONDecoder().decode(EtatDistant.self, from: r)
    }

    /// États des commandes déjà envoyées (celles que le serveur ne connaît pas sont absentes).
    func etats(_ ids: [String]) async throws -> [EtatDistant] {
        struct Reponse: Decodable { let commandes: [EtatDistant] }
        let r = try await appeler("api/groompix/etats", corps: try JSONSerialization.data(withJSONObject: ["ids": ids]))
        return try JSONDecoder().decode(Reponse.self, from: r).commandes
    }
}

extension Commande.EtatVente {
    init(_ e: ClientServeurVente.EtatDistant, envoyeeLe: Date) {
        self.init(numero: e.numero, libelle: e.libelle, paye: e.paye, moyen: e.moyen,
                  payeLe: e.payeLe.flatMap { ISO8601DateFormatter().date(from: $0) },
                  envoye: e.envoye, annulee: e.annulee, envoyeeLe: envoyeeLe)
    }

    /// Même état pour HUGO (sans compter l'heure de lecture).
    func memeEtat(_ a: Commande.EtatVente?) -> Bool {
        guard let a else { return false }
        return numero == a.numero && libelle == a.libelle && paye == a.paye && moyen == a.moyen
            && envoye == a.envoye && annulee == a.annulee && envoyeeLe == a.envoyeeLe
    }
}

/// Suivi du serveur de vente par l'app : envoi des packs, lecture des paiements, notifications.
@MainActor
final class SuiviServeurVente: ObservableObject {
    /// « ✓ 12 packs au serveur, 3 payés », ou l'erreur du dernier tour (Réglages et écran Commandes).
    @Published private(set) var etat = ""
    @Published private(set) var ok: Bool?
    private var minuterie: Timer?
    private var enCours = false
    /// Commandes vues payées par ce Mac (une seule notification par commande, même si deux Mac relisent).
    private var dejaPayees: Set<String> = []
    private var premierTour = true
    private var refusees: Set<String> = []

    func demarrer() {
        minuterie?.invalidate()
        minuterie = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.tour() }
        }
        Task { await tour() }
    }

    /// Un tour : envoyer ce qui a changé (20 au plus), puis relire l'état de ce qui n'est pas fini.
    func tour() async {
        guard !enCours, let e = Etat.courant else { return }
        guard let client = ClientServeurVente(adresse: e.reglages.adresseServeurVente, jeton: e.jetonServeurVente) else {
            etat = e.reglages.adresseServeurVente.isEmpty ? "" : "Jeton du serveur à saisir"
            ok = nil
            return
        }
        enCours = true
        defer { enCours = false }
        e.archives.relire(forcer: false)
        // les commandes des 30 derniers jours (les plus vieilles sont réglées depuis longtemps)
        let limite = Date().addingTimeInterval(-30 * 86_400)
        let recentes = e.archives.commandes.filter { $0.creeeLe > limite }
        if premierTour {
            dejaPayees = Set(recentes.filter(\.payee).map(\.id))
            premierTour = false
        }
        do {
            for k in recentes.filter({ $0.vente == nil || $0.vente!.envoyeeLe < $0.majLe }).prefix(20) {
                let tarif = e.archives.listings.first { $0.id == k.concours }?.tarif
                do {
                    let r = try await client.envoyer(k, tarif: tarif)
                    mettreAJour(k.id, Commande.EtatVente(r, envoyeeLe: k.majLe))
                } catch ClientServeurVente.Erreur.reponse(let code, let texte) where code == 422 || (code == 409 && texte.contains("réessayer")) {
                    // une commande refusée (sans cheval…) ou envoyée au même instant par un autre Mac : les autres passent
                    if !refusees.contains(k.id) {
                        refusees.insert(k.id)
                        JournalTechnique.partage.noter("Serveur de vente", "Commande de \(k.client) refusée : \(texte)")
                    }
                }
            }
            let aSuivre = e.archives.commandes.filter { k in
                guard let v = k.vente, k.creeeLe > limite else { return false }
                return !v.annulee && !v.envoye
            }
            for paquet in stride(from: 0, to: aSuivre.count, by: 200).map({ Array(aSuivre[$0..<min($0 + 200, aSuivre.count)]) }) {
                for r in try await client.etats(paquet.map(\.id)) {
                    guard let id = r.id, let k = e.archives.commandes.first(where: { $0.id == id }), let v = k.vente else { continue }
                    mettreAJour(id, Commande.EtatVente(r, envoyeeLe: v.envoyeeLe))
                }
            }
            // payé (lu par ce Mac, un autre Mac ou l'iPhone) : une notification par commande et par Mac
            for k in e.archives.commandes where k.vente?.paye == true && k.creeeLe > limite && !dejaPayees.contains(k.id) {
                dejaPayees.insert(k.id)
                Notifieur.partage.signaler(.paiement, titre: "Pack payé · n° \(k.vente?.numero ?? "")",
                                           texte: "\(k.client) · \(Commande.euros(k.prix)) · \(k.vente?.moyen ?? "réglé")", id: "paiement-\(k.id)")
                JournalTechnique.partage.noter("Serveur de vente", "Pack payé n° \(k.vente?.numero ?? "?") (\(k.client), \(k.vente?.moyen ?? "?"))")
                // l'iPhone qui l'a pris, s'il n'est pas connecté (app fermée) : bulle par le service d'Apple
                let presents = Set(e.serveur.connectes.map(\.appareil))
                APNs.partage.bulle(titre: "Pack payé ✓", texte: "\(k.client) · \(k.chevaux.joined(separator: ", ")) · \(Commande.euros(k.prix))",
                                   pour: { p in !presents.contains(p.appareil) && p.nom == k.par })
            }
            let l = e.archives.commandes.filter { $0.vente != nil && $0.creeeLe > limite }
            etat = "✓ \(l.count) commande\(l.count > 1 ? "s" : "") au serveur, \(l.filter(\.payee).count) payée\(l.filter(\.payee).count > 1 ? "s" : "")"
            ok = true
        } catch {
            if ok != false { JournalTechnique.partage.noter("Serveur de vente", "Erreur : \(error.localizedDescription)") }
            etat = "Serveur de vente : \(error.localizedDescription)"
            ok = false
        }
    }

    /// Garde le nouvel état sans renvoyer la commande.
    private func mettreAJour(_ id: String, _ v: Commande.EtatVente) {
        guard let e = Etat.courant, var k = e.archives.commandes.first(where: { $0.id == id }) else { return }
        guard !v.memeEtat(k.vente) else { return }
        k.vente = v
        // payé au comptoir : le règlement de Groom Pix suit (carte ou espèces)
        if v.paye, let m = v.moyen {
            if m == "Carte bancaire" { k.reglement = .cb } else if m == "Espèces" { k.reglement = .especes }
        }
        e.archives.enregistrer(k, toucher: false)
    }

    /// Commande supprimée dans Groom Pix : annulée au serveur si elle n'y est pas encore payée.
    func annuler(_ k: Commande) {
        guard let v = k.vente, !v.paye, let e = Etat.courant,
              let c = ClientServeurVente(adresse: e.reglages.adresseServeurVente, jeton: e.jetonServeurVente) else { return }
        Task {
            do { _ = try await c.envoyer(k, tarif: nil, annulee: true) } catch {
                JournalTechnique.partage.noter("Serveur de vente", "Annulation de n° \(v.numero) impossible : \(error.localizedDescription)")
            }
        }
    }

    /// Bouton « Tester la connexion » des réglages.
    func tester(adresse: String, jeton: String) async -> (ok: Bool, texte: String) {
        guard let c = ClientServeurVente(adresse: adresse, jeton: jeton) else { return (false, "Adresse et jeton à remplir.") }
        do {
            _ = try await c.etats([])
            return (true, "Connexion au serveur de vente réussie.")
        } catch {
            return (false, "Pas de connexion : \(error.localizedDescription)")
        }
    }
}

extension Etat {
    /// Pack payé par carte sur l'appli Comptoir (iPad + lecteur Zettle), sans serveur de vente : écrit dans la commande,
    /// règlement « CB », puis bulle « Pack payé » sur le Mac et sur l'iPhone qui a pris la commande.
    /// Vrai : enregistré (ou déjà reçu). Faux : commande introuvable. nil : écriture ratée, l'iPad doit renvoyer.
    func paiementComptoir(_ id: String, _ p: Commande.PaiementComptoir) -> Bool? {
        archives.relire(forcer: false)
        guard var k = archives.commandes.first(where: { $0.id == id }) else { return false }
        if k.paiementComptoir != nil { return true }                    // déjà reçu (iPad qui renvoie)
        k.paiementComptoir = p
        k.reglement = .cb
        guard archives.enregistrer(k) else {
            JournalTechnique.partage.noter("Comptoir", "Paiement carte de \(k.client) pas encore écrit (\(archives.message)) : l'iPad le renverra")
            return nil
        }
        if abs(p.montant - k.prix) > 0.009 {
            JournalTechnique.partage.noter("Comptoir", "Pack de \(k.client) : payé \(Commande.euros(p.montant)) au lieu de \(Commande.euros(k.prix))")
        }
        JournalTechnique.partage.noter("Comptoir", "Pack payé par carte : \(k.client) · \(Commande.euros(p.montant)) · réf. \(p.reference) · reçu \(p.recu)")
        Notifieur.partage.signaler(.paiement, titre: "Pack payé · carte",
                                   texte: "\(k.client) · \(Commande.euros(p.montant))", id: "paiement-\(k.id)")
        let presents = Set(serveur.connectes.map(\.appareil))
        APNs.partage.bulle(titre: "Pack payé ✓", texte: "\(k.client) · \(k.chevaux.joined(separator: ", ")) · \(Commande.euros(p.montant))",
                           pour: { a in !presents.contains(a.appareil) && a.nom == k.par })
        return true
    }
}
