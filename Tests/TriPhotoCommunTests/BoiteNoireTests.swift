import XCTest
@testable import TriPhotoCommun

/// Boîte noire : ventes réunies (packs + admin du stand), fiches cavaliers, pics de vente (noms inventés).
final class BoiteNoireTests: XCTestCase {
    private let listingB = ListingConcours(id: "B", nom: "Essai Indoor", debut: "21/11/2026", fin: "22/11/2026", couples: [
        CoupleListing(epreuve: "17", nomEpreuve: "Grand Prix", dossard: "12", nom: "DURAND", prenom: "Loïc", cheval: "LOREL"),
        CoupleListing(epreuve: "17", nomEpreuve: "Grand Prix", dossard: "13", nom: "MARTIN", prenom: "Zoé", cheval: "TORNADE"),
        CoupleListing(epreuve: "5", nomEpreuve: "Club 2", dossard: "7", nom: "DURAND", prenom: "Loïc", cheval: "HELLO BOY"),
        CoupleListing(epreuve: "5", nomEpreuve: "Club 2", dossard: "8", nom: "PETIT", prenom: "Léa", cheval: "OPALE"),
    ])

    private func date(_ s: String) -> Date { LecteurAdminStand.date(s)! }

    private var pack: Commande {
        var k = Commande(concours: "B", nomConcours: "Essai Indoor", nom: "DURAND", prenom: "Loïc",
                         lignes: [.init(epreuve: "17", nomEpreuve: "Grand Prix", dossard: "12", cheval: "LOREL", remise: true)],
                         prix: 120, mail: "loic@exemple.fr", creeeLe: date("2026-11-22 17:42:00"))
        k.remorque = "Remorque A"
        k.paiementComptoir = .init(montant: 120, reference: "GP-1", payeLe: date("2026-11-22 17:43:00"))
        return k
    }

    /// Export de l'admin tel que Sonata le donne (champs simples seulement, noms traduits).
    private let exportPayees = """
    [{"Id": 2911, "Created At": "2026-11-22 17:20:00", "Total Price": "45.00", "Total Discounted Price": "45.00", "User": "Loïc Durand", "Comment": ""},
     {"Id": 2850, "Created At": "2026-10-01 10:00:00", "Total Price": "30.00", "User": "Ancien Client"}]
    """
    private let exportAttente = """
    [{"Id": 2912, "Created At": "2026-11-22 18:05:00", "Total Price": "120,00 €", "User": "zoe@exemple.fr"}]
    """
    private let exportES = """
    [{"Id": 2911, "Created At": "2026-11-22 17:20:00", "Total Price": "45.00", "User": "Loïc Durand"}]
    """
    private let exportOrga = """
    [{"Id": 2904, "Created At": "2026-11-22 16:31:00", "Total Price": "0", "User": "Organisateur"}]
    """

    private func ventesAdmin() throws -> [VenteNoire] {
        LecteurAdminStand.ventes(
            parStatut: ["2": try LecteurAdminStand.lignes(json: Data(exportPayees.utf8)),
                        "3": try LecteurAdminStand.lignes(json: Data(exportAttente.utf8)),
                        "5": try LecteurAdminStand.lignes(json: Data(exportOrga.utf8))],
            parPaiement: ["2": try LecteurAdminStand.lignes(json: Data(exportES.utf8))],
            depuis: date("2026-11-21"), concours: "B", nomConcours: "Essai Indoor", remorque: "Remorque A")
    }

    func testLectureDeLAdmin() throws {
        let v = try ventesAdmin()
        XCTAssertEqual(v.count, 3, "la commande d'octobre est avant le concours")
        let es = try XCTUnwrap(v.first { $0.numeroAdmin == "2911" })
        XCTAssertTrue(es.paye)
        XCTAssertEqual(es.paiement, .es)
        XCTAssertEqual(es.montant, 45)
        XCTAssertEqual(es.statut, "Commande payée")
        XCTAssertEqual(es.id, "admin-Remorque A-2911")
        let attente = try XCTUnwrap(v.first { $0.numeroAdmin == "2912" })
        XCTAssertFalse(attente.paye)
        XCTAssertEqual(attente.montant, 120)
        XCTAssertEqual(attente.mail, "zoe@exemple.fr")
        XCTAssertTrue(attente.aEncaisser)
        let orga = try XCTUnwrap(v.first { $0.numeroAdmin == "2904" })
        XCTAssertEqual(orga.paiement, .orga)
        XCTAssertFalse(orga.aEncaisser)
    }

    func testJetonDeConnexion() {
        let html = #"<form><input type="hidden" name="_csrf_token" value="abc-123_XYZ"><input name="_username"></form>"#
        XCTAssertEqual(LecteurAdminStand.jetonConnexion(html: html), "abc-123_XYZ")
        XCTAssertNil(LecteurAdminStand.jetonConnexion(html: "<form></form>"))
    }

