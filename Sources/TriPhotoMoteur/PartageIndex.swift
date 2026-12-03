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
        guard let f = lireFiche(fiche(partage, archive: a, concours: concours)) else { return 0 }
        return appliquer(f, index: index, archive: a, passe: passe)
    }

    static func lireFiche(_ u: URL) -> FicheConcoursPartagee? {
        guard let d = try? Data(contentsOf: u),
              let f = try? PropertyListDecoder().decode(FicheConcoursPartagee.self, from: d), f.version == 1 else { return nil }
        return f
    }

    /// Fait entrer une fiche dans l'index de ce Mac : les photos qu'il ne connaît pas, et celles que l'autre Mac a vues
    /// plus récentes (une photo que CE Mac a vue plus récente n'est pas remplacée par l'ancienne). Rien n'est retiré :
    /// une photo disparue du disque sort à la prochaine vérification. Rend le nombre de photos reprises.
    @discardableResult
    static func appliquer(_ f: FicheConcoursPartagee, index: IndexArchives, archive a: ArchiveAnnee, passe: Int64) -> Int {
        let ici = index.etatsConcours(archive: a.id, concours: f.concours)
        var n = 0
        index.debut()
        defer { index.fin() }
        for p in f.photos {
            // une fiche ne parle que de son concours (jamais d'un autre dossier de l'archive)
            guard p.chemin.split(separator: "/").first.map(String.init) == f.concours else { continue }
            if let e = ici[p.chemin], e.taille == p.taille, abs(e.modif - p.modif) < 1 { continue }   // déjà pareil
            if let e = ici[p.chemin], e.modif > p.modif + 1 { continue }                               // plus récente ici
            var lu = LecturePhoto()
            lu.prise = p.prise.map { Date(timeIntervalSince1970: $0) }
            lu.motsCles = p.mots
            lu.copyright = p.copyright
            lu.code = p.code
            guard let id = index.enregistrer(archive: a.id, chemin: p.chemin, taille: p.taille, modif: p.modif, lu: lu,
                                             vignette: false, passe: passe) else { continue }
            let cible = index.urlVignette(archive: a.id, id: id)
            if let v = p.vignette {
                try? FileManager.default.createDirectory(at: cible.deletingLastPathComponent(), withIntermediateDirectories: true)
                if (try? v.write(to: cible, options: .atomic)) != nil { index.marquerVignette(id) }
            } else {
                try? FileManager.default.removeItem(at: cible)       // ancienne vignette d'une photo changée
            }
            n += 1
            if n % 500 == 0 { index.fin(); index.debut() }
        }
        return n
    }

    /// Reprend TOUT DE SUITE, avant de parcourir le disque, les fiches que les autres Mac ont déposées ou mises à jour
    /// depuis la dernière fois (HUGO 02/12/2026 : « des photos synchro sur un Mac ne se mettent pas à jour direct sur
    /// un autre, ça refait l'index »). Avant, une fiche n'était reprise que si ce Mac ne connaissait AUCUNE photo du
    /// concours, et seulement quand le parcours du disque arrivait à ce concours (des heures plus tard sur le NAS).
    /// Ne lit que les petits fichiers « .signature » ; une fiche entière n'est lue que si elle a changé.
    @discardableResult
    static func synchroniser(_ index: IndexArchives, partage: URL, archive a: ArchiveAnnee, passe: Int64,
                             continuer: () -> Bool = { true }) -> Int {
        let d = dossier(partage, archive: a)
        guard let noms = try? FileManager.default.contentsOfDirectory(atPath: d.path) else { return 0 }
        let connus = index.concours(archive: a.id)
        var n = 0
        for nom in noms.sorted() where nom.hasSuffix(".signature") && !nom.hasPrefix(".") {
            guard continuer() else { break }
            let base = String(nom.dropLast(".signature".count))
            guard let sienne = try? String(contentsOf: d.appendingPathComponent(nom), encoding: .utf8),
                  !sienne.isEmpty else { continue }
            // la fiche dit son vrai nom de concours ; le nom du fichier suffit pour comparer (sans « / » ni « : »)
            let concoursProbable = connus.first { nomFichier($0) == base } ?? base
            if index.signaturePartage(archive: a.id, concours: concoursProbable) == sienne { continue }
            guard let f = lireFiche(d.appendingPathComponent(base + "." + extensionFiche)) else { continue }
            n += appliquer(f, index: index, archive: a, passe: passe)
        }
        return n
    }

    // MARK: - Concours déjà vérifiés (par ce Mac ou un autre)

    /// Ce qu'un Mac a vu en finissant de parcourir un concours sur le disque : « <concours>.verifie » à côté de la
    /// fiche. Un autre Mac qui retrouve exactement la même chose (mêmes photos dans son index, dossiers du concours
    /// pas changés sur le disque) n'a pas besoin de relister les milliers de photos du concours.
    struct VerificationConcours: Codable {
        var signature: String
        /// Date de modification la plus récente du dossier du concours et de ses dossiers d'épreuve, telle que le
        /// disque la donne (une photo ajoutée ou retirée dans une épreuve la change). Comparée telle quelle :
        /// jamais avec l'heure d'un Mac.
        var dossiers: Double
        var le: Date
        var par: String
    }

    /// Au-delà, même rien de changé, on relit (une photo retouchée sur place ne change pas la date de son dossier).
    /// La vérification de nuit et « Chercher les nouveautés » relisent toujours tout.
    static let dureeConfiance: TimeInterval = 7 * 24 * 3600

    static func fichierVerification(_ partage: URL, archive a: ArchiveAnnee, concours: String) -> URL {
        dossier(partage, archive: a).appendingPathComponent(nomFichier(concours) + ".verifie")
    }

    /// Date la plus récente du dossier du concours et de ses sous-dossiers directs (épreuves).
    static func empreinteDossiers(_ u: URL) -> Double? {
        let cles: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey]
        guard let racine = try? u.resourceValues(forKeys: Set(cles)).contentModificationDate,
              let contenu = try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: cles,
                                                                         options: [.skipsHiddenFiles]) else { return nil }
        var m = racine.timeIntervalSince1970
        for c in contenu {
            guard let v = try? c.resourceValues(forKeys: Set(cles)), v.isDirectory == true else { continue }
            m = max(m, v.contentModificationDate?.timeIntervalSince1970 ?? 0)
        }
        return m
    }

    static func noterVerifie(_ index: IndexArchives, partage: URL, archive a: ArchiveAnnee, concours: String,
                             dossiers: Double, nomDuMac: String) {
        let v = VerificationConcours(signature: index.signaturePartage(archive: a.id, concours: concours), dossiers: dossiers,
                                     le: Date(), par: nomDuMac)
        guard let d = try? JSONEncoder().encode(v) else { return }
        try? FileManager.default.createDirectory(at: dossier(partage, archive: a), withIntermediateDirectories: true)
        try? d.write(to: fichierVerification(partage, archive: a, concours: concours), options: .atomic)
    }

    /// Vrai si ce concours a été entièrement vérifié (par n'importe quel Mac) avec exactement les mêmes photos que
    /// celles de l'index de ce Mac, et que ses dossiers n'ont pas bougé sur le disque depuis.
    static func dejaVerifie(_ index: IndexArchives, partage: URL, archive a: ArchiveAnnee, concours: String,
                            dossiers: Double) -> Bool {
        guard let d = try? Data(contentsOf: fichierVerification(partage, archive: a, concours: concours)),
              let v = try? JSONDecoder().decode(VerificationConcours.self, from: d) else { return false }
        return v.dossiers == dossiers && Date().timeIntervalSince(v.le) < dureeConfiance
            && v.signature == index.signaturePartage(archive: a.id, concours: concours)
            && index.nombrePhotos(archive: a.id, concours: concours) > 0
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
