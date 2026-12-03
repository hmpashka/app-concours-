import XCTest
@testable import TriPhotoCommun

/// Mac et iPhone se donnent la version de leur langage : chacun prévient si l'autre est plus ancien (30/11/2026).
final class VersionLienTests: XCTestCase {
    func testMemeVersionRienADire() {
        XCTAssertNil(LienPiste.avertissement(iPhone: LienPiste.version, mac: LienPiste.version))
    }

    func testIPhoneOuMacPlusAncien() {
        XCTAssertTrue(LienPiste.avertissement(iPhone: 1, mac: 2)?.contains("App iPhone") == true)
        XCTAssertTrue(LienPiste.avertissement(iPhone: 2, mac: 1)?.contains("Mac") == true)
    }

    func testMessageMacSeRelit() throws {
        let m = VersPiste.mac(version: 2, app: "2026.11.30 · abc1234")
        let relu = try JSONDecoder().decode(VersPiste.self, from: JSONEncoder().encode(m))
        XCTAssertEqual(relu, m)
    }

    /// L'appli Comptoir (projet à part, sans TriPhotoCommun) lit et écrit ces lignes à la main : leur forme ne doit pas changer.
    func testMessagesComptoirGardentLeurForme() throws {
        let demande = try XCTUnwrap(Trames.encoder(DepuisPiste.comptoir(appareil: "iPad")))
        XCTAssertEqual(String(decoding: demande, as: UTF8.self), "{\"comptoir\":{\"appareil\":\"iPad\"}}\n")
        let ligne = Data("{\"serveurVente\":{\"adresse\":\"192.168.1.10\",\"jeton\":\"abc\"}}\n".utf8)
        var t = Trames()
        XCTAssertEqual(t.recevoir(ligne, comme: VersPiste.self), [.serveurVente(adresse: "192.168.1.10", jeton: "abc")])
        let theme = try XCTUnwrap(Trames.encoder(VersPiste.theme("graphite")))
        XCTAssertEqual(String(decoding: theme, as: UTF8.self), "{\"theme\":{\"_0\":\"graphite\"}}\n")
    }

    /// Encaissement des packs par l'appli Comptoir (lien v4) : formes lues et écrites à la main par l'appli.
    func testMessagesEncaissementComptoir() throws {
        let ligne = Data("{\"paiementComptoir\":{\"id\":\"K1\",\"montant\":130,\"reference\":\"GP-K1\",\"recu\":\"42\",\"carte\":\"**** 1234\"}}\n".utf8)
        var t = Trames()
        XCTAssertEqual(t.recevoir(ligne, comme: DepuisPiste.self),
                       [.paiementComptoir(id: "K1", montant: 130, reference: "GP-K1", recu: "42", carte: "**** 1234")])
        let pack = PackAEncaisser(id: "K1", client: "DUPONT Léa", chevaux: "QUARTZ", prix: 120, par: "Mac", heure: "14:05")
        let d = try XCTUnwrap(Trames.encoder(VersPiste.packsAEncaisser(liste: [pack])))
        let j = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
        let l = try XCTUnwrap((j["packsAEncaisser"] as? [String: Any])?["liste"] as? [[String: Any]])
        XCTAssertEqual(l.first?["id"] as? String, "K1")
        XCTAssertEqual(l.first?["prix"] as? Double, 120)
        XCTAssertEqual(l.first?["chevaux"] as? String, "QUARTZ")
        let ok = try XCTUnwrap(Trames.encoder(VersPiste.paiementEnregistre(id: "K1")))
        XCTAssertEqual(String(decoding: ok, as: UTF8.self), "{\"paiementEnregistre\":{\"id\":\"K1\"}}\n")
    }

    /// Tableau de bord de l'appli Comptoir (lien v5) : forme lue à la main par l'appli.
    func testTableauComptoir() throws {
        let st = StandPiste(concours: "CSO Essai", photos: 3482, aValider: 46,
                            epreuves: [.init(numero: "07", nom: "Pro 2", piste: "Piste 1", heure: "15:00", engages: 52, partis: 38,
                                             statut: "enCours", finEstimee: nil, photos: 900, sansPhoto: []),
                                       .init(numero: "02", nom: "Club", piste: "Piste 2", heure: "09:00", engages: 30, partis: 30,
                                             statut: "terminee", finEstimee: nil, photos: 400, sansPhoto: [])],
                            equipe: [.init(nom: "Léa", piste: "Piste 1", boitiers: "R5-A", photos: 1204, derniere: nil, etat: "ok")],
                            alertes: [.init(id: "p", texte: "Envois en pause", grave: true)])
        let v = VenteNoire(id: "gp-1", source: .groomPix, concours: "c", nomConcours: "CSO Essai", remorque: "A", date: Date(),
                           nom: "A", prenom: "B", chevaux: ["X", "Y"], quoi: "Pack", montant: 130, paiement: .cb, paye: true)
        let t = TableauComptoir.fabriquer(ventes: [v], stand: st)
        XCTAssertEqual(t.jour.packs, 1)
        XCTAssertEqual(t.jour.chevaux, 2)
        XCTAssertEqual(t.jour.payeCarte, 130)
        XCTAssertEqual(t.epreuves.map(\.numero), ["07"], "les épreuves finies ne sont pas montrées")
        let d = try XCTUnwrap(Trames.encoder(VersPiste.tableauComptoir(t)))
        let j = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
        let o = try XCTUnwrap((j["tableauComptoir"] as? [String: Any])?["_0"] as? [String: Any])
        XCTAssertEqual((o["jour"] as? [String: Any])?["total"] as? Double, 130)
        XCTAssertEqual(o["aTrier"] as? Int, 46)
        XCTAssertEqual(((o["equipe"] as? [[String: Any]])?.first)?["etat"] as? String, "ok")
        XCTAssertEqual((o["anneaux"] as? [String: Any])?["cb"] as? Int, 1, "l'encart du stand : des nombres")
        XCTAssertEqual(LienPiste.version, 5)
    }

    /// Un paiement carte n'est jamais effacé par une copie plus ancienne de la commande.
    func testPaiementComptoirGarde() {
        var ancienne = Commande(id: "K1", concours: "c", nomConcours: "C", nom: "A", prenom: "B", lignes: [], prix: 120)
        var payee = ancienne
        payee.paiementComptoir = Commande.PaiementComptoir(montant: 120, reference: "GP-K1")
        XCTAssertTrue(payee.payee)
        XCTAssertFalse(ancienne.payee)
        ancienne.garderVente(de: payee)
        XCTAssertTrue(ancienne.payee)
    }
}
