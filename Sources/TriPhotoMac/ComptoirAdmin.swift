import Foundation
import TriPhotoCommun
import TriPhotoMoteur

/// Les commandes de l'admin du stand sur l'iPad Comptoir (HUGO 03/12/2026) :
/// - toutes les minutes, tant qu'une appli Comptoir est connectée, le Mac relit les commandes « Nouvelle » et
///   « En attente de paiement » des 7 derniers jours et les passe à l'iPad ;
/// - une commande payée sur l'iPad (carte Zettle ou espèces) entre dans une file gardée sur le disque, puis est
///   écrite « Payée CB » ou « Payée ES » dans l'admin. Échec (réseau, droits) : l'argent est pris, rien n'est perdu,
///   le Mac réessaie toutes les minutes et prévient au 3e échec.
@MainActor
final class ComptoirAdmin: ObservableObject {
    struct AEcrire: Codable, Equatable {
        var numero: String
        var paiement: String         // « 1 » CB, « 2 » ES
        var montant: Double
        var note: String
        var le: Date
        var essais = 0
        var erreur = ""
    }

    @Published private(set) var aEncaisser: [LecteurAdminStand.CommandeAdmin] = []
    @Published private(set) var file: [AEcrire] = []
    @Published private(set) var etat = ""
    private var tache: Task<Void, Never>?
    private var presse = false

    private static var fichier: URL { Stockage.dossier.appendingPathComponent("comptoir-admin-a-ecrire.json") }

    init() {
        if let d = try? Data(contentsOf: Self.fichier) {
            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .iso8601
            file = (try? dec.decode([AEcrire].self, from: d)) ?? []
        }
    }

    private func garder() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        try? FileManager.default.createDirectory(at: Stockage.dossier, withIntermediateDirectories: true)
        if let d = try? enc.encode(file) { try? d.write(to: Self.fichier, options: .atomic) }
    }

    /// Les commandes à montrer sur l'iPad (sans celles déjà payées sur l'iPad et en cours d'écriture).
    var packs: [PackAEncaisser] {
        let enCours = Set(file.map(\.numero))
        return aEncaisser.filter { !enCours.contains($0.numero) }.prefix(200).map(PackAEncaisser.init)
    }

    /// Paiement reçu de l'iPad : gardé sur le disque (vrai), puis écrit dans l'admin au plus vite.
    func ajouter(numero: String, paiement: FormulaireAdmin.Paiement, montant: Double, note: String) -> Bool {
        if !file.contains(where: { $0.numero == numero }) {
            file.append(AEcrire(numero: numero, paiement: paiement.rawValue, montant: montant, note: note, le: Date()))
            garder()
            JournalTechnique.partage.noter("Comptoir", "Commande \(numero) de l'admin payée \(paiement.texte) \(Commande.euros(montant)) sur l'iPad")
        }
        presse = true
        return true
    }

    func demarrer(_ e: Etat) {
        tache?.cancel()
        tache = Task { [weak self, weak e] in
            while !Task.isCancelled {
                guard let self, let e else { return }
                await self.tour(e)
                // une minute, ou plus tôt si un paiement arrive
                self.presse = false
                for _ in 0..<30 {
                    try? await Task.sleep(nanoseconds: 2 * 1_000_000_000)
                    if Task.isCancelled || self.presse { break }
                }
            }
        }
    }

    private func tour(_ e: Etat) async {
        let r = e.reglages
        guard !r.adresseAdminStand.isEmpty else { aEncaisser = []; return }
        guard e.serveur.comptoirConnecte || !file.isEmpty else { return }
        guard let client = ClientAdminStand(adresse: r.adresseAdminStand, identifiant: r.identifiantAdminStand,
                                            motDePasse: e.motDePasseAdminStand) else { etat = "Mot de passe du compte à saisir"; return }
        // 1. d'abord les paiements à écrire
        for a in file {
            guard let p = FormulaireAdmin.Paiement(rawValue: a.paiement) else { retirer(a.numero); continue }
            do {
                let res = try await client.encaisser(numero: a.numero, paiement: p, note: a.note)
                JournalTechnique.partage.noter("Comptoir", "Commande \(a.numero) \(res == .ecrite ? "notée « Payée \(p.texte) »" : "déjà payée") dans l'admin")
                retirer(a.numero)
            } catch {
                guard let i = file.firstIndex(where: { $0.numero == a.numero }) else { continue }
                file[i].essais += 1
                file[i].erreur = error.localizedDescription
                garder()
                JournalTechnique.partage.noter("Comptoir", "Commande \(a.numero) pas encore notée dans l'admin (essai \(file[i].essais)) : \(error.localizedDescription)")
                if file[i].essais == 3 {
                    Notifieur.partage.signaler(.erreur, titre: "Paiement pas noté dans l'admin",
                                               texte: "Commande \(a.numero) · \(Commande.euros(a.montant)) \(p.texte) : \(error.localizedDescription). Groom Pix réessaie.",
                                               id: "admin-ecriture-\(a.numero)")
                }
            }
        }
        // 2. puis la liste à encaisser (seulement si l'iPad est là)
        guard e.serveur.comptoirConnecte else { return }
        do {
            aEncaisser = try await client.aEncaisser()
            let f = DateFormatter(); f.dateFormat = "HH:mm"
            etat = "Lu à \(f.string(from: Date())) · \(aEncaisser.count) commande\(aEncaisser.count > 1 ? "s" : "") à encaisser"
        } catch {
            etat = error.localizedDescription
        }
        e.serveur.actualiser()
    }

    private func retirer(_ numero: String) {
        file.removeAll { $0.numero == numero }
        aEncaisser.removeAll { $0.numero == numero }
        garder()
    }
}
