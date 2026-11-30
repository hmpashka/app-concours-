import Foundation

// « Au bureau » à plusieurs Mac (HUGO 29/11/2026 : « comment se synchronisent les différents Mac si la lecture du
// NAS a été faite sur un autre ? ») : le Mac qui a lu un concours dépose une FICHE dans un dossier partagé
// (par défaut « Index Groom Pix », à côté du dossier de l'année sur le NAS — jamais DANS les archives, qui ne sont
// jamais modifiées). Un autre Mac qui ne connaît pas encore ce concours reprend la fiche au lieu de relire les photos :
// chaque photo de la fiche entre dans son index avec sa taille et sa date, la lecture normale qui suit la voit
// « déjà lue » et ne lit que ce qui a changé depuis.
//
// Une fiche par concours : « <partage>/<dossier de l'année>/<concours>.fiche-groompix » (liste binaire : fiches des
// photos + vignettes, environ 15 Mo pour 1 500 photos) et « .signature » à côté (petit texte, pour savoir sans tout
// relire si la fiche est à jour).

struct FicheConcoursPartagee: Codable {
    var version = 1
    var concours: String
    var signature: String
    var faitePar: String
    var le: Date
    var photos: [LigneIndexPartagee]
}

public enum PartageIndex {
    static let extensionFiche = "fiche-groompix"

    /// Dossier partagé de l'année : « <partage>/<CONCOURS 2026> ».
    static func dossier(_ partage: URL, archive a: ArchiveAnnee) -> URL {
        partage.appendingPathComponent(a.url.lastPathComponent, isDirectory: true)
    }

    static func fiche(_ partage: URL, archive a: ArchiveAnnee, concours: String) -> URL {
        dossier(partage, archive: a).appendingPathComponent(nomFichier(concours) + "." + extensionFiche)
    }

    static func fichierSignature(_ partage: URL, archive a: ArchiveAnnee, concours: String) -> URL {
        dossier(partage, archive: a).appendingPathComponent(nomFichier(concours) + ".signature")
    }

    /// Le nom du dossier du concours, sans « / » ni « : » (interdits dans un nom de fichier).
    static func nomFichier(_ concours: String) -> String {
        concours.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
    }

    /// Reprend la fiche d'un concours que ce Mac ne connaît pas encore. Rend le nombre de photos reprises.
    @discardableResult
    static func reprendre(_ index: IndexArchives, partage: URL, archive a: ArchiveAnnee, concours: String, passe: Int64) -> Int {
        guard index.nombrePhotos(archive: a.id, concours: concours) == 0 else { return 0 }
        let u = fiche(partage, archive: a, concours: concours)
        guard let d = try? Data(contentsOf: u),
              let f = try? PropertyListDecoder().decode(FicheConcoursPartagee.self, from: d), f.version == 1 else { return 0 }
        var n = 0
        index.debut()
        defer { index.fin() }
        for p in f.photos {
            // une fiche ne parle que de son concours (jamais d'un autre dossier de l'archive)
            guard p.chemin.split(separator: "/").first.map(String.init) == concours else { continue }
            var lu = LecturePhoto()
            lu.prise = p.prise.map { Date(timeIntervalSince1970: $0) }
            lu.motsCles = p.mots
            lu.copyright = p.copyright
            lu.code = p.code
            guard let id = index.enregistrer(archive: a.id, chemin: p.chemin, taille: p.taille, modif: p.modif, lu: lu,
                                             vignette: false, passe: passe) else { continue }
            if let v = p.vignette {
                let cible = index.urlVignette(archive: a.id, id: id)
                try? FileManager.default.createDirectory(at: cible.deletingLastPathComponent(), withIntermediateDirectories: true)
                if (try? v.write(to: cible, options: .atomic)) != nil { index.marquerVignette(id) }
            }
            n += 1
            if n % 500 == 0 { index.fin(); index.debut() }
        }
        return n
    }

    /// Dépose (ou met à jour) la fiche de chaque concours de l'archive dont l'index a changé depuis la dernière fiche.
    /// Écrite sous un nom provisoire puis renommée : un autre Mac ne lit jamais une fiche à moitié écrite.
    /// `seulement` : un seul concours (déposé dès que sa lecture est finie, sans attendre la fin de l'année).
    static func deposer(_ index: IndexArchives, partage: URL, archive a: ArchiveAnnee, nomDuMac: String, seulement: String? = nil) -> Int {
        let fm = FileManager.default
        let d = dossier(partage, archive: a)
        do { try fm.createDirectory(at: d, withIntermediateDirectories: true) } catch { return 0 }
        var deposees = 0
        for concours in seulement.map({ [$0] }) ?? index.concours(archive: a.id) {
            let signature = index.signaturePartage(archive: a.id, concours: concours)
            let fSig = fichierSignature(partage, archive: a, concours: concours)
            if (try? String(contentsOf: fSig, encoding: .utf8)) == signature { continue }
            let fiche = FicheConcoursPartagee(concours: concours, signature: signature, faitePar: nomDuMac, le: Date(),
                                              photos: index.lignesPartage(archive: a.id, concours: concours))
            let e = PropertyListEncoder()
            e.outputFormat = .binary
            guard let donnees = try? e.encode(fiche) else { continue }
            let cible = self.fiche(partage, archive: a, concours: concours)
            let provisoire = d.appendingPathComponent("." + cible.lastPathComponent + ".part")
            do {
                try donnees.write(to: provisoire)
                if fm.fileExists(atPath: cible.path) { _ = try fm.replaceItemAt(cible, withItemAt: provisoire) }
                else { try fm.moveItem(at: provisoire, to: cible) }
                try signature.write(to: fSig, atomically: true, encoding: .utf8)
                deposees += 1
            } catch {
                try? fm.removeItem(at: provisoire)
            }
        }
        return deposees
    }

    /// Les années déjà partagées par les autres Mac (noms des dossiers de l'année dans le dossier partagé).
    public static func anneesPartagees(_ partage: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: partage.path)) ?? [])
            .filter { !$0.hasPrefix(".") }
            .sorted()
    }
}
