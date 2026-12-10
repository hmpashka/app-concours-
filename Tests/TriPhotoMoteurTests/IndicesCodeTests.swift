import XCTest
@testable import TriPhotoMoteur

/// Décision « photo de code » à partir des indices (refonte HUGO 06/12/2026).
final class IndicesCodeTests: XCTestCase {
    private func vide() -> IndicesCode {
        var i = IndicesCode()
        i.avantIsole = true
        i.sujet = 0.05
        i.cielPlafond = 0.6
        i.apresVues = 5
        i.apresMemeCode = 1
        return i
    }

    func testPhotoIsoleeEtVideEstProposee() {
        XCTAssertTrue(vide().estCode)
    }

    func testCodeDejaVuAvantJamaisPropose() {
        var i = vide()
        i.avantIsole = false
        i.memoire = 0.99
        XCTAssertFalse(i.estCode)
    }

    func testChevalVuPasPropose() {
        var i = vide()
        i.sujet = 0.8
        XCTAssertFalse(i.estCode)
        i.sujet = 0.05
        i.humain = true
        XCTAssertFalse(i.estCode)
    }

    func testBeaucoupDePhotosApresAvecLeMemeCode() {
        var i = vide()
        i.apresMemeCode = 4
        XCTAssertFalse(i.estCode, "début d'un nouveau cavalier, pas une photo de code")
        i.memoire = 0.9
        XCTAssertTrue(i.estCode, "la Mémoire très sûre d'elle l'emporte")
    }

    func testMemoireQuiDitNon() {
        var i = vide()
        i.memoire = 0.1
        XCTAssertFalse(i.estCode)
    }

    func testMemoireSureSansAutreIndice() {
        var i = IndicesCode()
        i.avantIsole = true
        i.memoire = 0.75
        i.sujet = 0.9                         // Apple se trompe : la Mémoire, apprise sur les vrais manèges, l'emporte
        XCTAssertTrue(i.estCode)
    }

    func testPanneauOuTetiere() {
        var i = IndicesCode()
        i.avantIsole = true
        i.sujet = 0.9                         // le cheval est dans la photo (têtière)
        i.numeroLu = true
        i.apresVues = 5
        i.apresMemeCode = 0
        XCTAssertTrue(i.estCode)
        XCTAssertTrue(i.texte.contains("numéro du dossard lu"))
    }

    func testPremierePhotoDunCavalierAvecSonNumero() {
        var i = IndicesCode()
        i.avantIsole = true
        i.sujet = 0.9
        i.numeroLu = true                     // numéro sur le tapis de la 1re photo du cavalier
        i.apresVues = 5
        i.apresMemeCode = 5
        i.memoire = 0.9
        XCTAssertFalse(i.estCode, "suivie de photos au même code : photo normale")
    }

    func testCodePasChangeSurLeBoitier() {
        var i = IndicesCode()
        i.memeCode = true
        i.memoire = 0.08
        XCTAssertFalse(i.estCode, "code pas changé : Mémoire à 15 % au moins")
        i.memoire = 0.17
        XCTAssertTrue(i.estCode)
        i.codeLu = "#01_05"
        XCTAssertTrue(i.texte.contains("#01_05"))
    }

    func testEtiquettesCielEnMotsEntiers() {
        XCTAssertTrue(DetecteurCode.estVide("sky"))
        XCTAssertTrue(DetecteurCode.estVide("cloudy"))
        XCTAssertTrue(DetecteurCode.estVide("ceiling"))
        XCTAssertFalse(DetecteurCode.estVide("sunlight"))
        XCTAssertFalse(DetecteurCode.estVide("daylight"))
        XCTAssertFalse(DetecteurCode.estVide("skyscraper"))
    }

    func testEtiquettesSujetEnMotsEntiers() {
        XCTAssertTrue(DetecteurCode.estSujet("horse"))
        XCTAssertTrue(DetecteurCode.estSujet("horses"))
        XCTAssertTrue(DetecteurCode.estSujet("people"))
        XCTAssertFalse(DetecteurCode.estSujet("personal_computer"))
        XCTAssertFalse(DetecteurCode.estSujet("outrider"))
    }

    func testTexteEnClair() {
        XCTAssertTrue(vide().texte.contains("code différent des photos d'avant"))
        XCTAssertTrue(vide().texte.contains("Mémoire pas encore prête"))
    }
}
