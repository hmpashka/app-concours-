import Accelerate
import CoreGraphics
import Foundation
import ImageIO
import TriPhotoCommun
import UniformTypeIdentifiers
import Vision

/// Une catégorie de la mémoire = un sous-dossier du dossier partagé.
public struct CategorieMemoire: Identifiable, Hashable, Sendable {
    /// « scène » : une seule par photo (bonne, floue, sol, code). « en plus » : s'ajoute à la scène (chute, meilleure…).
    public enum Genre: String, Sendable { case scene, enPlus }
    public var id: String { cle }
    public var cle: String
    public var nom: String
    public var genre: Genre
    public var exemples: Int
    /// Parmi les exemples, les verticaux (appris à part des horizontaux, HUGO 30/11/2026).
    public var verticales = 0
    public var horizontales: Int { exemples - verticales }
    /// Prête dans un sens au moins.
    public var prete: Bool { Reconnaissance.sansSens.contains(cle) ? exemples >= Memoire.minimumExemples : (horizontales >= Memoire.minimumExemples || verticales >= Memoire.minimumExemples) }
}

/// Un exemple : une petite vignette (360 px) dans le dossier de sa catégorie.
public struct ExempleMemoire: Identifiable, Hashable, Sendable {
    public var id: String { url.path }
    public var url: URL
    public var categorie: String
    public var nom: String
    public var date: Date
    /// Encore dans iCloud (pas téléchargée sur ce Mac) : demandée, arrive en quelques secondes.
    public var dansLeNuage: Bool
}

/// La mémoire partagée entre les stands : un dossier iCloud Drive (« Tri-photo Mémoire ») avec un sous-dossier par
/// catégorie et, dedans, des vignettes de 360 px seulement (environ 25 Ko). Jamais remise à zéro : on ajoute et on
/// retire des exemples un par un (un exemple retiré part à la corbeille, on peut le remettre).
public final class Memoire: @unchecked Sendable {
    public static let minimumExemples = 20
    public static let base: [(String, String, CategorieMemoire.Genre)] = [
        ("bonne", "Bonne", .scene), ("floue", "Floue", .scene), ("sol", "Sol", .scene), ("ratee", "Ratée", .scene),
        ("code", "Photo de code", .scene),
        ("chute", "Chute", .enPlus), ("meilleure", "Meilleures", .enPlus), ("reseaux", "Réseaux sociaux", .enPlus),
    ]
    public static let cote = 360

