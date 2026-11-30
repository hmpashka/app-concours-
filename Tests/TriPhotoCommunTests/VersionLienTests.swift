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
}
