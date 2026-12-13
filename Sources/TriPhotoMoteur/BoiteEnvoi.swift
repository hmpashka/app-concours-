import Foundation

/// Boîte d'envoi du NAS du stand (analyse de l'architecture, HUGO 30/11/2026).
///
/// Avant : pour chaque photo, la copie .cube était écrite directement sur le NAS, puis seulement après l'original
/// partait vers Lightroom. Un NAS débranché, en veille ou lent bloquait donc aussi Lightroom et tout le tri.
///
/// Maintenant : la copie .cube (environ 0,5 Mo) est écrite sur le disque du Mac, dans cette boîte, à l'endroit
/// exact où elle ira sur le NAS (même sous-dossier d'épreuve, même nom). L'original part tout de suite vers
/// Lightroom. Un envoyeur à part pousse la boîte vers le NAS, photo par photo, en priorité basse :
/// - chaque fichier est d'abord écrit sous un nom caché provisoire (« .NOM.part ») sur le NAS, sa taille est
///   vérifiée, puis il prend son vrai nom : jamais de photo à moitié copiée sur le NAS ;
/// - la copie locale n'est effacée qu'une fois la copie du NAS en place ;
/// - NAS absent : rien n'est écrit (surtout pas dans un dossier « /Volumes/… » créé en local), on attend son retour ;
/// - une copie à retirer du NAS (supprimée dans Lightroom, recodée…) pendant que le NAS est absent est notée et
///   retirée à son retour.
///
/// La fiche de la photo garde toujours le chemin de la copie SUR LE NAS (`FichePhoto.copie`) : rien ne change pour
/// le reste de l'app. `lisible(_:)` donne le fichier à lire tant qu'elle attend dans la boîte.
public final class BoiteEnvoi: @unchecked Sendable {
    public let racine: URL
    public let serveur: URL
    private let fichierRetraits: URL
    private let verrou = NSLock()
    private var retraits: [String]
    private let fm = FileManager.default

    /// `dossier` : dossier du journal du concours (Application Support). La boîte est propre au NAS réglé.
    public init(serveur: URL, dossier: URL) {
        self.serveur = serveur.standardizedFileURL
        let cle = String(UInt32(truncatingIfNeeded: serveur.standardizedFileURL.path.hashValueStable), radix: 16)
        racine = dossier.appendingPathComponent("Boîte d'envoi NAS", isDirectory: true).appendingPathComponent(cle, isDirectory: true)
        fichierRetraits = racine.appendingPathComponent(".retraits.json")
        try? fm.createDirectory(at: racine, withIntermediateDirectories: true)
        retraits = (try? JSONDecoder().decode([String].self, from: Data(contentsOf: fichierRetraits))) ?? []
    }

    public var nasPresent: Bool { fm.fileExists(atPath: serveur.path) }

    /// Le dossier du NAS répond-il ? Un partage SMB peut rater une lecture (reconnexion, veille) alors que tout va
    /// bien : on redemande une fois une seconde plus tard avant de répondre non (HUGO 13/12/2026, fausses alertes).
    public static func present(_ chemin: String) -> Bool {
        if FileManager.default.fileExists(atPath: chemin) { return true }
        Thread.sleep(forTimeInterval: 1)
        return FileManager.default.fileExists(atPath: chemin)
    }

    /// Depuis quand le NAS ne répond plus (nil : il répond). Mis à jour à chaque envoi.
    private var absentDepuis: Date?
    /// Vrai seulement si le NAS ne répond plus depuis au moins 30 s : un petit trou ne donne plus d'alerte.
    public var absentDurablement: Bool {
        verrou.lock(); defer { verrou.unlock() }
        return absentDepuis.map { Date().timeIntervalSince($0) >= 30 } ?? false
    }

    private func noterPresence(_ oui: Bool) {
        verrou.lock(); defer { verrou.unlock() }
        if oui { absentDepuis = nil } else if absentDepuis == nil { absentDepuis = Date() }
    }

    /// Emplacement dans la boîte d'une copie destinée à `nas` (même chemin sous la racine du NAS).
    public func local(_ nas: URL) -> URL {
        let n = nas.standardizedFileURL.pathComponents
        let s = serveur.pathComponents
        var u = racine
        if n.count > s.count, Array(n.prefix(s.count)) == s {
            for p in n.dropFirst(s.count) { u.appendPathComponent(p) }
        } else {
            u.appendPathComponent("_ailleurs"); u.appendPathComponent(nas.lastPathComponent)
        }
        return u
    }

    /// Écrit une copie destinée au NAS : `faire` reçoit un fichier provisoire caché de la boîte, qui prend ensuite
    /// sa place (en remplaçant une copie qui attendait encore sous ce nom).
    public func ecrire(vers nas: URL, _ faire: (URL) throws -> Void) throws {
        let l = local(nas)
        let provisoire = racine.appendingPathComponent(".ecriture-\(UUID().uuidString).jpg")
        defer { try? fm.removeItem(at: provisoire) }
        try faire(provisoire)
        verrou.lock(); defer { verrou.unlock() }
        try fm.createDirectory(at: l.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: l.path) { try fm.removeItem(at: l) }
        try fm.moveItem(at: provisoire, to: l)
        retirerDeLaListe(nas.standardizedFileURL.path)
    }

