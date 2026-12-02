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
}