    func testChiffresEtRattachement() throws {
        let toutes = StatsNoires.rattacher([VenteNoire.depuis(pack)] + (try ventesAdmin()), listings: [listingB])
        // la commande admin « Loïc Durand » retrouve le listing : nom écrit comme lui, chevaux et épreuves
        let admin = try XCTUnwrap(toutes.first { $0.numeroAdmin == "2911" })
        XCTAssertEqual(admin.nom, "DURAND")
        XCTAssertEqual(admin.prenom, "Loïc")
        XCTAssertEqual(admin.chevaux, ["HELLO BOY", "LOREL"])
        XCTAssertEqual(admin.epreuves, ["05", "17"])

        let c = StatsNoires.chiffres(toutes)
        XCTAssertEqual(c.commandes, 4)
        XCTAssertEqual(c.packs, 1)
        XCTAssertEqual(c.total, 120 + 45 + 120)       // l'ORGA ne compte pas dans le chiffre
        XCTAssertEqual(c.payeCB, 120)
        XCTAssertEqual(c.payeES, 45)
        XCTAssertEqual(c.reste, 120)
        XCTAssertEqual(c.nbReste, 1)
        XCTAssertEqual(c.panierMoyen, 95)
        XCTAssertEqual(StatsNoires.parRemorque(toutes).map(\.remorque), ["Remorque A"])
    }

    func testFicheCavalier() throws {
        let toutes = StatsNoires.rattacher([VenteNoire.depuis(pack)] + (try ventesAdmin()), listings: [listingB])
        let fiches = StatsNoires.fiches(toutes, listings: [listingB])
        let loic = try XCTUnwrap(fiches.first { $0.nom == "DURAND" })
        XCTAssertEqual(loic.ventes.count, 2, "le pack Groom Pix et la commande de l'admin sont sur la même fiche")
        XCTAssertEqual(loic.total, 165)
        XCTAssertEqual(loic.mails, ["loic@exemple.fr"])
        XCTAssertEqual(Set(loic.chevaux), ["LOREL", "HELLO BOY"])
        XCTAssertEqual(fiches.first?.id, loic.id, "le plus gros acheteur d'abord")
        XCTAssertEqual(StatsNoires.chercher("hello", dans: fiches).map(\.id), [loic.id])
        XCTAssertEqual(StatsNoires.chercher("zoe@ex", dans: fiches).count, 1)
    }

    func testPicsDeVente() throws {
        let toutes = StatsNoires.rattacher([VenteNoire.depuis(pack)] + (try ventesAdmin()), listings: [listingB])
        let ep = StatsNoires.parEpreuve(toutes, listings: [listingB])
        let gp = try XCTUnwrap(ep.first { $0.nom == "Grand Prix" })
        XCTAssertEqual(gp.engages, 2)
        XCTAssertEqual(gp.acheteurs, 1)
        XCTAssertEqual(gp.montant, 120 + 22.5, accuracy: 0.01)     // 45 € partagés entre Grand Prix et Club 2
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let carte = StatsNoires.carteHeures(toutes, calendrier: cal)
        XCTAssertEqual(carte[1]?[17], 165)                         // dimanche 22/11, 17 h
        let p = try XCTUnwrap(StatsNoires.prevision(toutes, calendrier: cal).first)
        XCTAssertEqual(p.jour, 1)
        XCTAssertEqual(p.de, 17)
        XCTAssertEqual(p.a, 19)
        XCTAssertEqual(p.part, 1, accuracy: 0.001)
    }

    func testCSVEtAncienneCommande() throws {
        let t = StatsNoires.csv([VenteNoire.depuis(pack)])
        XCTAssertTrue(t.hasPrefix("\u{FEFF}Date;Heure;"))
        XCTAssertTrue(t.contains(";DURAND;Loïc;loic@exemple.fr;"))
        XCTAssertTrue(t.contains(";120,00;CB;oui;non;iPad"))
        // une commande gardée avant la boîte noire (sans remorque) se relit toujours
        let ancien = #"{"id":"x","concours":"B","nomConcours":"E","nom":"A","prenom":"B","lignes":[],"prix":120,"telephone":"","mail":"","reglement":"CB","statut":"À faire","note":"","creeeLe":"2026-11-22T10:00:00Z","majLe":"2026-11-22T10:00:00Z","par":"Mac"}"#
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let k = try dec.decode(Commande.self, from: Data(ancien.utf8))
        XCTAssertNil(k.remorque)
        XCTAssertEqual(VenteNoire.depuis(k).remorque, "")
    }

    func testEvenementsEtInstantanes() {
        XCTAssertEqual(EvenementNoir(date: Date(), remorque: "A", sujet: "NAS", texte: "absent").genre, .alerte)
        XCTAssertEqual(EvenementNoir(date: Date(), remorque: "A", sujet: "Comptoir", texte: "Paiement carte 120 €").genre, .vente)
        let s = StandPiste(concours: "E", photos: 10, aValider: 2,
                           equipe: [.init(nom: "Léa", piste: "Piste 1", boitiers: "R5", photos: 10, derniere: nil, etat: "ok")])
        let a = InstantaneNoir.depuis(s, remorque: "A")
        XCTAssertTrue(a.memeQue(InstantaneNoir.depuis(s, remorque: "A", date: Date().addingTimeInterval(300))))
        var s2 = s
        s2.photos = 11
        XCTAssertFalse(a.memeQue(InstantaneNoir.depuis(s2, remorque: "A")))
    }
}

