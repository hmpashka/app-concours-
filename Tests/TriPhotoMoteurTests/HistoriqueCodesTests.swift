import XCTest
@testable import TriPhotoMoteur

/// Historique des changements de code (retours du 29/11/2026).
final class HistoriqueCodesTests: XCTestCase {
    func testNoterEtResultats() throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: d) }
        let h = HistoriqueCodes(dossier: d, jour: "2026-11-29")
        let t = Date()
        h.noter(ids: [1, 2], avant: ["#07_34", "#07_34"], apres: "#07_35", par: "chrono", maintenant: t)
        h.noter(ids: [3], avant: [""], apres: "#07_35", par: "chrono", maintenant: t.addingTimeInterval(20))   // même ligne
        XCTAssertEqual(h.liste.count, 1)
        XCTAssertEqual(h.liste[0].ids, [1, 2, 3])
        XCTAssertEqual(h.liste[0].enAttente, 3)
        h.resultat(id: 1, apres: "#07_35", probleme: "")
        h.resultat(id: 2, apres: "#07_35", probleme: "original introuvable")
        XCTAssertEqual(h.liste[0].reussies, [1])
        XCTAssertEqual(h.liste[0].problemes["2"], "original introuvable")
        XCTAssertEqual(h.liste[0].enAttente, 1)
        XCTAssertEqual(h.liste[0].avantParPhoto["3"], "")
        // relu depuis le fichier du jour
        let relu = HistoriqueCodes(dossier: d, jour: "2026-11-29")
        XCTAssertEqual(relu.liste.first?.ids, [1, 2, 3])
        // autre code : autre ligne
        h.noter(ids: [4], avant: ["#05_18"], apres: "#05_81", par: "HUGO", maintenant: t.addingTimeInterval(30))
        XCTAssertEqual(h.liste.count, 2)
    }
}
