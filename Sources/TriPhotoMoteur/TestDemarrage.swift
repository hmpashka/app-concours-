import AppKit
import CoreGraphics
import Foundation
import ImageIO
import TriPhotoCommun
import UniformTypeIdentifiers

// Photo test au « Démarrer la journée » (demande HUGO, 29/11/2026) : une photo fabriquée par l'app refait le trajet
// d'une vraie photo et chaque étape est vérifiée. Essai du 29/11 : Lightroom renommait les photos à l'import, plus
// aucun original n'était retrouvé et les changements de code se perdaient sans rien dire → la photo test passe par
// Lightroom et doit revenir dans le dossier de travail SOUS LE MÊME NOM.
//
// Règles : rien n'est envoyé en ligne ; sur le NAS, la copie est écrite dans « _Test Groom Pix », relue puis effacée
// (dossier compris) ; la photo test reste dans Lightroom (HUGO la supprime d'un clic) ; aucune vraie photo touchée.

/// Une ligne du test.
public struct EtapeTest: Sendable, Identifiable, Equatable {
    public enum Etat: Sendable, Equatable { case enCours, ok, probleme, neutre }
    public var id: String
    public var titre: String
    public var detail: String
    public var etat: Etat
    public var duree: Double?

    public init(id: String, titre: String, detail: String = "", etat: Etat = .enCours, duree: Double? = nil) {
        self.id = id
        self.titre = titre
        self.detail = detail
        self.etat = etat
        self.duree = duree
    }
}

public struct ConfigTest: Sendable {
    public var importLightroom: URL
    public var travailLightroom: URL?
    public var serveur: URL
    public var reception: URL
    public var cube: FichierCube?
    public var cote: Int
    public var qualite: Int
    /// Attente maximum de Lightroom (secondes).
    public var attenteLightroom: Double

    public init(importLightroom: URL, travailLightroom: URL?, serveur: URL, reception: URL, cube: FichierCube?,
                cote: Int, qualite: Int, attenteLightroom: Double = 120) {
        self.importLightroom = importLightroom
        self.travailLightroom = travailLightroom
        self.serveur = serveur
        self.reception = reception
        self.cube = cube
        self.cote = cote
        self.qualite = qualite
        self.attenteLightroom = attenteLightroom
    }
}