/// Reprise de l'historique : commandes anciennes de l'admin et anciens journaux, rangées par concours.
final class HistoriqueNoirTests: XCTestCase {
    func testRangementParConcoursOuWeekEnd() throws {
        let l = ListingConcours(id: "B", nom: "Essai Indoor", debut: "21/11/2026", fin: "22/11/2026", couples: [])
        let d = { (s: String) in LecteurAdminStand.date(s)! }
        XCTAssertEqual(HistoriqueNoir.cible(d("2026-11-22 17:00:00"), listings: [l]).concours, "B")
        XCTAssertEqual(HistoriqueNoir.cible(d("2026-11-23 09:00:00"), listings: [l]).concours, "B", "un jour de marge (le lundi)")
        let sans = HistoriqueNoir.cible(d("2026-10-04 15:00:00"), listings: [l])      // dimanche 04/10
        XCTAssertFalse(sans.listing)
        XCTAssertEqual(sans.concours, "week-end-2026-10-03")
        XCTAssertEqual(sans.nom, "Week-end du 03/10/2026")

        let export = #"[{"Id": 1200, "Created At": "2026-10-04 15:00:00", "Total Price": "120", "User": "Client Ancien"}, {"Id": 2911, "Created At": "2026-11-22 17:20:00", "Total Price": "45", "User": "Autre"}]"#
        let v = HistoriqueNoir.ventes(parStatut: ["2": try LecteurAdminStand.lignes(json: Data(export.utf8))], parPaiement: [:],
                                      listings: [l], remorque: "Remorque A")
        XCTAssertEqual(Set(v.map(\.concours)), ["B", "week-end-2026-10-03"])
        XCTAssertTrue(v.allSatisfy(\.paye))
    }

    func testAncienJournal() throws {
        let jour = LecteurAdminStand.date("2026-11-22")!
        let e = HistoriqueNoir.evenements(journal: "14:03:12 · NAS · absent\nligne abîmée\n14:07:00 · NAS · OK · revenu\n",
                                          jour: jour, remorque: "A")
        XCTAssertEqual(e.count, 2)
        XCTAssertEqual(e[0].sujet, "NAS")
        XCTAssertEqual(e[1].texte, "OK · revenu")
        XCTAssertEqual(Calendar.current.component(.hour, from: e[0].date), 14)
    }

    /// Export complet « bêtement » (HUGO 02/12/2026) : dates Sonata en RFC 2822, colonne de date au nom inconnu,
    /// commande sans date gardée à part.
    func testExportCompletSonata() throws {
        let export = #"[{"Id": 3001, "Date de commande": "Sun, 29 Nov 2026 17:42:00 +0100", "Total": "130,00 €", "User": "Client Un"}, {"Id": 3002, "Total": "120", "User": "Client Deux"}]"#
        let t = try LecteurAdminStand.lignes(json: Data(export.utf8))
        let v = HistoriqueNoir.ventes(parStatut: [:], parPaiement: [:], tout: t, listings: [], remorque: "A")
        XCTAssertEqual(v.count, 2)
        let un = try XCTUnwrap(v.first { $0.numeroAdmin == "3001" })
        XCTAssertEqual(un.montant, 130)
        XCTAssertEqual(un.concours, "week-end-2026-11-28")
        XCTAssertEqual(v.first { $0.numeroAdmin == "3002" }?.concours, "sans-date")
        // suivi du concours en cours : la commande sans date n'y entre pas
        XCTAssertEqual(LecteurAdminStand.ventes(parStatut: [:], parPaiement: [:], tout: t, depuis: LecteurAdminStand.date("2026-11-28")!,
                                                concours: "C", nomConcours: "C", remorque: "A").count, 1)
    }

    /// Encart du stand : des nombres, jamais d'euros ; annulées à part ; ORGA compté à part.
    func testAnneauxDuStand() {
        func v(_ id: String, _ p: VenteNoire.Paiement, paye: Bool, annulee: Bool = false) -> VenteNoire {
            VenteNoire(id: id, source: .groomPix, concours: "C", nomConcours: "C", remorque: "A", date: Date(), nom: "Client", prenom: "",
                       quoi: "Pack", montant: 120, paiement: p, paye: paye, annulee: annulee)
        }
        let a = TableauComptoir.Anneaux.de([v("1", .cb, paye: true), v("2", .cb, paye: true), v("3", .es, paye: true),
                                            v("4", .aucun, paye: false), v("5", .orga, paye: false), v("6", .cb, paye: true, annulee: true)],
                                           objectif: 10)
        XCTAssertEqual(a, TableauComptoir.Anneaux(packs: 4, cb: 2, es: 1, orga: 1, objectif: 10))
        XCTAssertEqual(a.avancement ?? 0, 0.4, accuracy: 0.001)
        XCTAssertNil(TableauComptoir.Anneaux.de([], objectif: 0).avancement)
    }
}
