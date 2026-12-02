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
