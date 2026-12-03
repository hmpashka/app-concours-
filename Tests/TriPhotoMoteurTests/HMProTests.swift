import CryptoKit
import XCTest
import TriPhotoCommun
@testable import TriPhotoMoteur

/// Groom Pix → HM Pro (03/12/2026) : chiffrement compatible avec HM Pro (Node, aes-256-gcm), dates, JSON des
/// messages, file d'attente sur disque. Données inventées.
final class HMProTests: XCTestCase {
    private let fm = FileManager.default
    private var dossier: URL!
    private let cle9 = SymmetricKey(data: Data(repeating: 0x09, count: 32))

    override func setUp() {
        dossier = fm.temporaryDirectory.appendingPathComponent("hmpro-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: dossier, withIntermediateDirectories: true)
    }

    override func tearDown() { try? fm.removeItem(at: dossier) }

    // MARK: - Chiffrement

    func testAllerRetour() throws {
        let json = Data(#"{"t":"2026-12-03T08:00:00+01:00","nom":"Léa"}"#.utf8)
        let corps = try ChiffreHMPro.corps(json, cle: cle9)
        let o = try ChiffreHMPro.ouvrirCorps(corps, cle: cle9)
        XCTAssertEqual(o["nom"] as? String, "Léa")
        let enveloppe = try JSONSerialization.jsonObject(with: corps) as! [String: Any]
        XCTAssertEqual(enveloppe["v"] as? Int, 1)
        XCTAssertNotNil(Data(base64Encoded: enveloppe["d"] as! String))
    }

    /// Vecteur fixe : clé 32 × 0x09, nonce 01…0C. Le résultat attendu vient de Node (`createCipheriv("aes-256-gcm")`,
    /// exactement comme `sceller` de HM Pro) : nonce 12 | chiffré | tag 16.
    func testVecteurFixeCommeHMPro() throws {
        let clair = Data(#"{"bonjour":"HM Pro"}"#.utf8)
        let nonce = try AES.GCM.Nonce(data: Data(1...12))
        let boite = try AES.GCM.seal(clair, using: cle9, nonce: nonce)
        let c = try XCTUnwrap(boite.combined)
        XCTAssertEqual(c.count, 12 + clair.count + 16)
        XCTAssertEqual(c.prefix(12), Data(1...12))
        XCTAssertEqual(c.suffix(16), boite.tag)
        XCTAssertEqual(c.dropFirst(12).dropLast(16), boite.ciphertext)
        XCTAssertEqual(c.base64EncodedString(), "AQIDBAUGBwgJCgsMZ/7z3DQ1jSIkK8DPxGPy3J61s2s2WCBDxB1csoIn0ckR+Gpc")
        // et un message scellé par HM Pro s'ouvre ici
        let hm = Data(base64Encoded: "AQIDBAUGBwgJCgsMZ/7z3DQ1jSIkK8DPxGPy3J61s2s2WCBDxB1csoIn0ckR+Gpc")!
        XCTAssertEqual(try ChiffreHMPro.ouvrir(hm, cle: cle9), clair)
    }

    func testCleDifferente() throws {
        let corps = try ChiffreHMPro.corps(Data("{}".utf8), cle: cle9)
        let autre = SymmetricKey(data: Data(repeating: 0x0A, count: 32))
        XCTAssertThrowsError(try ChiffreHMPro.ouvrirCorps(corps, cle: autre)) { XCTAssertEqual($0 as? ErreurHMPro, .cleDifferente) }
    }

    func testCleBase64() {
        XCTAssertNotNil(ChiffreHMPro.cle(base64: Data(repeating: 9, count: 32).base64EncodedString() + "\n"))
        XCTAssertNil(ChiffreHMPro.cle(base64: Data(repeating: 9, count: 16).base64EncodedString()))
        XCTAssertNil(ChiffreHMPro.cle(base64: "pas une clé"))
        XCTAssertNil(ChiffreHMPro.cle(base64: ""))
    }

    // MARK: - Dates

    func testConversionDates() {
        XCTAssertEqual(DatesHMPro.jour("20/11/2026"), "2026-11-20")
        XCTAssertEqual(DatesHMPro.jour("1/2/2027"), "2027-02-01")
        XCTAssertEqual(DatesHMPro.jour("2026-11-22"), "2026-11-22")
        XCTAssertNil(DatesHMPro.jour(""))
        XCTAssertNil(DatesHMPro.jour("32/11/2026"))
        XCTAssertNil(DatesHMPro.jour("demain"))
        let paris = TimeZone(secondsFromGMT: 3600)!
        let d = Date(timeIntervalSince1970: 1_796_283_735)        // 2026-12-03 07:42:15 UTC
        XCTAssertEqual(DatesHMPro.horodatage(d, fuseau: paris), "2026-12-03T08:42:15+01:00")
        XCTAssertEqual(DatesHMPro.jour(d, fuseau: paris), "2026-12-03")
    }

    // MARK: - JSON attendu

    private func commande(id: String = "8F1C2D3E-0000-4000-8000-000000000001") -> Commande {
        let l = [Commande.Ligne(epreuve: "12", nomEpreuve: "Amateur 1", dossard: "45", cheval: "URIEL DU BOIS", remise: true),
                 Commande.Ligne(epreuve: "14", nomEpreuve: "Amateur 2", dossard: "46", cheval: "VANILLE", remise: nil),
                 Commande.Ligne(epreuve: "15", nomEpreuve: "Amateur 3", dossard: "45", cheval: "URIEL DU BOIS", remise: nil)]
        return Commande(id: id, concours: "202611001", nomConcours: "Concours Test · 20-22/11/2026", nom: "MARTIN", prenom: "Léa",
                        lignes: l, prix: 130, telephone: "0600000000", mail: "lea@example.com", reglement: .especes,
                        statut: .enCours, creeeLe: Date(timeIntervalSince1970: 1_796_283_735),
                        majLe: Date(timeIntervalSince1970: 1_796_283_800), par: "Mac")
    }

    func testJSONCommande() {
        let listing = ListingConcours(id: "202611001", nom: "Concours Test", debut: "20/11/2026", fin: "22/11/2026", couples: [])
        let m = MessagesHMPro.commande(commande(), stand: "Remorque 1", listing: listing)
        XCTAssertEqual(m["id"] as? String, "8F1C2D3E-0000-4000-8000-000000000001")
        XCTAssertEqual(m["stand"] as? String, "Remorque 1")
        XCTAssertEqual(m["concoursCle"] as? String, "202611001")
        XCTAssertEqual(m["nomConcours"] as? String, "Concours Test")
        XCTAssertEqual(m["debut"] as? String, "2026-11-20")
        XCTAssertEqual(m["fin"] as? String, "2026-11-22")
        XCTAssertEqual(m["prenom"] as? String, "Léa")
        XCTAssertEqual(m["nom"] as? String, "MARTIN")
        XCTAssertEqual(m["mail"] as? String, "lea@example.com")
        XCTAssertEqual(m["telephone"] as? String, "0600000000")
        XCTAssertEqual(m["chevaux"] as? [String], ["URIEL DU BOIS", "VANILLE"])
        XCTAssertEqual(m["prix"] as? Double, 130)
        XCTAssertEqual(m["reglement"] as? String, "Espèces")
        XCTAssertEqual(m["statut"] as? String, "En cours")
        XCTAssertEqual(m["par"] as? String, "Mac")
        XCTAssertEqual(m["supprimee"] as? Bool, false)
        XCTAssertNotNil(DatesHMPro.iso(m["creeeLe"] as? String))
        XCTAssertNotNil(DatesHMPro.iso(m["majLe"] as? String))
        XCTAssertNil(m["t"])                                          // la date d'envoi est posée à l'envoi
        // supprimée : majLe = date de la suppression
        let s = MessagesHMPro.commande(commande(), stand: "R1", listing: nil, supprimee: true, majLe: Date(timeIntervalSince1970: 1_796_290_000))
        XCTAssertEqual(s["supprimee"] as? Bool, true)
        XCTAssertEqual(DatesHMPro.iso(s["majLe"] as? String), Date(timeIntervalSince1970: 1_796_290_000))
        // sans listing : nom de la commande, jour de la commande
        XCTAssertEqual(s["nomConcours"] as? String, "Concours Test · 20-22/11/2026")
        XCTAssertEqual(s["debut"] as? String, DatesHMPro.jour(Date(timeIntervalSince1970: 1_796_283_735)))
    }

    func testJSONStandEtCloture() throws {
        let s = MessagesHMPro.stand(stand: "Remorque 1", concoursCle: "202611001", nomConcours: "Concours Test",
                                    version: "2026.12.03 · abc1234", photosRecues: 1452, enAttente: 3)
        XCTAssertEqual(s["infos"] as? [String: Int], ["photos reçues": 1452, "en attente": 3])
        XCTAssertEqual(s["version"] as? String, "2026.12.03 · abc1234")
        let c = MessagesHMPro.cloture(stand: "Remorque 1", cle: "202611001", nom: "Concours Test", debut: "20/11/2026",
                                      fin: "22/11/2026", nomGalerie: "AUTOCODE_CONCOURS TEST")
        XCTAssertEqual(c["debut"] as? String, "2026-11-20")
        XCTAssertEqual(c["fin"] as? String, "2026-11-22")
        XCTAssertEqual(c["nomGalerie"] as? String, "AUTOCODE_CONCOURS TEST")
        XCTAssertEqual(c["concoursCle"] as? String, "202611001")
        // date d'envoi ajoutée, avec fuseau
        let d = try JSONSerialization.jsonObject(with: MessagesHMPro.dater(c)) as! [String: Any]
        let t = try XCTUnwrap(DatesHMPro.iso(d["t"] as? String))
        XCTAssertLessThan(abs(t.timeIntervalSinceNow), 5)
    }

    func testRequeteEtReponses() throws {
        let k = Data(repeating: 9, count: 32).base64EncodedString()
        let c = try ClientHMPro(adresse: "pro.example.fr/", jeton: "jeton-test", cle: k)
        let r = try c.requete("commande", contenu: ["id": "abcdef"])
        XCTAssertEqual(r.url?.absoluteString, "https://pro.example.fr/api/interne/groompix/commande")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Bearer jeton-test")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let o = try ChiffreHMPro.ouvrirCorps(try XCTUnwrap(r.httpBody), cle: cle9)
        XCTAssertEqual(o["id"] as? String, "abcdef")
        XCTAssertNotNil(o["t"])

        XCTAssertThrowsError(try ClientHMPro(adresse: "x", jeton: "j", cle: "court")) { XCTAssertEqual($0 as? ErreurHMPro, .cleInvalide) }
        XCTAssertThrowsError(try ClientHMPro(adresse: "x", jeton: "", cle: k)) { XCTAssertEqual($0 as? ErreurHMPro, .pasRegle) }

        // 200 scellée
        let ok = try ChiffreHMPro.corps(Data(#"{"ok":true,"etat":"nouvelle"}"#.utf8), cle: cle9)
        XCTAssertEqual(try ClientHMPro.lireReponse(code: 200, corps: ok, cle: cle9)["etat"] as? String, "nouvelle")
        // 200 avec une autre clé
        let autre = try ChiffreHMPro.corps(Data("{}".utf8), cle: SymmetricKey(data: Data(repeating: 1, count: 32)))
        XCTAssertThrowsError(try ClientHMPro.lireReponse(code: 200, corps: autre, cle: cle9)) { XCTAssertEqual($0 as? ErreurHMPro, .cleDifferente) }
        // 401 en clair
        XCTAssertThrowsError(try ClientHMPro.lireReponse(code: 401, corps: Data(#"{"erreur":"non autorisé"}"#.utf8), cle: cle9)) {
            XCTAssertEqual($0 as? ErreurHMPro, .jetonRefuse)
        }
        // 400 en clair : HM Pro n'a pas pu ouvrir le message
        XCTAssertThrowsError(try ClientHMPro.lireReponse(code: 400, corps: Data(#"{"erreur":"message illisible (clé différente ou contenu modifié)"}"#.utf8), cle: cle9)) {
            XCTAssertEqual($0 as? ErreurHMPro, .cleDifferente)
        }
        // 422 scellée : contenu refusé pour de bon
        let refus = try ChiffreHMPro.corps(Data(#"{"erreur":"contenu invalide","details":["debut : Invalid"]}"#.utf8), cle: cle9)
        XCTAssertThrowsError(try ClientHMPro.lireReponse(code: 422, corps: refus, cle: cle9)) { e in
            XCTAssertTrue((e as? ErreurHMPro)?.definitif == true)
            XCTAssertTrue(e.localizedDescription.contains("debut"))
        }
        XCTAssertFalse(ErreurHMPro.reseau("hors ligne").definitif)
    }

    // MARK: - File d'attente

    private func message(_ cle: String, _ v: Int, concours: String = "C1") throws -> MessageHMPro {
        try MessageHMPro(route: cle.hasPrefix("cloture") ? "cloture" : "commande", cle: cle, concoursCle: concours, contenu: ["v": v])
    }

    func testFileOrdreEtDedoublonnage() throws {
        let f = FileHMPro(fichier: dossier.appendingPathComponent("file.json"))
        f.ajouter(try message("commande-a", 1))
        f.ajouter(try message("commande-b", 1))
        f.ajouter(try message("commande-a", 2))           // nouvelle version de a : remplace l'ancienne, en fin de file
        f.ajouter(try message("cloture-C1", 1))
        XCTAssertEqual(f.tous.map(\.cle), ["commande-b", "commande-a", "cloture-C1"])
        XCTAssertEqual(f.tous[1].dictionnaire["v"] as? Int, 2)
        XCTAssertEqual(f.enAttente(concours: "C1"), 3)
        XCTAssertEqual(f.enAttente(concours: "C1", route: "commande"), 2)
        XCTAssertEqual(f.enAttente(concours: "C2"), 0)
    }

    func testFileRepriseApresRedemarrage() throws {
        let u = dossier.appendingPathComponent("file.json")
        let f = FileHMPro(fichier: u)
        f.ajouter(try message("commande-a", 1))
        f.ajouter(try message("commande-b", 1))
        let g = FileHMPro(fichier: u)                      // l'app relancée : la file est toujours là
        XCTAssertEqual(g.tous.map(\.cle), ["commande-a", "commande-b"])
        let m = try XCTUnwrap(g.prochain())
        XCTAssertEqual(m.cle, "commande-a")
        g.retirer(m)
        XCTAssertEqual(FileHMPro(fichier: u).tous.map(\.cle), ["commande-b"])
    }

    func testFilePauseApresEchecEtVersionPlusRecente() throws {
        let f = FileHMPro(fichier: dossier.appendingPathComponent("file.json"))
        f.ajouter(try message("commande-a", 1))
        let enEnvoi = try XCTUnwrap(f.prochain())
        let t0 = Date()
        f.echec(maintenant: t0)
        XCTAssertNil(f.prochain(maintenant: t0.addingTimeInterval(10)))       // pause de 30 s
        XCTAssertNotNil(f.prochain(maintenant: t0.addingTimeInterval(31)))
        // pendant l'envoi, une version plus récente arrive : l'ancienne réussie ne l'efface pas
        f.ajouter(try message("commande-a", 2))
        f.retirer(enEnvoi)
        XCTAssertEqual(f.tous.count, 1)
        XCTAssertEqual(f.tous[0].dictionnaire["v"] as? Int, 2)
        f.echec()
        f.reprendre()
        XCTAssertNotNil(f.prochain())
    }

    func testDelaisDeplusEnPlusEspaces() {
        XCTAssertEqual(FileHMPro.delai(echecs: 0), 0)
        XCTAssertEqual(FileHMPro.delai(echecs: 1), 30)
        XCTAssertEqual(FileHMPro.delai(echecs: 2), 60)
        XCTAssertEqual(FileHMPro.delai(echecs: 3), 120)
        XCTAssertEqual(FileHMPro.delai(echecs: 5), 480)
        XCTAssertEqual(FileHMPro.delai(echecs: 6), 600)                     // 10 min au plus
        XCTAssertEqual(FileHMPro.delai(echecs: 50), 600)
    }
}
