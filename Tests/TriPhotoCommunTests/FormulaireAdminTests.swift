import XCTest
@testable import TriPhotoCommun

/// Formulaire « Modifier la commande » de l'admin du stand (Sonata) : lu comme un navigateur, seuls statut, paiement
/// et commentaire changent (noms inventés).
final class FormulaireAdminTests: XCTestCase {
    let page = """
    <html><body>
    <form role="search" action="/admin/search" method="get"><input name="q" value=""></form>
    <form action="/admin/app/order-order/1234/edit?uniqid=s65f0a&amp;subclass=" method="POST" enctype="multipart/form-data">
      <input type="hidden" id="s65f0a__token" name="s65f0a[_token]" value="abc&quot;123">
      <select id="s65f0a_user" name="s65f0a[user]" class="form-control">
        <option value=""></option>
        <option value="17" selected="selected">Jeanne TESTEUR</option>
        <option value="18">Paul ESSAI</option>
      </select>
      <select name="s65f0a[status]">
        <option value="1" selected>Nouvelle commande</option>
        <option value="2">Commande payée</option>
        <option value="3">En attente de paiement</option>
      </select>
      <input type="text" name="s65f0a[totalPrice]" value="130,00">
      <input type="text" name="s65f0a[discount]" value="">
      <input type="text" name="s65f0a[totalDiscountedPrice]" value="130,00">
      <select name="s65f0a[payment]"><option value=""></option><option value="1">CB</option><option value="2">ES</option><option value="3">ORGA</option></select>
      <textarea name="s65f0a[comment]">
    Pack ROCKY &amp; CO</textarea>
      <input type="checkbox" name="s65f0a[envoye]" value="1">
      <button type="submit" name="btn_update_and_edit">Mettre à jour</button>
    </form></body></html>
    """

    func testLecture() throws {
        let f = try XCTUnwrap(FormulaireAdmin.lire(html: page))
        XCTAssertEqual(f.uniqid, "s65f0a")
        XCTAssertEqual(f.action, "/admin/app/order-order/1234/edit?uniqid=s65f0a&subclass=")
        XCTAssertEqual(f.valeur("_token"), "abc\"123")
        XCTAssertEqual(f.valeur("user"), "17")
        XCTAssertEqual(f.valeur("status"), "1")
        XCTAssertEqual(f.valeur("payment"), "")
        XCTAssertEqual(f.valeur("comment"), "Pack ROCKY & CO")
        XCTAssertNil(f.valeur("envoye"))              // case pas cochée : pas envoyée
        XCTAssertEqual(f.verdict, .aEcrire)
    }

    func testPayeeEnEspeces() throws {
        let f = try XCTUnwrap(FormulaireAdmin.lire(html: page))
        let l = f.payee(.especes, note: "Payée en espèces sur l'iPad 130,00 €")
        let d = Dictionary(l.map { ($0.nom, $0.valeur) }, uniquingKeysWith: { a, _ in a })
        XCTAssertEqual(d["s65f0a[status]"], "2")
        XCTAssertEqual(d["s65f0a[payment]"], "2")
        XCTAssertEqual(d["s65f0a[user]"], "17")         // le reste ne bouge pas
        XCTAssertEqual(d["s65f0a[totalDiscountedPrice]"], "130,00")
        XCTAssertEqual(d["s65f0a[comment]"], "Pack ROCKY & CO\nPayée en espèces sur l'iPad 130,00 €")
        XCTAssertEqual(l.count, f.champs.count)
    }

    func testDejaPayeeOuAnnulee() throws {
        let payee = page.replacingOccurrences(of: "<option value=\"1\" selected>", with: "<option value=\"1\">")
            .replacingOccurrences(of: "<option value=\"2\">Commande payée", with: "<option value=\"2\" selected>Commande payée")
        XCTAssertEqual(FormulaireAdmin.lire(html: payee)?.verdict, .dejaPayee)
        let annulee = page.replacingOccurrences(of: "<option value=\"3\">En attente", with: "<option value=\"4\" selected>Annulée</option><option value=\"3\">En attente")
            .replacingOccurrences(of: "<option value=\"1\" selected>", with: "<option value=\"1\">")
        if case .interdit = FormulaireAdmin.lire(html: annulee)?.verdict {} else { XCTFail("une commande annulée ne doit pas être touchée") }
    }

    func testPackDeLAdmin() {
        let c = LecteurAdminStand.CommandeAdmin(numero: "1234", date: Date(), client: "Jeanne TESTEUR", mail: "", telephone: "",
                                                montant: 130, commentaire: "", statut: "1", paiement: "")
        let p = PackAEncaisser(c)
        XCTAssertEqual(p.id, "admin-1234")
        XCTAssertEqual(p.serveur, true)
        XCTAssertEqual(p.prix, 130)
    }
}
