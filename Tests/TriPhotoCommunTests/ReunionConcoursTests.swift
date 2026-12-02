import XCTest
@testable import TriPhotoCommun

/// Plusieurs concours le même jour (HUGO 02/12/2026) : l'Amateur garde ses numéros, le 2e fichier +100, le 3e +200.
final class ReunionConcoursTests: XCTestCase {
    func concours(_ nom: String, _ eps: [(String, String, [(String, String, String)])]) -> Concours {
        Concours(numero: nom, nom: nom, format: .sif, epreuves: eps.map { n, nomEp, engs in
            Epreuve(numero: n, nom: nomEp, engages: engs.map { Engage(dossard: $0.0, cavalier: $0.1, cheval: $0.2) })
        })
    }

    func testDecaler() {
        XCTAssertEqual(ReunionConcours.decaler("5", de: 0), "5")
        XCTAssertEqual(ReunionConcours.decaler("5", de: 100), "105")
        XCTAssertEqual(ReunionConcours.decaler("05", de: 200), "205")
        XCTAssertEqual(ReunionConcours.decaler("5A", de: 100), "105A")
        XCTAssertEqual(ReunionConcours.decaler("12", de: 300), "312")
    }

    func testReunir() throws {
        let amateur = concours("Amateur", [("1", "Amateur 3 Preparatoire", [("12", "Léa DURAND", "ULYSSE")])])
        let club = concours("Club", [("1", "Club 2 Preparatoire", [("12", "Paul MARTIN", "VANILLE")]),
                                     ("2", "Club 1 Grand Prix", [])])
        let hunter = concours("Hunter", [("1", "Hunter Club 1", [])])
        let c = try XCTUnwrap(ReunionConcours.reunir([amateur, club, hunter]))
        XCTAssertEqual(c.epreuves.map(\.numero), ["1", "101", "102", "201"])
        XCTAssertEqual(c.epreuves.map(\.numeroOrigine), ["1", "1", "2", "1"])
        XCTAssertEqual(c.epreuves.map { $0.nomConcours ?? "" }, ["Amateur", "Club", "Club", "Hunter"])
        // un code #101_12 donne bien le couple du Club, #01_12 celui de l'Amateur
        XCTAssertEqual(c.couple(pour: CodePassage(epreuve: "101", dossard: "12"))?.cheval, "VANILLE")
        XCTAssertEqual(c.couple(pour: CodePassage(epreuve: "01", dossard: "12"))?.cheval, "ULYSSE")
        XCTAssertTrue(ReunionConcours.estAmateur(amateur))
        XCTAssertFalse(ReunionConcours.estAmateur(club))
        // un seul fichier : rien ne change
        XCTAssertEqual(ReunionConcours.reunir([club])?.epreuves.map(\.numero), ["1", "2"])
        XCTAssertNil(TraducteurEpreuves(concours: ReunionConcours.reunir([club])))
    }

    func testTraduirePassagesHMTiming() throws {
        let amateur = concours("Amateur", [("1", "Amateur 3", [("12", "Léa DURAND", "ULYSSE"), ("20", "Marc LEROY", "ZEUS")])])
        let club = concours("Club", [("1", "Club 2", [("12", "Paul MARTIN", "VANILLE"), ("30", "Eva ROUX", "ARES")]),
                                     ("3", "Club 1", [("7", "Jo BLANC", "IRIS")])])
        let c = try XCTUnwrap(ReunionConcours.reunir([amateur, club]))
        let t = try XCTUnwrap(TraducteurEpreuves(concours: c))
        let ps = [
            Passage(source: "Piste 2", epreuve: "1", dossard: "30", depart: 100),                     // Club seul
            Passage(source: "Piste 2", epreuve: "1", dossard: "12", cheval: "Vanille", depart: 200),  // dossard des deux : cheval
            Passage(source: "Piste 2", epreuve: "1", dossard: "55", depart: 300),                     // inconnu : même piste avant
            Passage(source: "Piste 1", epreuve: "1", dossard: "20", depart: 150),                     // Amateur seul
            Passage(source: "Piste 1", epreuve: "1", dossard: "12", cheval: "ULYSSE", depart: 250),
            Passage(source: "Piste 3", epreuve: "3", dossard: "7", depart: 50),                       // un seul possible
            Passage(source: "H&C", epreuve: "101", dossard: "30", depart: 60),                        // déjà au numéro de l'app
        ]
        XCTAssertEqual(t.traduire(ps).map(\.epreuve), ["101", "101", "101", "1", "1", "103", "101"])
    }

    func testReunirEngages() {
        let a = [EpreuveEngages(numero: "1", nom: "A", date: "", engages: [LigneEngage(epreuve: "1", nomEpreuve: "A", date: "", dossard: "4", nom: "X", prenom: "Y")])]
        let b = [EpreuveEngages(numero: "2", nom: "B", date: "", engages: [LigneEngage(epreuve: "2", nomEpreuve: "B", date: "", dossard: "5", nom: "Z", prenom: "W")])]
        let r = ReunionConcours.reunir(engages: [a, b])
        XCTAssertEqual(r.map(\.numero), ["1", "102"])
        XCTAssertEqual(r[1].engages[0].epreuve, "102")
    }
}