    /// Le fichier à lire pour cette copie : celui de la boîte tant qu'il n'est pas parti, sinon celui du NAS.
    public func lisible(_ nas: String) -> String {
        guard !nas.isEmpty else { return nas }
        let l = local(URL(fileURLWithPath: nas))
        return fm.fileExists(atPath: l.path) ? l.path : nas
    }

    public func enAttente(_ nas: String) -> Bool {
        !nas.isEmpty && fm.fileExists(atPath: local(URL(fileURLWithPath: nas)).path)
    }

    /// Retire une copie : de la boîte si elle n'est pas partie, et du NAS (tout de suite s'il est là, sinon à son
    /// retour). Vrai si le NAS a changé tout de suite (galerie du stand à rafraîchir).
    @discardableResult
    public func retirer(_ nas: String) -> Bool {
        guard !nas.isEmpty else { return false }
        verrou.lock(); defer { verrou.unlock() }
        try? fm.removeItem(at: local(URL(fileURLWithPath: nas)))
        if nasPresent {
            guard fm.fileExists(atPath: nas) else { return false }
            guard (try? fm.removeItem(atPath: nas)) != nil else { return false }
            enleverSiVide(URL(fileURLWithPath: nas).deletingLastPathComponent())
            return true
        }
        if !retraits.contains(nas) { retraits.append(nas); sauverRetraits() }
        return false
    }

    /// Dossiers vides enlevés du NAS (HUGO 13/12/2026 : « dès qu'un dossier est à zéro photo, on l'enlève de
    /// partout »). Seulement les dossiers que l'app vient de vider (jamais un balayage de tout le NAS), jamais la
    /// racine, et seulement s'il ne reste vraiment rien (les fichiers cachés du Mac, .DS_Store et ._*, ne comptent
    /// pas ; un envoi en cours « .xxx.part » oui). Les parents vidés à leur tour partent aussi
    /// (« _À décider/04 Amateur 2 » puis « _À décider »). La galerie du stand l'apprend au rafraîchissement suivant.
    public func enleverDossierSiVide(_ dossier: URL) {
        verrou.lock(); defer { verrou.unlock() }
        enleverSiVide(dossier)
    }

    private func enleverSiVide(_ dossier: URL) {
        var d = dossier.standardizedFileURL
        let racineNAS = serveur.pathComponents
        while d.pathComponents.count > racineNAS.count, Array(d.pathComponents.prefix(racineNAS.count)) == racineNAS {
            guard nasPresent, let contenu = try? fm.contentsOfDirectory(atPath: d.path) else { return }
            let reste = contenu.filter { !($0 == ".DS_Store" || $0.hasPrefix("._")) }
            guard reste.isEmpty, (try? fm.removeItem(at: d)) != nil else { return }
            JournalTechnique.partage.noter("NAS", "dossier vide enlevé : \(d.pathComponents.dropFirst(racineNAS.count).joined(separator: "/"))")
            d = d.deletingLastPathComponent()
        }
    }

    /// Déplace une copie qui attend encore dans la boîte vers sa nouvelle place (`vers` = chemin NAS).
    /// Vrai si elle était dans la boîte (rien à faire sur le NAS).
    public func deplacer(de nas: String, vers: URL) -> Bool {
        verrou.lock(); defer { verrou.unlock() }
        guard enAttente(nas) else { return false }
        let a = local(URL(fileURLWithPath: nas)), b = local(vers)
        if a.path == b.path { return true }
        do {
            try fm.createDirectory(at: b.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: b.path) { try fm.removeItem(at: b) }
            try fm.moveItem(at: a, to: b)
            retirerDeLaListe(vers.standardizedFileURL.path)
            return true
        } catch {
            return false
        }
    }

    /// Nombre de copies qui attendent d'aller sur le NAS.
    public var nombreEnAttente: Int { fichiers().count }

