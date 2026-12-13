import XCTest
@testable import TriPhotoMoteur

/// Boîte d'envoi du NAS (30/11/2026) : le NAS absent ne bloque rien, les copies partent à son retour,
/// une copie retirée pendant l'absence est retirée au retour, rien n'est jamais créé à la place du NAS.
final class BoiteEnvoiTests: XCTestCase {
    private let fm = FileManager.default
    private var racine: URL!
    private var nas: URL!

    override func setUp() {
        racine = fm.temporaryDirectory.appendingPathComponent("boite-\(UUID().uuidString)", isDirectory: true)
        nas = racine.appendingPathComponent("NAS", isDirectory: true)
        try? fm.createDirectory(at: nas, withIntermediateDirectories: true)
    }

    override func tearDown() { try? fm.removeItem(at: racine) }

    private func ecrire(_ b: BoiteEnvoi, _ chemin: String, _ texte: String = "photo") throws -> URL {
        let cible = nas.appendingPathComponent(chemin)
        try b.ecrire(vers: cible) { try Data(texte.utf8).write(to: $0) }
        return cible
    }

    func testEnvoiQuandLeNASEstLa() throws {
        let b = BoiteEnvoi(serveur: nas, dossier: racine)
        let c = try ecrire(b, "01 Epreuve/IMG_1-32.JPG")
        XCTAssertFalse(fm.fileExists(atPath: c.path))                 // pas encore sur le NAS
        XCTAssertEqual(b.lisible(c.path), b.local(c).path)             // lisible depuis le Mac
        var dossiers: [URL] = []
        let r = b.envoyer(duree: 5) { d, _ in dossiers.append(d) }
        XCTAssertEqual(r.envoyees, 1)
        XCTAssertTrue(fm.fileExists(atPath: c.path))
        XCTAssertEqual(b.nombreEnAttente, 0)
        XCTAssertEqual(dossiers.map(\.lastPathComponent), ["01 Epreuve"])
        XCTAssertEqual(b.lisible(c.path), c.path)
    }

    func testNASAbsentRienNEstCreeAPlace() throws {
        let b = BoiteEnvoi(serveur: nas, dossier: racine)
        let c = try ecrire(b, "02 Epreuve/IMG_2-33.JPG")
        let cache = racine.appendingPathComponent("NAS-debranche")
        try fm.moveItem(at: nas, to: cache)
        XCTAssertEqual(b.envoyer(duree: 5) { _, _ in }.envoyees, 0)
        XCTAssertFalse(fm.fileExists(atPath: nas.path))               // pas de faux NAS sur le Mac
        XCTAssertEqual(b.nombreEnAttente, 1)
        try fm.moveItem(at: cache, to: nas)
        XCTAssertEqual(b.envoyer(duree: 5) { _, _ in }.envoyees, 1)
        XCTAssertTrue(fm.fileExists(atPath: c.path))
    }

    func testRetraitPendantLAbsenceDuNAS() throws {
        let b = BoiteEnvoi(serveur: nas, dossier: racine)
        let c = try ecrire(b, "03 Epreuve/IMG_3-34.JPG")
        _ = b.envoyer(duree: 5) { _, _ in }
        XCTAssertTrue(fm.fileExists(atPath: c.path))
        let cache = racine.appendingPathComponent("NAS-debranche")
        try fm.moveItem(at: nas, to: cache)
        XCTAssertFalse(b.retirer(c.path))                              // noté pour plus tard
        try fm.moveItem(at: cache, to: nas)
        _ = BoiteEnvoi(serveur: nas, dossier: racine).envoyer(duree: 5) { _, _ in }   // gardé même après un redémarrage
        XCTAssertFalse(fm.fileExists(atPath: c.path))
    }

    func testDeplacerAvantEnvoi() throws {
        let b = BoiteEnvoi(serveur: nas, dossier: racine)
        let c = try ecrire(b, "04 Epreuve/IMG_4-35.JPG")
        let attente = nas.appendingPathComponent("_À décider/04 Epreuve/IMG_4-35.JPG")
        XCTAssertTrue(b.deplacer(de: c.path, vers: attente))
        _ = b.envoyer(duree: 5) { _, _ in }
        XCTAssertFalse(fm.fileExists(atPath: c.path))
        XCTAssertTrue(fm.fileExists(atPath: attente.path))
    }

    func testCopieRefaiteRemplaceCelleDuNAS() throws {
        let b = BoiteEnvoi(serveur: nas, dossier: racine)
        let c = try ecrire(b, "05 Epreuve/IMG_5-36.JPG", "ancienne")
        _ = b.envoyer(duree: 5) { _, _ in }
        _ = try ecrire(b, "05 Epreuve/IMG_5-36.JPG", "nouvelle version")
        _ = b.envoyer(duree: 5) { _, _ in }
        XCTAssertEqual(try String(contentsOf: c, encoding: .utf8), "nouvelle version")
    }

    /// HUGO 13/12/2026 : un dossier vidé par l'app est enlevé du NAS (parents compris), jamais la racine,
    /// jamais un dossier où il reste une photo ; les fichiers cachés du Mac ne comptent pas.
    func testDossierVideEnleve() throws {
        let b = BoiteEnvoi(serveur: nas, dossier: racine)
        let a = try ecrire(b, "_À décider/04 Amateur/A.jpg")
        let c = try ecrire(b, "05 Club/C.jpg")
        let d = try ecrire(b, "05 Club/D.jpg")
        _ = b.envoyer(duree: 10) { _, _ in }
        try "x".write(to: nas.appendingPathComponent("_À décider/04 Amateur/.DS_Store"), atomically: true, encoding: .utf8)
        XCTAssertTrue(b.retirer(a.path))
        XCTAssertFalse(fm.fileExists(atPath: nas.appendingPathComponent("_À décider").path))
        XCTAssertTrue(b.retirer(c.path))
        XCTAssertTrue(fm.fileExists(atPath: nas.appendingPathComponent("05 Club").path))
        XCTAssertTrue(b.retirer(d.path))
        XCTAssertFalse(fm.fileExists(atPath: nas.appendingPathComponent("05 Club").path))
        XCTAssertTrue(fm.fileExists(atPath: nas.path))
    }
}