    /// iCloud Drive › Tri-photo Mémoire (à partager depuis le Finder avec les autres Mac des stands).
    public static var dossierParDefaut: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/Tri-photo Mémoire", isDirectory: true)
    }

    public let dossier: URL
    private let verrou = NSLock()
    private var _version = 0
    private var _reglages: [String: ReglageCategorie] = [:]
    private var reglagesLus = Date.distantPast

    public init(dossier: URL) {
        self.dossier = dossier
    }

    /// Change à chaque ajout ou retrait fait sur ce Mac (les ajouts des autres stands sont vus à la relecture).
    public var version: Int { verrou.lock(); defer { verrou.unlock() }; return _version }
    private func changee() { verrou.lock(); _version += 1; verrou.unlock() }
    fileprivate func changeeReglage() { changee() }
    fileprivate let verrouReglages = NSLock()

    public func creer() {
        let fm = FileManager.default
        // iCloud Drive coupé sur ce Mac : on ne fabrique pas un faux dossier iCloud
        guard fm.fileExists(atPath: dossier.deletingLastPathComponent().path) else { return }
        for (cle, _, _) in Memoire.base {
            try? fm.createDirectory(at: dossier.appendingPathComponent(cle, isDirectory: true), withIntermediateDirectories: true)
        }
    }

    public var accessible: Bool {
        var d: ObjCBool = false
        return FileManager.default.fileExists(atPath: dossier.path, isDirectory: &d) && d.boolValue
    }

    public static func nom(de cle: String) -> String { base.first { $0.0 == cle }?.1 ?? cle }
    public static func genre(de cle: String) -> CategorieMemoire.Genre {
        base.first { $0.0 == cle }?.2 ?? .enPlus
    }

    /// Les catégories : celles de base d'abord, puis celles créées par HUGO (sous-dossiers en plus).
    public func categories() -> [CategorieMemoire] {
        let fm = FileManager.default
        let dossiers = ((try? fm.contentsOfDirectory(at: dossier, includingPropertiesForKeys: [.isDirectoryKey],
                                                     options: [.skipsHiddenFiles])) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map(\.lastPathComponent)
        let autres = dossiers.filter { d in !Memoire.base.contains { $0.0 == d } }.sorted()
        return (Memoire.base.map(\.0) + autres).map { cle in
            let n = compter(cle)
            return CategorieMemoire(cle: cle, nom: Memoire.nom(de: cle), genre: Memoire.genre(de: cle), exemples: n.tout, verticales: n.verticales)
        }
    }

    /// Sens déjà lus (chemin → vertical) : l'en-tête de chaque vignette n'est lu qu'une fois.
    private static var sens: [String: Bool] = [:]
    private static let verrouSens = NSLock()

    private func compter(_ cle: String) -> (tout: Int, verticales: Int) {
        let d = dossier.appendingPathComponent(cle)
        let l = ((try? FileManager.default.contentsOfDirectory(atPath: d.path)) ?? []).filter { Memoire.estVignette($0) }
        var v = 0
        for nom in l {
            let chemin = d.appendingPathComponent(nom).path
            Memoire.verrouSens.lock()
            var vert = Memoire.sens[chemin]
            Memoire.verrouSens.unlock()
            if vert == nil, let lu = Reconnaissance.vertical(URL(fileURLWithPath: chemin)) {
                vert = lu
                Memoire.verrouSens.lock(); Memoire.sens[chemin] = lu; Memoire.verrouSens.unlock()
            }
            if vert == true { v += 1 }
        }
        return (l.count, v)
    }

    static func estVignette(_ nom: String) -> Bool {
        let n = nom.lowercased()
        return n.hasSuffix(".jpg") || (n.hasPrefix(".") && n.hasSuffix(".jpg.icloud"))
    }

    /// Les exemples d'une catégorie, les plus récents d'abord. Ceux encore dans iCloud sont demandés au passage.
    public func exemples(_ cle: String) -> [ExempleMemoire] {
        let fm = FileManager.default
        let d = dossier.appendingPathComponent(cle, isDirectory: true)
        let fichiers = (try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: [.contentModificationDateKey], options: [])) ?? []
        var l: [ExempleMemoire] = []
        for u in fichiers where Memoire.estVignette(u.lastPathComponent) {
            var nom = u.lastPathComponent
            var url = u
            let nuage = nom.hasPrefix(".") && nom.lowercased().hasSuffix(".icloud")
            if nuage {
                nom = String(nom.dropFirst().dropLast(".icloud".count))
                url = d.appendingPathComponent(nom)
                try? fm.startDownloadingUbiquitousItem(at: url)
            }
            let date = (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            l.append(ExempleMemoire(url: url, categorie: cle, nom: nom, date: date, dansLeNuage: nuage))
        }
        return l.sorted { $0.date > $1.date }
    }

    /// Nom d'un exemple : la date et le nom de la photo (« 2026-11-24_IMG_4410-32.jpg »), sans doublon possible.
    public static func nomExemple(photo: String, date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        let base = (photo as NSString).deletingPathExtension
            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return "\(f.string(from: date))_\(base).jpg"
    }

    /// Ajoute un exemple : vignette de 360 px fabriquée depuis la photo (l'original n'est que lu).
    @discardableResult
    public func ajouter(photo: URL, categorie: String, nom: String? = nil) throws -> URL {
        let cible = dossier.appendingPathComponent(categorie, isDirectory: true)
            .appendingPathComponent(nom ?? Memoire.nomExemple(photo: photo.lastPathComponent))
        if FileManager.default.fileExists(atPath: cible.path) { return cible }
        guard let im = Memoire.image(photo, cote: Memoire.cote) else {
            throw NSError(domain: "Memoire", code: 1, userInfo: [NSLocalizedDescriptionKey: "Photo illisible : \(photo.lastPathComponent)"])
        }
        return try ajouter(image: im, categorie: categorie, nom: cible.lastPathComponent)
    }

    /// Ajoute un exemple depuis une image déjà réduite (vignette de 360 px).
    @discardableResult
    public func ajouter(image im: CGImage, categorie: String, nom: String) throws -> URL {
        let fm = FileManager.default
        let d = dossier.appendingPathComponent(categorie, isDirectory: true)
        try fm.createDirectory(at: d, withIntermediateDirectories: true)
        let cible = d.appendingPathComponent(nom)
        if fm.fileExists(atPath: cible.path) { return cible }
        let tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
        guard let dest = CGImageDestinationCreateWithURL(tmp as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw NSError(domain: "Memoire", code: 2, userInfo: [NSLocalizedDescriptionKey: "Vignette impossible"])
        }
        CGImageDestinationAddImage(dest, im, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw NSError(domain: "Memoire", code: 2, userInfo: [NSLocalizedDescriptionKey: "Vignette impossible"])
        }
        try fm.moveItem(at: tmp, to: cible)
        changee()
        return cible
    }

    /// Remet en vraies vignettes les exemples trop gros (des photos entières copiées dans le dossier à la main :
    /// 4 à 7 Mo au lieu de 25 Ko, lentes à télécharger sur chaque Mac). Chaque grosse photo est remplacée par sa
    /// vignette de 360 px, sous le même nom ; la photo entière part à la Corbeille (on peut l'y reprendre).
    /// Celles encore dans iCloud sont demandées et seront allégées la fois suivante.
    public func alleger(limite: Int = 300_000) -> (allegees: Int, enAttente: Int) {
        let fm = FileManager.default
        var allegees = 0, enAttente = 0
        let dossiers = ((try? fm.contentsOfDirectory(at: dossier, includingPropertiesForKeys: [.isDirectoryKey],
                                                     options: [.skipsHiddenFiles])) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        for d in dossiers {
            let fichiers = (try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: [.fileSizeKey], options: [])) ?? []
            for u in fichiers {
                let nom = u.lastPathComponent
                if nom.hasPrefix(".") && nom.lowercased().hasSuffix(".jpg.icloud") {
                    // encore dans le nuage : on ne sait pas sa taille avant de l'avoir
                    continue
                }
                guard nom.lowercased().hasSuffix(".jpg"),
                      let taille = try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize, taille > limite else { continue }
                guard let im = Memoire.image(u, cote: Memoire.cote) else { enAttente += 1; continue }
                let tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
                guard let dest = CGImageDestinationCreateWithURL(tmp as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { continue }
                CGImageDestinationAddImage(dest, im, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)
                guard CGImageDestinationFinalize(dest) else { continue }
                do {
                    try fm.trashItem(at: u, resultingItemURL: nil)
                    try fm.moveItem(at: tmp, to: u)
                    allegees += 1
                } catch {
                    try? fm.removeItem(at: tmp)
                }
            }
        }
        if allegees > 0 { changee() }
        return (allegees, enAttente)
    }

    /// Nombre d'exemples trop gros (déjà sur ce Mac) : pour proposer « Alléger ».
    public func tropGros(limite: Int = 300_000) -> Int {
        let fm = FileManager.default
        var n = 0
        let dossiers = ((try? fm.contentsOfDirectory(at: dossier, includingPropertiesForKeys: [.isDirectoryKey],
                                                     options: [.skipsHiddenFiles])) ?? [])
        for d in dossiers {
            for u in (try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: [.fileSizeKey], options: [])) ?? []
            where u.lastPathComponent.lowercased().hasSuffix(".jpg") && !u.lastPathComponent.hasPrefix(".") {
                if let t = try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize, t > limite { n += 1 }
            }
        }
        return n
    }

    /// Retire un exemple : il part à la corbeille (renvoie où, pour pouvoir l'y reprendre).
    @discardableResult
    public func retirer(_ e: ExempleMemoire) -> URL? {
        var dans: NSURL?
        try? FileManager.default.trashItem(at: e.url, resultingItemURL: &dans)
        changee()
        return dans as URL?
    }

    /// Retire l'exemple tiré de cette photo, s'il existe (photo déclassée dans la revue).
    public func retirer(photo: String, categorie: String) {
        let d = dossier.appendingPathComponent(categorie, isDirectory: true)
        let base = "_" + (photo as NSString).deletingPathExtension + ".jpg"
        let l = (try? FileManager.default.contentsOfDirectory(atPath: d.path)) ?? []
        for n in l where n.hasSuffix(base) && n.count == base.count + 10 {
            try? FileManager.default.trashItem(at: d.appendingPathComponent(n), resultingItemURL: nil)
            changee()
        }
    }

    /// Remet un exemple retiré (bouton « Annuler »).
    public func remettre(_ corbeille: URL, dans e: ExempleMemoire) {
        try? FileManager.default.moveItem(at: corbeille, to: e.url)
        changee()
    }

    public func deplacer(_ e: ExempleMemoire, vers categorie: String) {
        let d = dossier.appendingPathComponent(categorie, isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        let cible = d.appendingPathComponent(e.nom)
        if FileManager.default.fileExists(atPath: cible.path) { retirer(e); return }
        try? FileManager.default.moveItem(at: e.url, to: cible)
        changee()
    }

    /// Nouvelle catégorie : un sous-dossier. Elle sert aux détections dès qu'elle a 20 exemples.
    @discardableResult
    public func creerCategorie(_ nom: String) -> String? {
        let n = nom.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        guard !n.isEmpty, !n.hasPrefix(".") else { return nil }
        try? FileManager.default.createDirectory(at: dossier.appendingPathComponent(n, isDirectory: true), withIntermediateDirectories: true)
        changee()
        return n
    }

    /// Image réduite d'une photo (orientation appliquée), sans jamais la modifier.
    public static func image(_ url: URL, cote: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: cote,
                                     kCGImageSourceShouldCacheImmediately: false]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }
}