    /// Pousse la boîte vers le NAS, au plus `duree` secondes (le reste au tour suivant).
    /// `faite(dossier du NAS, dossier neuf)` : appelée pour chaque dossier du NAS qui a changé.
    public func envoyer(duree: TimeInterval, faite: (URL, Bool) -> Void) -> (envoyees: Int, erreur: String?) {
        let present = BoiteEnvoi.present(serveur.path)
        noterPresence(present)
        guard present else { return (0, nil) }
        let debut = Date()
        // 1. Retraits notés pendant l'absence du NAS
        verrou.lock()
        let aRetirer = retraits
        var dossiersRetires: [URL] = []
        for n in aRetirer where fm.fileExists(atPath: n) {
            if (try? fm.removeItem(atPath: n)) != nil { dossiersRetires.append(URL(fileURLWithPath: n).deletingLastPathComponent()) }
        }
        for d in Set(dossiersRetires) { enleverSiVide(d) }
        if !aRetirer.isEmpty { retraits.removeAll(); sauverRetraits() }
        verrou.unlock()
        for d in Set(dossiersRetires) { faite(d, false) }
        // 2. Copies en attente, les plus anciennes d'abord
        var n = 0
        for l in fichiers() {
            guard Date().timeIntervalSince(debut) < duree, nasPresent else { break }
            let rel = l.standardizedFileURL.pathComponents.dropFirst(racine.standardizedFileURL.pathComponents.count)
            guard rel.first != "_ailleurs" else { continue }
            var nas = serveur
            for p in rel { nas.appendPathComponent(p) }
            let dossier = nas.deletingLastPathComponent()
            let neuf = !fm.fileExists(atPath: dossier.path)
            let part = dossier.appendingPathComponent(".\(nas.lastPathComponent).part")
            do {
                try creerSurLeNAS(dossier)
                if fm.fileExists(atPath: part.path) { try fm.removeItem(at: part) }
                try fm.copyItem(at: l, to: part)
                let avant = identite(l)
                let t1 = (try? fm.attributesOfItem(atPath: l.path)[.size] as? UInt64) ?? 0
                let t2 = (try? fm.attributesOfItem(atPath: part.path)[.size] as? UInt64) ?? 1
                guard t1 > 0, t1 == t2 else {
                    try? fm.removeItem(at: part)
                    return (n, "copie incomplète sur le NAS (\(nas.lastPathComponent)), nouvel essai plus tard")
                }
                // Dernière étape sous le verrou : si la copie a été retirée, déplacée ou refaite pendant l'envoi,
                // on n'écrase rien et on ne fait pas revenir une photo supprimée.
                verrou.lock()
                let memeFichier = avant != nil && identite(l) == avant
                if memeFichier {
                    do {
                        if fm.fileExists(atPath: nas.path) { _ = try fm.replaceItemAt(nas, withItemAt: part) }
                        else { try fm.moveItem(at: part, to: nas) }
                        try? fm.removeItem(at: l)
                    } catch {
                        verrou.unlock()
                        throw error
                    }
                } else {
                    try? fm.removeItem(at: part)
                }
                verrou.unlock()
                guard memeFichier else { continue }
                faite(dossier, neuf)
                n += 1
            } catch {
                try? fm.removeItem(at: part)
                return (n, "NAS du stand : \(error.localizedDescription)")
            }
        }
        return (n, nil)
    }

    // MARK: -

    /// Copies prêtes de la boîte (sans les fichiers cachés en cours d'écriture), les plus anciennes d'abord.
    private func fichiers() -> [URL] {
        guard let e = fm.enumerator(at: racine, includingPropertiesForKeys: [.isRegularFileKey, .creationDateKey],
                                    options: [.skipsHiddenFiles]) else { return [] }
        var l: [(URL, Date)] = []
        for case let u as URL in e {
            let v = try? u.resourceValues(forKeys: [.isRegularFileKey, .creationDateKey])
            guard v?.isRegularFile == true else { continue }
            l.append((u, v?.creationDate ?? .distantPast))
        }
        return l.sorted { $0.1 < $1.1 }.map(\.0)
    }

    /// Crée un dossier SOUS la racine du NAS, un niveau à la fois : si le NAS disparaît pendant ce temps, rien
    /// n'est créé à sa place sur le disque du Mac (un faux « /Volumes/NAS » cacherait le vrai à son retour).
    private func creerSurLeNAS(_ dossier: URL) throws {
        var u = serveur
        for p in dossier.standardizedFileURL.pathComponents.dropFirst(serveur.pathComponents.count) {
            u.appendPathComponent(p, isDirectory: true)
            var dir: ObjCBool = false
            if fm.fileExists(atPath: u.path, isDirectory: &dir), dir.boolValue { continue }
            try fm.createDirectory(at: u, withIntermediateDirectories: false)
        }
    }

    /// Le même fichier (même numéro sur le disque, même taille) : une copie refaite à sa place en a un autre.
    private func identite(_ u: URL) -> String? {
        guard let a = try? fm.attributesOfItem(atPath: u.path) else { return nil }
        return "\(a[.systemFileNumber] ?? 0)-\(a[.size] ?? 0)-\((a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
    }

    /// Appelé verrou pris : une copie refaite à cet endroit ne doit plus être retirée au retour du NAS.
    private func retirerDeLaListe(_ nas: String) {
        if let i = retraits.firstIndex(of: nas) { retraits.remove(at: i); sauverRetraits() }
    }

    /// Appelé verrou pris.
    private func sauverRetraits() {
        if let d = try? JSONEncoder().encode(retraits) { try? d.write(to: fichierRetraits, options: .atomic) }
    }
}

private extension String {
    /// Empreinte stable d'une chaîne (FNV-1a), pareille d'un lancement à l'autre (hashValue change à chaque lancement).
    var hashValueStable: UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for b in utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return h
    }
}