public enum TestDemarrage {
    /// Nom de la photo test (« TEST_GROOMPIX-0802.JPG ») : unique à la minute, reconnaissable dans Lightroom.
    public static func nomPhoto(_ d: Date = Date()) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute, .second], from: d)
        return String(format: "TEST_GROOMPIX-%02d%02d%02d.JPG", c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
    }

    /// Lance le test sur une file de fond. `etape` est appelé à chaque changement (sur une file quelconque).
    public static func lancer(_ c: ConfigTest, etape: @escaping @Sendable (EtapeTest) -> Void, fini: @escaping @Sendable () -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            executer(c, etape: etape)
            fini()
        }
    }

    private static func executer(_ c: ConfigTest, etape: @escaping @Sendable (EtapeTest) -> Void) {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent("GroomPix-test-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temp) }
        let nom = nomPhoto()
        let photo = temp.appendingPathComponent(nom)

        func chrono<T>(_ f: () throws -> T) rethrows -> (T, Double) {
            let t = Date()
            let r = try f()
            return (r, Date().timeIntervalSince(t))
        }

        // 1. Photo fabriquée
        etape(EtapeTest(id: "photo", titre: "Photo test créée"))
        let (creee, d1) = chrono { fabriquer(photo) }
        guard creee else {
            etape(EtapeTest(id: "photo", titre: "Photo test créée", detail: "impossible de fabriquer la photo test", etat: .probleme))
            return
        }
        etape(EtapeTest(id: "photo", titre: "Photo test créée", detail: "\(nom), code #00_00", etat: .ok, duree: d1))

        // 2. Code et champs IPTC écrits dans l'original, puis relus
        etape(EtapeTest(id: "iptc", titre: "Code et champs IPTC"))
        do {
            let (_, d) = try chrono {
                try TraitementPhoto.reecrireMetadonnees(photo, motsCles: ["TEST Groom Pix"], codeOrigine: "#00_00", copyright: "#00_00")
            }
            let relu = TraitementPhoto.infos(photo).flatMap { CodePassage.lire($0.copyright) }
            if relu?.texte == "#00_00" {
                etape(EtapeTest(id: "iptc", titre: "Code et champs IPTC", detail: "écrits puis relus : copyright #00_00, Job Identifier (image pas recompressée)", etat: .ok, duree: d))
            } else {
                etape(EtapeTest(id: "iptc", titre: "Code et champs IPTC", detail: "écrits mais pas relus correctement", etat: .probleme, duree: d))
            }
        } catch {
            etape(EtapeTest(id: "iptc", titre: "Code et champs IPTC", detail: error.localizedDescription, etat: .probleme))
        }

        // 3. Copie compressée avec le .cube
        etape(EtapeTest(id: "copie", titre: "Copie \(c.cote) px" + (c.cube == nil ? "" : " + .cube")))
        let copie = temp.appendingPathComponent("copie-" + nom)
        do {
            let (_, d) = try chrono {
                try TraitementPhoto.fabriquerCopie(de: photo, vers: copie, cote: c.cote, qualite: c.qualite, cube: c.cube,
                                                   copyright: "#00_00", priseEXIF: nil)
            }
            etape(EtapeTest(id: "copie", titre: "Copie \(c.cote) px" + (c.cube == nil ? "" : " + .cube"),
                            detail: c.cube == nil ? "faite (pas de fichier .cube réglé)" : "faite avec le .cube", etat: c.cube == nil ? .neutre : .ok, duree: d))
        } catch {
            etape(EtapeTest(id: "copie", titre: "Copie", detail: error.localizedDescription, etat: .probleme))
        }

        // 4. NAS du stand : écrite, relue, effacée
        etape(EtapeTest(id: "nas", titre: "NAS du stand"))
        if !fm.fileExists(atPath: c.serveur.path) {
            etape(EtapeTest(id: "nas", titre: "NAS du stand", detail: "introuvable (\(c.serveur.path)) : est-il branché ?", etat: .probleme))
        } else if fm.fileExists(atPath: copie.path) {
            let dossier = c.serveur.appendingPathComponent("_Test Groom Pix", isDirectory: true)
            let cible = dossier.appendingPathComponent(nom)
            let t = Date()
            do {
                try fm.createDirectory(at: dossier, withIntermediateDirectories: true)
                try? fm.removeItem(at: cible)
                try fm.copyItem(at: copie, to: cible)
                let pareil = (try? Data(contentsOf: cible)) == (try? Data(contentsOf: copie))
                try? fm.removeItem(at: cible)
                if (try? fm.contentsOfDirectory(atPath: dossier.path))?.filter({ !$0.hasPrefix(".") }).isEmpty ?? false {
                    try? fm.removeItem(at: dossier)
                }
                etape(EtapeTest(id: "nas", titre: "NAS du stand",
                                detail: pareil ? "copie écrite, relue (identique) puis effacée" : "copie écrite mais différente à la relecture",
                                etat: pareil ? .ok : .probleme, duree: Date().timeIntervalSince(t)))
            } catch {
                etape(EtapeTest(id: "nas", titre: "NAS du stand", detail: "écriture impossible : \(error.localizedDescription)", etat: .probleme))
            }
        } else {
            etape(EtapeTest(id: "nas", titre: "NAS du stand", detail: "pas essayé (la copie n'a pas pu être faite)", etat: .probleme))
        }

        // 5. Place sur les disques
        func libre(_ u: URL) -> Int64? {
            (try? u.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
                ?? (try? u.resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity.map(Int64.init)
        }
        let mac = libre(c.reception), nas = libre(c.serveur)
        let go = { (o: Int64?) in o.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "?" }
        let peu = (mac.map { $0 < 20_000_000_000 } ?? false) || (nas.map { $0 < 5_000_000_000 } ?? false)
        etape(EtapeTest(id: "place", titre: "Place sur les disques", detail: "Mac \(go(mac)) libres · NAS \(go(nas)) libres",
                        etat: peu ? .probleme : .ok))

        // 6. Lightroom : importée, et retrouvée dans le dossier de travail sous le même nom
        let titreLR = "Lightroom"
        etape(EtapeTest(id: "lr", titre: titreLR, detail: "photo test posée dans le dossier d'import, on attend Lightroom…"))
        guard let travail = c.travailLightroom, fm.fileExists(atPath: travail.path) else {
            etape(EtapeTest(id: "lr", titre: titreLR, detail: "dossier de travail Lightroom pas réglé ou introuvable : les changements de code et les suppressions ne pourront pas suivre l'original", etat: .probleme))
            return
        }
        let dansImport = c.importLightroom.appendingPathComponent(nom)
        do { try fm.copyItem(at: photo, to: dansImport) } catch {
            etape(EtapeTest(id: "lr", titre: titreLR, detail: "dossier d'import pas accessible : \(error.localizedDescription)", etat: .probleme))
            return
        }
        let debut = Date()
        while Date().timeIntervalSince(debut) < c.attenteLightroom {
            Thread.sleep(forTimeInterval: 4)
            if let trouve = chercher(nom, dans: travail) {
                etape(EtapeTest(id: "lr", titre: titreLR,
                                detail: "importée et retrouvée dans le dossier de travail sous le même nom (\(trouve.deletingLastPathComponent().lastPathComponent)). Tu peux la supprimer dans Lightroom.",
                                etat: .ok, duree: Date().timeIntervalSince(debut)))
                return
            }
            let attente = Int(Date().timeIntervalSince(debut))
            etape(EtapeTest(id: "lr", titre: titreLR, detail: "on attend Lightroom… \(attente) s"))
        }
        if fm.fileExists(atPath: dansImport.path) {
            try? fm.removeItem(at: dansImport)
            etape(EtapeTest(id: "lr", titre: titreLR, detail: "Lightroom n'a pas pris la photo dans le dossier d'import en \(Int(c.attenteLightroom)) s : Lightroom est-il ouvert, l'import automatique activé, sur le bon dossier ?", etat: .probleme))
        } else {
            etape(EtapeTest(id: "lr", titre: titreLR, detail: "Lightroom a pris la photo mais elle n'est pas dans le dossier de travail sous son nom : Lightroom RENOMME les photos à l'import (décoche le renommage dans les réglages de l'import automatique) ou les range ailleurs que le dossier de travail réglé.", etat: .probleme))
        }
    }

    /// Cherche un fichier par son nom dans le dossier de travail (sous-dossiers compris, fichiers cachés ignorés).
    static func chercher(_ nom: String, dans dossier: URL) -> URL? {
        guard let e = FileManager.default.enumerator(at: dossier, includingPropertiesForKeys: nil,
                                                     options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return nil }
        for case let u as URL in e where u.lastPathComponent.caseInsensitiveCompare(nom) == .orderedSame { return u }
        return nil
    }

    /// Fabrique une photo test 1800 × 1200 (bleu nuit et or, « PHOTO TEST Groom Pix #00_00 »), avec une date EXIF.
    static func fabriquer(_ url: URL) -> Bool {
        let l = 1800, h = 1200
        guard let ctx = CGContext(data: nil, width: l, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
        let couleurs = [CGColor(red: 0.055, green: 0.165, blue: 0.278, alpha: 1), CGColor(red: 0.79, green: 0.64, blue: 0.29, alpha: 1)]
        if let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: couleurs as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: l, y: h), options: [])
        }
        // texte
        let ns = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ns
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let attributs: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: 120),
                                                       .foregroundColor: NSColor(white: 0.97, alpha: 1), .paragraphStyle: style]
        ("PHOTO TEST\nGroom Pix\n#00_00" as NSString).draw(in: CGRect(x: 0, y: 260, width: l, height: 700), withAttributes: attributs)
        NSGraphicsContext.restoreGraphicsState()
        guard let image = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return false }
        let f = DateFormatter()
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        let proprietes: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.85,
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: f.string(from: Date())],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "Groom Pix test"],
        ]
        CGImageDestinationAddImage(dest, image, proprietes as CFDictionary)
        return CGImageDestinationFinalize(dest)
    }
}
