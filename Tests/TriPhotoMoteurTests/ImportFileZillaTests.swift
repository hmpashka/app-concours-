import XCTest
@testable import TriPhotoMoteur

/// Import d'un site FileZilla (HUGO 29/11/2026).
final class ImportFileZillaTests: XCTestCase {
    func testExport() {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <FileZilla3 version="3.66.0" platform="mac">
          <Servers>
            <Folder expanded="1">Concours
              <Server>
                <Host>ftp.mon-site.fr</Host>
                <Port>21</Port>
                <Protocol>4</Protocol>
                <Type>0</Type>
                <User>hugo</User>
                <Pass encoding="base64">c2VjcmV0IDEyMw==</Pass>
                <Logontype>1</Logontype>
                <Name>Galerie live</Name>
                <RemoteDir>1 0 3 www 9 album web</RemoteDir>
              </Server>
            </Folder>
            <Server>
              <Host>sftp.autre.fr</Host>
              <Port>2222</Port>
              <Protocol>1</Protocol>
              <User>x</User>
              <Pass encoding="crypt" pubkey="abc">zzz</Pass>
              <Name>Autre</Name>
            </Server>
          </Servers>
        </FileZilla3>
        """
        let sites = ImportFileZilla.lire(Data(xml.utf8))
        XCTAssertEqual(sites.count, 2)
        XCTAssertEqual(sites[0].nom, "Galerie live")
        XCTAssertEqual(sites[0].dossier, "Concours")
        XCTAssertEqual(sites[0].hote, "ftp.mon-site.fr")
        XCTAssertEqual(sites[0].protocole, .ftpsExplicite)
        XCTAssertEqual(sites[0].motDePasse, "secret 123")
        XCTAssertEqual(sites[0].dossierDistant, "/www/album web")
        XCTAssertEqual(sites[1].protocole, .sftp)
        XCTAssertEqual(sites[1].port, 2222)
        XCTAssertNil(sites[1].motDePasse)
        XCTAssertTrue(sites[1].motDePasseChiffre)
        XCTAssertEqual(sites[1].dossier, "")
    }
}