final class LecteurExcelTests: XCTestCase {
    func testXLSXAvecTitres() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "hunter-essai", withExtension: "xlsx", subdirectory: "Donnees"))
        let c = try LecteurExcel.lire(fichier: url)
        XCTAssertEqual(c.format, .excel)
        XCTAssertEqual(c.epreuves.map(\.numero), ["1", "2"])
        XCTAssertEqual(c.epreuves[0].nom, "Hunter Club 1")
        XCTAssertEqual(c.epreuves[0].date, "2026-12-06")
        XCTAssertEqual(c.epreuves[0].heure, "13:00")
        XCTAssertEqual(c.epreuves[0].piste, "Piste 2")
        XCTAssertEqual(c.epreuves[0].engages.map(\.dossard), ["12", "15"])
        XCTAssertEqual(c.epreuves[0].engages[0].cavalier, "Léa DURAND")
        XCTAssertEqual(c.epreuves[0].engages[0].cheval, "Ulysse du Bois")
        let e = try LecteurExcel.lireEngages(fichier: url)
        XCTAssertEqual(e[1].engages[0].nom, "PETIT")
        XCTAssertEqual(e[1].date, "06/12/2026")
    }

    func testSansTitresCommeLeFichierDAttribution() {
        let t = """
        80;Divers;06/12/2026;00;;;;;;;;;;;;;;
        1;Club 2 Preparatoire DIM;06/12/2026;00;Inconnu;;;;;;;;;;;;;
        1;Club 2 Preparatoire DIM;06/12/2026;12;DURAND;Léa;Cavalier;;;Club X;ULYSSE;Cheval / Poney Titulaire;;9 ans;Hongre;Bai;SF;
        1;Club 2 Preparatoire DIM;06/12/2026;99;Remise des prix;;;;;;;;;;;;;
        """
        let l = LecteurExcel.analyser(LecteurExcel.lireCSV(t))
        let avecDossard = l.filter { !$0.dossard.isEmpty }
        XCTAssertEqual(avecDossard.count, 1)
        XCTAssertEqual(avecDossard[0].nom, "DURAND")
        XCTAssertEqual(avecDossard[0].cheval, "ULYSSE")
        XCTAssertEqual(avecDossard[0].club, "Club X")
        XCTAssertEqual(avecDossard[0].date, "2026-12-06")
    }

    /// Même forme que « LISTING VIERGE.xlsx » de HUGO : titres de l'export FFE en ligne 8 qui ne collent pas aux
    /// données, puis n° ; nom de l'épreuve ; date ; dossard ; cavalier ; club ; cheval ; coach (noms inventés).
    func testListingViergeDeHugo() {
        let t = """
        Liste des engagés:
        UN LIEU - concours N° 1
        ;Cavalier(ère);;;;;;;Cheval / Poney
        N° Epr;Nom;Date;Dép.;Nom;Prénom;Rôle;Num Licence;Club;CRE;Nom;Rôle;Num Sire;Âge;Sexe;Robe;Race;Etat
        1;CSO CLUB 3;;1;ALICE DUPONT;ECURIE TEST (18);SNOOPY;JEAN COACH
        1;CSO CLUB 3;;2;BOB MARTIN;ECURIE TEST (18);ROSA;JEAN COACH
        9;Hunter Club 3;;14;CHLOE PETIT;CENTRE X (45);IRIS;ANNE COACH
        """
        let l = LecteurExcel.analyser(LecteurExcel.lireCSV(t))
        XCTAssertEqual(l.map(\.epreuve), ["1", "1", "9"])
        XCTAssertEqual(l.map(\.dossard), ["1", "2", "14"])
        XCTAssertEqual(l[0].cavalier, "ALICE DUPONT")
        XCTAssertEqual(l[0].cheval, "SNOOPY")
        XCTAssertEqual(l[2].club, "CENTRE X (45)")
        XCTAssertEqual(l[2].nomEpreuve, "Hunter Club 3")
        XCTAssertEqual(Engage(dossard: "1", cavalier: l[0].cavalier, cheval: l[0].cheval).motsCles, ["Alice DUPONT", "SNOOPY"])
    }

    /// Les fichiers d'attribution (début et fin) se font aussi depuis l'Excel, comme depuis le XML.
    func testFichiersDAttributionDepuisExcel() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("listing-essai-\(UUID().uuidString).csv")
        try Data("""
        N° Epr;Nom;Date;Dép.;Nom;Prénom
        1;CSO CLUB 3;06/12/2026;1;ALICE DUPONT;ECURIE TEST (18);SNOOPY;JEAN COACH
        2;Hunter Club 3;06/12/2026;14;CHLOE PETIT;CENTRE X (45);IRIS;ANNE COACH
        """.utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let eps = ReunionConcours.reunir(engages: [try LecteurExcel.lireEngages(fichier: url)])
        let debut = FichierEngages.debut(eps)
        XCTAssertTrue(debut.contains("1;CSO CLUB 3 DIM;06/12/2026;1;DUPONT;Alice;Cavalier;;;ECURIE TEST 18;SNOOPY;"), debut)
        XCTAssertTrue(debut.contains("2;Hunter Club 3 DIM;06/12/2026;14;PETIT;Chloe;"), debut)
        let fin = FichierEngages.cloture(eps, terrain: [])
        XCTAssertTrue(fin.hasPrefix("TYPE;CHP1"))
        XCTAssertTrue(fin.contains("HMV;1;CSO CLUB 3 DIM;"))
    }

    func testColonnes() {
        XCTAssertEqual(LecteurExcel.colonne("N° Épreuve"), .epreuve)
        XCTAssertEqual(LecteurExcel.colonne("Nom de l'épreuve"), .nomEpreuve)
        XCTAssertEqual(LecteurExcel.colonne("Dossard"), .dossard)
        XCTAssertEqual(LecteurExcel.colonne("Prénom"), .prenom)
        XCTAssertEqual(LecteurExcel.colonne("Cavalier"), .cavalier)
        XCTAssertEqual(LecteurExcel.colonne("Nom cavalier"), .nom)
        XCTAssertEqual(LecteurExcel.colonne("Cheval"), .cheval)
        XCTAssertEqual(LecteurExcel.colonne("Équidé"), .cheval)
    }
}