/// Ce que la mémoire reconnaît sur une photo.
public struct Reconnu: Sendable, Equatable {
    /// Scène la plus probable (« bonne », « floue », « sol », « code »), vide si pas assez sûr.
    public var scene = ""
    public var confiance = 0
    /// Catégories « en plus » reconnues (chute, réseaux sociaux, catégories de HUGO).
    public var enPlus: [String] = []
    /// Ressemblance aux « meilleures » (0 à 1), -1 si cette catégorie n'a pas encore 20 exemples.
    public var belle = -1.0

    /// Pour le journal : « floue », « bonne|chute », ou « - » quand rien n'est sûr.
    public var texte: String {
        let l = (scene.isEmpty ? [] : [scene]) + enPlus
        return l.isEmpty ? "-" : l.joined(separator: "|")
    }
}

/// Ce que fait une catégorie sur le concours (HUGO 28/11), partagé entre les stands avec la mémoire.
/// - `supprimer` : une photo rangée dans cette catégorie quitte le concours (serveur, galerie, original à la Corbeille),
///   sa vignette reste dans la mémoire pour apprendre. Sinon elle reste dans le concours.
/// - `detection` : les exemples servent à reconnaître les photos (sinon ils sont gardés sans servir).
/// - `jauge` : au-dessus de ce pourcentage de confiance, l'action se fait toute seule ; 0 = coupé (jamais tout seul).
/// - `validees` / `fausses` : détections confirmées ou refusées par HUGO, pour choisir la jauge.
public struct ReglageCategorie: Codable, Sendable, Equatable {
    public var supprimer: Bool
    public var detection: Bool
    public var jauge: Int
    public var validees: Int
    public var fausses: Int
    /// Touche de la Revue pour ranger une photo dans cette catégorie (HUGO 13/12/2026), facultative.
    /// nil : la touche par défaut (B, F, S, T, C, X, M, R pour les catégories de base, aucune sinon) ; "" : aucune.
    public var touche: String?

    public init(supprimer: Bool = false, detection: Bool = true, jauge: Int = 0, validees: Int = 0, fausses: Int = 0,
                touche: String? = nil) {
        self.supprimer = supprimer; self.detection = detection; self.jauge = jauge
        self.validees = validees; self.fausses = fausses; self.touche = touche
    }

    /// Floue, Sol et Ratée quittent le concours ; Ratée ne sert pas aux détections au départ.
    public static func parDefaut(_ cle: String) -> ReglageCategorie {
        switch cle {
        case "floue", "sol": return ReglageCategorie(supprimer: true)
        case "ratee": return ReglageCategorie(supprimer: true, detection: false)
        default: return ReglageCategorie()
        }
    }

    /// Part des détections justes, nil tant qu'il n'y en a aucune.
    public var justes: Int? {
        let t = validees + fausses
        return t == 0 ? nil : Int((Double(validees) * 100 / Double(t)).rounded())
    }
}

extension Memoire {
    /// Fichier caché à la racine de la mémoire : jamais pris pour une catégorie (pas un dossier).
    var fichierReglages: URL { dossier.appendingPathComponent(".reglages-categories.json") }

    private func lireReglages() -> [String: ReglageCategorie] {
        // relu toutes les 30 s au plus (un autre stand a pu le changer par iCloud)
        if Date().timeIntervalSince(reglagesLus) < 30 { return _reglages }
        reglagesLus = Date()
        if let d = try? Data(contentsOf: fichierReglages),
           let r = try? JSONDecoder().decode([String: ReglageCategorie].self, from: d) {
            _reglages = r
        }
        return _reglages
    }

    /// Le réglage d'une catégorie (celui par défaut tant que HUGO ne l'a pas changé).
    public func reglage(_ cle: String) -> ReglageCategorie {
        verrouReglages.lock(); defer { verrouReglages.unlock() }
        return lireReglages()[cle] ?? ReglageCategorie.parDefaut(cle)
    }

    public func changerReglage(_ cle: String, _ changer: (inout ReglageCategorie) -> Void) {
        verrouReglages.lock()
        reglagesLus = .distantPast
        var tout = lireReglages()
        var r = tout[cle] ?? ReglageCategorie.parDefaut(cle)
        changer(&r)
        tout[cle] = r
        _reglages = tout
        reglagesLus = Date()
        if let d = try? JSONEncoder().encode(tout) { try? d.write(to: fichierReglages, options: .atomic) }
        verrouReglages.unlock()
        changeeReglage()
    }

    /// Touches par défaut des catégories de base (celles de la Revue avant le 13/12/2026).
    public static let touchesParDefaut: [String: String] = ["bonne": "b", "floue": "f", "sol": "s", "ratee": "t", "code": "c",
                                                           "chute": "x", "meilleure": "m", "reseaux": "r"]
    /// Lettres déjà prises par la Revue : G galerie, E en grand, P plein écran, K changer le code, J couple suivant,
    /// N nouvelle catégorie. Les chiffres et les autres lettres sont libres.
    public static let touchesReservees: [String: String] = ["g": "Galerie", "e": "Photo en grand", "p": "Plein écran",
                                                           "k": "Changer le code", "j": "Couple suivant", "n": "Nouvelle catégorie"]

    /// La touche d'une catégorie (une lettre minuscule ou un chiffre), nil s'il n'y en a pas.
    public func touche(_ cle: String) -> String? {
        if let t = reglage(cle).touche { return t.isEmpty ? nil : t }
        return Memoire.touchesParDefaut[cle]
    }

