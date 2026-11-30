import Foundation

// « On peut faire un truc pour importer une config FileZilla ? » (HUGO, 29/11/2026) : lit le fichier exporté par
// FileZilla (Fichier › Exporter…, ou son sitemanager.xml) et remplit la connexion de la galerie en ligne.

/// Un site du gestionnaire de sites de FileZilla.
public struct SiteFileZilla: Sendable, Equatable, Identifiable {
    public var nom: String
    /// Dossier du gestionnaire (« Concours/Galeries »), vide à la racine.
    public var dossier: String
    public var hote: String
    public var port: Int
    public var protocole: ConfigGalerieEnLigne.Protocole
    public var identifiant: String
    /// Mot de passe en clair, nil si FileZilla l'a chiffré (mot de passe principal) ou ne l'a pas gardé.
    public var motDePasse: String?
    public var motDePasseChiffre: Bool
    /// Dossier distant par défaut (onglet Avancé), « /www/album ».
    public var dossierDistant: String

    public var id: String { dossier + "/" + nom }
    public var nomComplet: String { dossier.isEmpty ? nom : dossier + " › " + nom }
}

public enum ImportFileZilla {
    /// Tous les sites du fichier (export FileZilla ou sitemanager.xml).
    public static func lire(_ donnees: Data) -> [SiteFileZilla] {
        let p = Lecteur()
        let x = XMLParser(data: donnees)
        x.delegate = p
        x.parse()
        return p.sites
    }

    /// FileZilla : 0 = FTP (TLS explicite si possible), 1 = SFTP, 3 = FTPS implicite, 4 = FTP sur TLS explicite
    /// obligatoire, 6 = FTP simple (non sécurisé).
    static func protocole(_ code: Int) -> ConfigGalerieEnLigne.Protocole {
        switch code {
        case 1: return .sftp
        case 3: return .ftpsImplicite
        case 4: return .ftpsExplicite
        default: return .ftp
        }
    }

    /// « 1 0 3 www 5 album » → « /www/album » (type de serveur, longueur du préfixe, puis longueur + nom de chaque
    /// dossier : un nom peut contenir des espaces, c'est la longueur qui compte).
    static func dossierDistant(_ brut: String) -> String {
        var reste = Substring(brut.trimmingCharacters(in: .whitespaces))
        func nombre() -> Int? {
            reste = reste.drop { $0 == " " }
            let chiffres = reste.prefix { $0.isNumber }
            guard !chiffres.isEmpty, let n = Int(chiffres) else { return nil }
            reste = reste.dropFirst(chiffres.count)
            return n
        }
        guard nombre() != nil, let prefixe = nombre() else { return "" }
        if prefixe > 0 {                                // préfixe (serveurs non Unix) : ignoré
            reste = reste.drop { $0 == " " }
            reste = reste.dropFirst(prefixe)
        }
        var morceaux: [String] = []
        while let n = nombre() {
            if reste.first == " " { reste = reste.dropFirst() }
            morceaux.append(String(reste.prefix(n)))
            reste = reste.dropFirst(n)
        }
        return morceaux.isEmpty ? "" : "/" + morceaux.joined(separator: "/")
    }

    private final class Lecteur: NSObject, XMLParserDelegate {
        var sites: [SiteFileZilla] = []
        private var dossiers: [String] = []              // <Folder> imbriqués (leur nom est le texte avant le 1er élément)
        private var dansServeur = false
        private var champs: [String: String] = [:]
        private var encodagePass = ""
        private var texte = ""
        private var nomDossierEnAttente = false

        func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            if nomDossierEnAttente {
                // le texte lu jusqu'ici dans <Folder> est son nom
                dossiers[dossiers.count - 1] = texte.trimmingCharacters(in: .whitespacesAndNewlines)
                nomDossierEnAttente = false
            }
            switch element {
            case "Folder":
                dossiers.append("")
                nomDossierEnAttente = true
            case "Server":
                dansServeur = true
                champs = [:]
                encodagePass = ""
            case "Pass":
                encodagePass = attributes["encoding"] ?? ""
            default: break
            }
            texte = ""
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { texte += string }

        func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
            switch element {
            case "Folder":
                if !dossiers.isEmpty { dossiers.removeLast() }
                nomDossierEnAttente = false
            case "Server":
                dansServeur = false
                var mdp: String?
                var chiffre = false
                if let p = champs["Pass"] {
                    if encodagePass == "base64" {
                        mdp = Data(base64Encoded: p).flatMap { String(data: $0, encoding: .utf8) }
                    } else if encodagePass == "crypt" {
                        chiffre = true
                    } else {
                        mdp = p
                    }
                }
                let code = Int(champs["Protocol"] ?? "0") ?? 0
                let proto = ImportFileZilla.protocole(code)
                let nom = (champs["Name"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                sites.append(SiteFileZilla(
                    nom: nom.isEmpty ? (champs["Host"] ?? "site") : nom,
                    dossier: dossiers.filter { !$0.isEmpty }.joined(separator: " › "),
                    hote: (champs["Host"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                    port: Int(champs["Port"] ?? "") ?? proto.portParDefaut,
                    protocole: proto,
                    identifiant: champs["User"] ?? "",
                    motDePasse: mdp,
                    motDePasseChiffre: chiffre,
                    dossierDistant: ImportFileZilla.dossierDistant(champs["RemoteDir"] ?? "")))
            default:
                if dansServeur { champs[element] = texte.trimmingCharacters(in: .whitespacesAndNewlines) }
            }
            texte = ""
        }
    }
}