    /// Les clés des catégories, sans compter les exemples (léger : pour la Revue).
    public func cles() -> [String] {
        let dossiers = ((try? FileManager.default.contentsOfDirectory(at: dossier, includingPropertiesForKeys: [.isDirectoryKey],
                                                                      options: [.skipsHiddenFiles])) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map(\.lastPathComponent)
        return Memoire.base.map(\.0) + dossiers.filter { d in !Memoire.base.contains { $0.0 == d } }.sorted()
    }

    /// Change la touche d'une catégorie (une lettre ou un chiffre ; "" pour aucune). Une touche déjà prise par une autre
    /// catégorie lui est retirée. Rend un message d'erreur si la touche est refusée.
    @discardableResult
    public func changerTouche(_ cle: String, en touche: String) -> String? {
        let t = touche.lowercased().trimmingCharacters(in: .whitespaces)
        if !t.isEmpty {
            guard t.count == 1, let c = t.first, c.isLetter || c.isNumber, c.isASCII else {
                return "Une seule lettre (sans accent) ou un chiffre."
            }
            if let r = Memoire.touchesReservees[t] { return "« \(t.uppercased()) » sert déjà dans la Revue : \(r)." }
            for autre in cles() where autre != cle && self.touche(autre) == t {
                changerReglage(autre) { $0.touche = "" }
            }
        }
        changerReglage(cle) { $0.touche = t }
        return nil
    }

    /// HUGO a confirmé (ou refusé) une détection de cette catégorie : compté pour la jauge.
    public func compterDecision(_ cle: String, juste: Bool, annuler: Bool = false) {
        guard !cle.isEmpty else { return }
        changerReglage(cle) { r in
            let pas = annuler ? -1 : 1
            if juste { r.validees = max(0, r.validees + pas) } else { r.fausses = max(0, r.fausses + pas) }
        }
    }
}

/// Reconnaissance par ressemblance : chaque photo est résumée par une « empreinte » (Vision, Apple), comparée à
/// celles des exemples de la mémoire. Les 7 exemples les plus proches votent. Rien n'est appris en dehors des
/// exemples : retirer un exemple suffit à corriger. Empreintes des exemples gardées sur ce Mac (pas dans iCloud).
/// Verticales et horizontales apprennent CHACUNE DE LEUR CÔTÉ (HUGO 30/11/2026 : « trop d'erreurs hier ») : une photo
/// verticale n'est comparée qu'aux exemples verticaux, et une catégorie n'est prête dans un sens qu'avec 20 exemples
/// dans ce sens. Seule exception : le SOL (appareil pointé vers le bas, le sens enregistré par le boîtier ne veut
/// rien dire) apprend avec les deux sens réunis, pour que la photo d'avant, verticale ou non, soit bien signalée.
final class Reconnaissance {
    /// Catégories qui ignorent le sens de la photo : le SOL (appareil pointé vers le bas) et le CODE (appareil pointé
    /// vers le ciel ou le plafond, HUGO 06/12/2026) : dans les deux cas, le sens noté par le boîtier ne veut rien dire.
    static let sansSens: Set<String> = ["sol", "code"]

    private let memoire: Memoire
    private let cache: URL
    private var exemples: [(cle: String, v: [Float], vertical: Bool)] = []
    /// Nombre d'exemples par catégorie, pour les horizontales (false) et les verticales (true).
    private var comptes: [Bool: [String: Int]] = [false: [:], true: [:]]
    private var signature = ""
    private var derniereLecture = Date.distantPast
    private var versionLue = -1

    init(memoire: Memoire, cache: URL) {
        self.memoire = memoire
        self.cache = cache
    }

    /// Au moins une catégorie « scène » face à une autre, ou une catégorie « en plus », a ses 20 exemples.
    /// (dans un sens au moins : horizontal ou vertical).
    var prete: Bool { prete(vertical: false) || prete(vertical: true) }

    func prete(vertical: Bool) -> Bool {
        let c = comptes[vertical] ?? [:]
        let scenes = c.filter { Memoire.genre(de: $0.key) == .scene && $0.value >= Memoire.minimumExemples }
        let plus = c.filter { Memoire.genre(de: $0.key) == .enPlus && $0.value >= Memoire.minimumExemples }
        return scenes.count >= 2 || (!plus.isEmpty && (c["bonne"] ?? 0) >= Memoire.minimumExemples)
    }

    /// Cette catégorie a ses 20 exemples dans ce sens, face à au moins une autre catégorie de scène.
    func pretePour(_ cle: String, vertical: Bool) -> Bool {
        (comptes[vertical]?[cle] ?? 0) >= Memoire.minimumExemples && prete(vertical: vertical)
    }

    /// Une image plus haute que large (rotation de l'appareil déjà appliquée).
    static func vertical(_ im: CGImage) -> Bool { im.height > im.width }

    /// Sens d'un fichier en lisant seulement son en-tête (taille + rotation EXIF), sans décoder l'image.
    static func vertical(_ url: URL) -> Bool? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = (p[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let h = (p[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue else { return nil }
        let o = (p[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        return (5...8).contains(o) ? w > h : h > w        // 5 à 8 : l'image est tournée d'un quart de tour
    }

    /// Relit la mémoire (toutes les 2 minutes, ou tout de suite après un changement fait sur ce Mac).
    /// Renvoie vrai si elle a changé.
    @discardableResult
    func actualiser(forcer: Bool = false) -> Bool {
        guard forcer || memoire.version != versionLue || Date().timeIntervalSince(derniereLecture) > 120 else { return false }
        derniereLecture = Date()
        versionLue = memoire.version
        var l: [(cle: String, v: [Float], vertical: Bool)] = []
        var c: [Bool: [String: Int]] = [false: [:], true: [:]]
        var sig: [String] = []
        for cat in memoire.categories() where memoire.reglage(cat.cle).detection {
            let ex = memoire.exemples(cat.cle).filter { !$0.dansLeNuage }
            c[false]![cat.cle] = 0
            c[true]![cat.cle] = 0
            for e in ex {
                guard let v = empreinteExemple(e) else { continue }
                let vert = Reconnaissance.vertical(e.url) ?? false
                l.append((cat.cle, v, vert))
                if Reconnaissance.sansSens.contains(cat.cle) {
                    c[false]![cat.cle, default: 0] += 1
                    c[true]![cat.cle, default: 0] += 1
                } else {
                    c[vert]![cat.cle, default: 0] += 1
                }
            }
            sig.append("\(cat.cle):\(ex.count):\(ex.first?.nom ?? "")")
        }
        let s = sig.joined(separator: ",")
        let change = s != signature
        exemples = l
        comptes = c
        signature = s
        return change
    }

    private func empreinteExemple(_ e: ExempleMemoire) -> [Float]? {
        let f = cache.appendingPathComponent(e.categorie, isDirectory: true).appendingPathComponent(e.nom + ".fp")
        if let d = try? Data(contentsOf: f), !d.isEmpty {
            return d.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        }
        guard let im = Memoire.image(e.url, cote: 384), let v = Reconnaissance.empreinte(im) else { return nil }
        try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? v.withUnsafeBufferPointer { Data(buffer: $0) }.write(to: f, options: .atomic)
        return v
    }

    /// Empreinte Vision d'une image (quelques dizaines de millisecondes sur une image de 384 px).
    static func empreinte(_ im: CGImage) -> [Float]? {
        let r = VNGenerateImageFeaturePrintRequest()
        r.imageCropAndScaleOption = .scaleFill
        do {
            try VNImageRequestHandler(cgImage: im, options: [:]).perform([r])
        } catch {
            return nil
        }
        guard let o = r.results?.first as? VNFeaturePrintObservation, o.elementType == .float else { return nil }
        return o.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self).prefix(o.elementCount)) }
    }

    /// Qualité du meilleur visage (0 à 1 : net, de face, yeux ouverts), -1 sans visage. Pour les remises des prix.
    static func qualiteVisage(_ im: CGImage) -> Double {
        let r = VNDetectFaceCaptureQualityRequest()
        do {
            try VNImageRequestHandler(cgImage: im, options: [:]).perform([r])
        } catch {
            return -1
        }
        let q = (r.results ?? []).compactMap { o -> Double? in
            guard let x = o.faceCaptureQuality else { return nil }
            return Double("\(x)")
        }
        return q.max() ?? -1
    }

    /// `vertical` : sens de la photo regardée ; elle n'est comparée qu'aux exemples du même sens.
    func reconnaitre(_ v: [Float], vertical: Bool) -> Reconnu {
        var r = Reconnu()
        guard !exemples.isEmpty else { return r }
        // distances aux exemples du même sens (vectoriel, très rapide même pour des milliers d'exemples)
        var d: [(cle: String, d: Float)] = []
        d.reserveCapacity(exemples.count)
        for e in exemples where (e.vertical == vertical || Reconnaissance.sansSens.contains(e.cle)) && e.v.count == v.count {
            var x: Float = 0
            vDSP_distancesq(v, 1, e.v, 1, &x, vDSP_Length(v.count))
            d.append((e.cle, x.squareRoot()))
        }
        func vote(_ cles: Set<String>, k: Int = 7) -> [String: Double] {
            let proches = d.filter { cles.contains($0.cle) }.sorted { $0.d < $1.d }.prefix(k)
            var p: [String: Double] = [:]
            for x in proches { p[x.cle, default: 0] += 1 / Double(max(x.d, 0.001)) }
            let t = p.values.reduce(0, +)
            return t > 0 ? p.mapValues { $0 / t } : [:]
        }
        let pretes = Set((comptes[vertical] ?? [:]).filter { $0.value >= Memoire.minimumExemples }.map(\.key))
        // scène : une seule, parmi les catégories de scène qui ont leurs 20 exemples
        let scenes = pretes.filter { Memoire.genre(de: $0) == .scene }
        if scenes.count >= 2, let m = vote(scenes).max(by: { $0.value < $1.value }), m.value >= 0.6 {
            r.scene = m.key
            r.confiance = Int((m.value * 100).rounded())
        }
        // en plus : chaque catégorie face aux photos « bonne » (les photos ordinaires)
        guard pretes.contains("bonne") else { return r }
        for cle in pretes where Memoire.genre(de: cle) == .enPlus {
            let part = vote([cle, "bonne"])[cle] ?? 0
            if cle == "meilleure" { r.belle = part }
            if part >= 0.7 && cle != "meilleure" { r.enPlus.append(cle) }
        }
        r.enPlus.sort()
        return r
    }

    /// Ressemblance aux photos de code (0 à 1), vote ÉQUILIBRÉ (HUGO 06/12/2026) : les 5 exemples « code » les plus
    /// proches face aux 5 exemples les plus proches de toutes les autres catégories, quel que soit le sens. Les 5 plus
    /// proches de ces 10 votent. (Le vote ordinaire prenait les 7 plus proches de tous : les « bonne », bien plus
    /// nombreuses, gagnaient presque toujours.) nil tant que « code » n'a pas ses 20 exemples.
    func ressemblanceCode(_ v: [Float]) -> Double? {
        let nCode = comptes[false]?["code"] ?? 0
        let nAutres = exemples.filter { $0.cle != "code" }.count
        guard nCode >= Memoire.minimumExemples, nAutres >= Memoire.minimumExemples else { return nil }
        var code: [Float] = [], autres: [Float] = []
        for e in exemples where e.v.count == v.count {
            var x: Float = 0
            vDSP_distancesq(v, 1, e.v, 1, &x, vDSP_Length(v.count))
            if e.cle == "code" { code.append(x.squareRoot()) } else { autres.append(x.squareRoot()) }
        }
        let proches = (code.sorted().prefix(5).map { (true, $0) } + autres.sorted().prefix(5).map { (false, $0) })
            .sorted { $0.1 < $1.1 }.prefix(5)
        var pc = 0.0, t = 0.0
        for (estCode, d) in proches {
            let w = 1 / Double(max(d, 0.001))
            t += w
            if estCode { pc += w }
        }
        return t > 0 ? pc / t : nil
    }
}

extension Memoire {
    /// Essai sans l'app (essai-moteur --memoire) : ce que la mémoire reconnaît sur ces photos, avec le temps passé.
    public func essai(_ photos: [URL], cache: URL) -> (prete: Bool, comptes: [String: Int], resultats: [(URL, Reconnu, Double, Double)]) {
        let r = Reconnaissance(memoire: self, cache: cache)
        r.actualiser(forcer: true)
        var l: [(URL, Reconnu, Double, Double)] = []
        for u in photos {
            let t0 = Date()
            var res = Reconnu()
            if let im = Memoire.image(u, cote: 384), let v = Reconnaissance.empreinte(im) { res = r.reconnaitre(v, vertical: Reconnaissance.vertical(im)) }
            let visage = Memoire.image(u, cote: 1024).map(Reconnaissance.qualiteVisage) ?? -1
            l.append((u, res, visage, Date().timeIntervalSince(t0)))
        }
        return (r.prete, Dictionary(uniqueKeysWithValues: categories().map { ($0.cle, $0.exemples) }), l)
    }
}

extension Memoire {
    /// Change d'emplacement : tout le contenu (catégories, vignettes, fichiers ajoutés à la main) va dans le nouveau
    /// dossier. Un exemple qui y existe déjà n'est pas doublé. Les vignettes encore dans iCloud (pas téléchargées)
    /// sont demandées et restent dans l'ancien dossier : il suffit de refaire le déplacement plus tard.
    /// Renvoie (déplacés, restés).
    public func toutDeplacer(vers nouveau: URL) -> (deplaces: Int, restes: Int) {
        let fm = FileManager.default
        guard dossier.standardizedFileURL != nouveau.standardizedFileURL,
              fm.fileExists(atPath: dossier.path) else { return (0, 0) }
        // un dossier dans l'autre : on refuse (on déplacerait la mémoire dans elle-même)
        let a = dossier.standardizedFileURL.path + "/", b = nouveau.standardizedFileURL.path + "/"
        if a.hasPrefix(b) || b.hasPrefix(a) { return (-1, 0) }
        try? fm.createDirectory(at: nouveau, withIntermediateDirectories: true)
        var deplaces = 0, restes = 0
        func deplacer(_ source: URL, _ cible: URL) {
            let contenu = (try? fm.contentsOfDirectory(at: source, includingPropertiesForKeys: [.isDirectoryKey], options: [])) ?? []
            for u in contenu {
                let nom = u.lastPathComponent
                if nom == ".DS_Store" { continue }
                if (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    let d = cible.appendingPathComponent(nom, isDirectory: true)
                    try? fm.createDirectory(at: d, withIntermediateDirectories: true)
                    deplacer(u, d)
                    try? fm.removeItem(at: u.appendingPathComponent(".DS_Store"))
                    if ((try? fm.contentsOfDirectory(atPath: u.path)) ?? ["?"]).isEmpty { try? fm.removeItem(at: u) }
                    continue
                }
                if nom.hasPrefix(".") && nom.hasSuffix(".icloud") {
                    // pas encore sur ce Mac : on la demande, elle partira au prochain déplacement
                    try? fm.startDownloadingUbiquitousItem(at: source.appendingPathComponent(String(nom.dropFirst().dropLast(7))))
                    restes += 1
                    continue
                }
                let c = cible.appendingPathComponent(nom)
                if fm.fileExists(atPath: c.path) {
                    try? fm.trashItem(at: u, resultingItemURL: nil)     // déjà là-bas : pas de doublon
                    deplaces += 1
                } else if (try? fm.moveItem(at: u, to: c)) != nil {
                    deplaces += 1
                } else if (try? fm.copyItem(at: u, to: c)) != nil {
                    try? fm.removeItem(at: u)
                    deplaces += 1
                } else {
                    restes += 1
                }
            }
        }
        deplacer(dossier, nouveau)
        try? fm.removeItem(at: dossier.appendingPathComponent(".DS_Store"))
        if restes == 0, ((try? fm.contentsOfDirectory(atPath: dossier.path)) ?? ["?"]).isEmpty { try? fm.removeItem(at: dossier) }
        return (deplaces, restes)
    }
}



/// Les indices qui font une photo de code (refonte HUGO 06/12/2026). Une photo de code, c'est le photographe qui vient
/// de changer le code de son boîtier et qui fait UNE photo repère : elle est ISOLÉE (aucune des photos d'avant du
/// même boîtier n'a son code, très peu de photos d'après l'ont). Le repère peut être (HUGO 07/12/2026) : l'appareil
/// pointé vers le ciel ou le plafond (image VIDE, ni cheval ni cavalier), le panneau d'affichage, ou le numéro sur
/// la têtière du cheval (le NUMÉRO DU DOSSARD se lit dans l'image ; le cheval peut alors être dans la photo). Le regard sur l'image combine la Mémoire (catégorie « code »), les étiquettes d'Apple (Vision) et
/// l'ancienne analyse « ciel ou plafond uniforme ». Rien n'est décidé ici : la photo est seulement PROPOSÉE dans
/// « À valider », et aucun code n'est changé sans HUGO.
public struct IndicesCode: Sendable, Equatable {
    /// Aucune des photos d'avant du même boîtier n'a le même code (obligatoire).
    public var avantIsole = false
    /// Photos d'après du même boîtier déjà arrivées, et parmi elles celles qui ont le même code.
    public var apresVues = 0
    public var apresMemeCode = 0
    /// Vote de la Mémoire (0 à 1), nil tant que « code » n'a pas ses 20 exemples.
    public var memoire: Double?
    /// Cheval ou cavalier vu par Apple (0 à 1), personne repérée.
    public var sujet = 0.0
    public var humain = false
    /// Ciel, nuages, plafond, toit, lampes vus par Apple (0 à 1).
    public var cielPlafond = 0.0
    /// Ancienne analyse : image presque uniforme, bleue ou grise et claire.
    public var analyseVide = false
    /// Le numéro du dossard du code se lit dans l'image (panneau d'affichage, têtière).
    public var numeroLu = false
    /// Même code que les photos d'avant : le photographe n'a pas changé le code de son boîtier (HUGO 10/12/2026).
    /// La photo n'est alors proposée que si la Mémoire est sûre à `seuilMemeCode` au moins.
    public var memeCode = false
    /// Code proposé d'après un numéro lu dans la photo (panneau, têtière), quand le boîtier n'a pas été changé.
    public var codeLu = ""

    /// Mémoire exigée pour une photo de code dont le code n'a pas changé. Mesuré sur le concours du 06/12/2026
    /// (4 062 photos au même code) : 4 060 sous 10 %, les 2 vraies photos de code à 17 et 18 %. Ce n'est qu'une
    /// proposition dans « À valider » : une fausse alerte coûte un clic.
    public static let seuilMemeCode = 0.15

    public init() {}

    /// Photos d'après à attendre (au plus) avant de décider.
    public static let apresAttendues = 5
    /// Au-delà de ce nombre de photos d'après au même code, la photo n'est plus « isolée ».
    public static let apresMaxi = 2

    /// L'image a l'air vide (ciel, plafond), d'après la Mémoire et les autres regards.
    public var imageVide: Bool {
        if let m = memoire, m >= 0.7 { return true }          // la Mémoire est sûre d'elle
        if let m = memoire, m < 0.2 { return false }          // la Mémoire dit clairement non
        let sansSujet = sujet < 0.3 && !humain
        return sansSujet && (cielPlafond >= 0.3 || analyseVide || (memoire ?? 0) >= 0.5)
    }

    public var apresIsole: Bool { apresMemeCode <= IndicesCode.apresMaxi }

    /// L'image ressemble à une photo repère : vide (ciel, plafond) ou numéro du dossard lisible.
    public var imageRepere: Bool { imageVide || numeroLu || (memoire ?? 0) >= 0.7 }

    /// Proposée comme photo de code. Isolée APRÈS toujours exigée pour un numéro lu : la 1re photo d'un cavalier montre
    /// souvent son numéro (tapis, têtière), mais elle est suivie de beaucoup de photos au même code.
    public var estCode: Bool {
        if memeCode { return (memoire ?? 0) >= IndicesCode.seuilMemeCode }
        return avantIsole && imageRepere && (apresIsole || (!numeroLu && (memoire ?? 0) >= 0.85))
    }

    /// Confiance affichée (0 à 100).
    public var confiance: Int {
        if memeCode { return Int(((memoire ?? 0) * 80).rounded()) }
        var c = 0.0
        if let m = memoire { c = 0.5 * m } else { c = 0.25 }
        if numeroLu { c += 0.35 } else {
            if sujet < 0.3 && !humain { c += 0.2 }
            if cielPlafond >= 0.3 || analyseVide { c += 0.15 }
        }
        if apresIsole { c += 0.15 }
        return Int((min(c, 1) * 100).rounded())
    }

    /// Les raisons, en clair, pour HUGO.
    public var texte: String {
        var l: [String] = []
        if memeCode {
            l.append("même code que les photos d'avant : code pas changé sur le boîtier ?")
            if !codeLu.isEmpty { l.append("numéro lu dans la photo : \(codeLu)") }
            if let m = memoire { l.append("Mémoire \(Int((m * 100).rounded())) %") }
            return l.joined(separator: ", ")
        }
        if avantIsole { l.append("code différent des photos d'avant") }
        l.append(apresMemeCode == 0 ? "aucune photo d'après avec ce code"
                 : "\(apresMemeCode) photo\(apresMemeCode > 1 ? "s" : "") d'après avec ce code")
        if numeroLu { l.append("numéro du dossard lu dans la photo") }
        if sujet < 0.3 && !humain { l.append("ni cheval ni cavalier") }
        if cielPlafond >= 0.3 { l.append("ciel ou plafond") } else if analyseVide { l.append("image presque unie") }
        if let m = memoire { l.append("Mémoire \(Int((m * 100).rounded())) %") } else { l.append("Mémoire pas encore prête") }
        return l.joined(separator: ", ")
    }
}

/// Regard sur l'image d'une photo de code possible. Utilisable par plusieurs photos à la fois : la mémoire est relue
/// en arrière-plan (toutes les 2 minutes au plus), jamais pendant le tri d'une photo. Seules les photos dont le code
/// change par rapport à la photo d'avant du même boîtier sont regardées : c'est rare, donc ça ne charge pas le Mac.
final class DetecteurCode {
    private let memoire: Memoire?
    private let cache: URL
    private let verrou = NSLock()
    private var courante: Reconnaissance?
    private var relueLe = Date.distantPast
    private var enLecture = false
    private var versionLue = -1
    private static let fileLecture = DispatchQueue(label: "tri-photo.detecteur-code", qos: .utility)

    init(memoire: Memoire?, cache: URL) {
        self.memoire = memoire
        self.cache = cache
    }

    private func relireSiBesoin() {
        guard let memoire else { return }
        verrou.lock()
        let faut = !enLecture && (courante == nil || Date().timeIntervalSince(relueLe) > 120
                                  || memoire.version != versionLue)
        if faut { enLecture = true }
        verrou.unlock()
        guard faut else { return }
        DetecteurCode.fileLecture.async { [weak self] in
            guard let self else { return }
            let version = memoire.version          // lue AVANT : un ajout pendant la lecture sera relu la fois suivante
            let r = Reconnaissance(memoire: memoire, cache: self.cache)
            r.actualiser(forcer: true)
            self.verrou.lock()
            self.courante = r
            self.relueLe = Date()
            self.versionLue = version
            self.enLecture = false
            self.verrou.unlock()
        }
    }

    /// Pour l'essai : relit la mémoire tout de suite (sans attendre l'arrière-plan).
    func relireMaintenant() {
        guard let memoire else { return }
        let version = memoire.version
        let r = Reconnaissance(memoire: memoire, cache: cache)
        r.actualiser(forcer: true)
        verrou.lock()
        courante = r
        relueLe = Date()
        versionLue = version
        verrou.unlock()
    }

    /// Photo dont le code n'a PAS changé : seulement le vote de la Mémoire (une empreinte, quelques dizaines de ms).
    /// Si elle y croit assez (seuilMemeCode), lecture des numéros dans la photo pour proposer un code. nil : Mémoire pas prête.
    func regarderMemeCode(_ im: CGImage, url: URL?, code: CodePassage) -> IndicesCode? {
        relireSiBesoin()
        verrou.lock()
        let r = courante
        verrou.unlock()
        guard let r, let v = Reconnaissance.empreinte(im) else { return nil }
        verrou.lock()
        let m = r.ressemblanceCode(v)
        verrou.unlock()
        guard let m else { return nil }
        var ind = IndicesCode()
        ind.memeCode = true
        ind.memoire = m
        if m >= IndicesCode.seuilMemeCode, let url, let grande = Memoire.image(url, cote: 2048) {
            // un seul numéro de 1 à 3 chiffres, différent du dossard actuel : c'est sans doute le bon dossard
            let actuel = String(code.dossard.drop { $0 == "0" })
            let n = DetecteurCode.numeros(grande).filter { $0.count <= 3 && $0 != actuel }
            if n.count == 1, let d = n.first { ind.codeLu = CodePassage(epreuve: code.epreuve, dossard: d).texte }
        }
        return ind
    }

    /// Le regard sur l'image seulement (les indices d'avant / d'après sont remplis par le moteur). `url` et `code` :
    /// pour lire le numéro du dossard dans la photo (panneau d'affichage, têtière), sur une image plus grande.
    func regarder(_ im: CGImage, url: URL?, code: CodePassage?) -> IndicesCode {
        relireSiBesoin()
        var ind = IndicesCode()
        verrou.lock()
        let r = courante
        verrou.unlock()
        if let r, let v = Reconnaissance.empreinte(im) {
            verrou.lock()
            ind.memoire = r.ressemblanceCode(v)
            verrou.unlock()
        }
        let e = DetecteurCode.etiquettes(im)
        ind.sujet = e.sujet
        ind.humain = e.humain
        ind.cielPlafond = e.vide
        ind.analyseVide = Analyse.analyser(im)?.scene == .code
        if let url, let code, let grande = Memoire.image(url, cote: 2048) {
            ind.numeroLu = DetecteurCode.numeros(grande).contains(String(code.dossard.drop { $0 == "0" }))
        }
        return ind
    }

    /// Nombres lus dans l'image (lecture de texte d'Apple), sans les zéros de tête. Quelques dixièmes de seconde :
    /// seulement pour les photos dont le code change.
    static func numeros(_ im: CGImage) -> Set<String> {
        let r = VNRecognizeTextRequest()
        r.recognitionLevel = .accurate
        r.usesLanguageCorrection = false
        r.minimumTextHeight = 0.02
        do {
            try VNImageRequestHandler(cgImage: im, options: [:]).perform([r])
        } catch {
            return []
        }
        var l = Set<String>()
        for o in r.results ?? [] {
            for t in o.topCandidates(3) {
                // chaque suite de chiffres, isolée (« 45 », « N°45 », « 45 · DUPONT »)
                var courant = ""
                for ch in t.string + " " {
                    if ch.isASCII && ch.isNumber { courant.append(ch) } else {
                        let n = String(courant.drop { $0 == "0" })
                        if !n.isEmpty && n.count <= 4 { l.insert(n) }
                        courant = ""
                    }
                }
            }
        }
        return l
    }

    // Mots cherchés dans les étiquettes d'Apple (on ne garde que ceux qui existent sur ce Mac).
    static let motsSujet = ["horse", "equine", "equestrian", "rodeo", "jockey", "people", "person", "adult", "child", "rider"]
    static let motsVide = ["sky", "cloud", "ceiling", "roof", "rafter", "lamp", "chandelier", "spotlight", "light"]

    /// L'étiquette parle de ciel ou de plafond : mots ENTIERS (« light » ne doit pas prendre « sunlight » ou
    /// « daylight »), sauf « cloud » qui prend aussi « clouds » / « cloudy ».
    /// Cheval ou personne : mots entiers aussi (« personal » ne compte pas), pluriel en « s » accepté.
    static func estSujet(_ etiquette: String) -> Bool {
        let mots = etiquette.lowercased().split { !$0.isLetter }.map(String.init)
        return mots.contains { m in motsSujet.contains(m) || (m.hasSuffix("s") && motsSujet.contains(String(m.dropLast()))) }
    }

    static func estVide(_ etiquette: String) -> Bool {
        let mots = etiquette.lowercased().split { !$0.isLetter }.map(String.init)
        return mots.contains { m in motsVide.contains(m) || m.hasPrefix("cloud") }
    }

    /// Étiquettes d'Apple (classement d'image + personnes) : cheval/cavalier, ciel/plafond. Une seule passe Vision.
    static func etiquettes(_ im: CGImage) -> (sujet: Double, vide: Double, humain: Bool) {
        let classe = VNClassifyImageRequest()
        let humains = VNDetectHumanRectanglesRequest()
        do {
            try VNImageRequestHandler(cgImage: im, options: [:]).perform([classe, humains])
        } catch {
            return (0, 0, false)
        }
        var sujet = 0.0, vide = 0.0
        for o in classe.results ?? [] {
            let id = o.identifier.lowercased()
            let x = Double(o.confidence)
            if estSujet(id) { sujet = max(sujet, x) }
            if estVide(id) { vide = max(vide, x) }
        }
        let humain = (humains.results ?? []).contains { $0.confidence > 0.5 }
        return (sujet, vide, humain)
    }
}

extension Memoire {
    /// Essai sans l'app (essai-moteur --codes) : rejoue la détection des photos de code sur un dossier de photos d'un
    /// concours (codes lus dans le Copyright, boîtier et heure dans l'EXIF). Rien n'est modifié. Renvoie une ligne
    /// par photo regardée (celles dont le code change par rapport à la photo d'avant du même boîtier).
    public static func essaiCodes(_ photos: [URL], memoire: Memoire?, cache: URL) -> [(url: URL, code: String, indices: IndicesCode)] {
        struct P { let url: URL; let boitier: String; let prise: Date; let code: String }
        var l: [P] = []
        for u in photos {
            guard let i = TraitementPhoto.infos(u), let prise = i.prise else { continue }
            // Photos déjà passées dans l'app (dossier Lightroom) : le Copyright a pu être corrigé depuis (par une photo de
            // code justement) ; le code d'ORIGINE du photographe est gardé dans Job Identifier. C'est lui qui compte.
            var origine = ""
            if let src = CGImageSourceCreateWithURL(u as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
               let pr = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
               let iptc = pr[kCGImagePropertyIPTCDictionary] as? [CFString: Any] {
                origine = (iptc[kCGImagePropertyIPTCOriginalTransmissionReference] as? String) ?? ""
            }
            let code = CodePassage.lire(origine) ?? CodePassage.lire(i.copyright)
            l.append(P(url: u, boitier: i.boitier, prise: prise, code: code?.texte ?? ""))
        }
        let det = DetecteurCode(memoire: memoire, cache: cache)
        det.relireMaintenant()
        var res: [(url: URL, code: String, indices: IndicesCode)] = []
        for (_, groupe) in Dictionary(grouping: l, by: \.boitier) {
            let g = groupe.sorted { $0.prise < $1.prise }
            for (k, p) in g.enumerated() where !p.code.isEmpty {
                let avant = g[max(0, k - 3)..<k]
                guard let im = Memoire.image(p.url, cote: 384) else { continue }
                if avant.contains(where: { $0.code == p.code }) {
                    // code pas changé sur le boîtier : la Mémoire seule (HUGO 10/12/2026)
                    if let c = CodePassage.lire(p.code), c.special != .inconnu,
                       let ind = det.regarderMemeCode(im, url: p.url, code: c), ind.estCode {
                        res.append((p.url, p.code, ind))
                    }
                    continue
                }
                var ind = det.regarder(im, url: p.url, code: CodePassage.lire(p.code))
                ind.avantIsole = true
                let apres = g[(k + 1)..<min(g.count, k + 1 + IndicesCode.apresAttendues)]
                ind.apresVues = apres.count
                ind.apresMemeCode = apres.filter { $0.code == p.code }.count
                res.append((p.url, p.code, ind))
            }
        }
        return res.sorted { $0.url.lastPathComponent < $1.url.lastPathComponent }
    }
}
