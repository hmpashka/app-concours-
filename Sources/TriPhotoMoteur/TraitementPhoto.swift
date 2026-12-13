import CoreImage
import Foundation
import ImageIO
import TriPhotoCommun
import UniformTypeIdentifiers

/// Ce que le moteur lit dans l'en-tête d'une photo (sans décoder l'image).
struct InfosPhoto {
    var priseEXIF: String?        // « 2026:11:29 14:32:07 », heure de l'appareil
    var prise: Date?
    var boitier: String           // modèle + numéro de série
    var copyright: String         // là où le photographe met son code
}

enum TraitementPhoto {
    enum Erreur: Error, LocalizedError {
        case illisible(String)
        case ecriture(String)
        var errorDescription: String? {
            switch self {
            case .illisible(let s): return "Photo illisible : \(s)"
            case .ecriture(let s): return "Écriture impossible : \(s)"
            }
        }
    }

    // MARK: - Lecture

    static func infos(_ url: URL) -> InfosPhoto? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return nil }
        let exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let iptc = p[kCGImagePropertyIPTCDictionary] as? [CFString: Any] ?? [:]
        let aux = p[kCGImagePropertyExifAuxDictionary] as? [CFString: Any] ?? [:]

        let priseEXIF = (exif[kCGImagePropertyExifDateTimeOriginal] as? String) ?? (tiff[kCGImagePropertyTIFFDateTime] as? String)
        var prise: Date?
        if let t = priseEXIF {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy:MM:dd HH:mm:ss"
            prise = f.date(from: t)
            if let sub = exif[kCGImagePropertyExifSubsecTimeOriginal] as? String, let v = Double("0." + sub) { prise? += v }
        }
        let modele = (tiff[kCGImagePropertyTIFFModel] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let serie = ((exif[kCGImagePropertyExifBodySerialNumber] as? String) ?? (aux[kCGImagePropertyExifAuxSerialNumber] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let boitier = [modele, serie].filter { !$0.isEmpty }.joined(separator: " ")
        let copyright = ((tiff[kCGImagePropertyTIFFCopyright] as? String) ?? (iptc[kCGImagePropertyIPTCCopyrightNotice] as? String) ?? "")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
        return InfosPhoto(priseEXIF: priseEXIF, prise: prise, boitier: boitier.isEmpty ? "Appareil inconnu" : boitier,
                          copyright: copyright)
    }

    /// Photo mal transférée ? Fin de fichier JPEG absente, ou image impossible à décoder.
    /// Le décodage se fait en petit (vignette de 256 px) : rapide et sans charger la photo entière.
    static func estAbimee(_ url: URL) -> Bool { controler(url, cote: 256, redressee: false) == nil }

    /// Contrôle d'une photo reçue ET aperçu pour l'analyse (sol, code, netteté), en UNE seule lecture
    /// (analyse du 30/11/2026 : avant, la photo était décodée une fois pour le contrôle, une fois pour l'analyse).
    /// nil : photo mal transférée (fin de fichier JPEG absente, ou image impossible à décoder).
    /// Mêmes réglages de décodage que l'analyse (`Analyse.cote`, redressée) : résultats d'analyse identiques.
    static func controler(_ url: URL, cote: Int = Analyse.cote, redressee: Bool = true) -> CGImage? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        let taille = (try? h.seekToEnd()) ?? 0
        guard taille > 1024 else { return nil }
        // Les deux derniers octets d'un JPEG complet sont FF D9 (parfois suivis de quelques octets de bourrage).
        try? h.seek(toOffset: taille - 32)
        let fin = (try? h.read(upToCount: 32)) ?? Data()
        let bytes = [UInt8](fin)
        guard bytes.indices.dropLast().contains(where: { bytes[$0] == 0xFF && bytes[$0 + 1] == 0xD9 }) else { return nil }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetStatus(src) == .statusComplete else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceCreateThumbnailWithTransform: redressee,
                                     kCGImageSourceThumbnailMaxPixelSize: cote,
                                     kCGImageSourceShouldCacheImmediately: false]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    // MARK: - Copie compressée (.cube)

    /// Un contexte Core Image partagé (carte graphique), créé une seule fois.
    static let contexte = CIContext(options: [.cacheIntermediates: false, .priorityRequestLow: true])
    static let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

    /// Réduction propre de la photo à `cote` px (côté le plus long), orientation appliquée.
    ///
    /// HUGO 13/12/2026 : « les photos sont trop dégradées, la compression fait un effet peinture ». Avant, l'image
    /// était décodée directement à la taille finale par ImageIO (réduction rapide mais molle, détails écrasés), puis
    /// compressée à 56 % par l'encodeur d'Apple, plus dur que celui de la v00 à réglage égal : aplats, crinières
    /// et robes « peintes ». Maintenant : décodage à 2 × la taille (toujours réduit dès le décodage JPEG, donc
    /// léger), réduction Lanczos sur la carte graphique, puis une accentuation douce qui rend le piqué perdu par la
    /// réduction. Coût à mesurer sur le Mac (essai-moteur) : quelques dizaines de ms de plus par photo attendues.
    static func reduire(_ src: CGImageSource, cote: Int) -> CIImage? {
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: cote * 2,
                                     kCGImageSourceShouldCacheImmediately: false]
        guard let grande = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        var image = CIImage(cgImage: grande)
        let cotePlusLong = max(grande.width, grande.height)
        guard cotePlusLong > cote else { return image }          // photo déjà plus petite : on n'agrandit jamais
        let echelle = Double(cote) / Double(cotePlusLong)
        if let f = CIFilter(name: "CILanczosScaleTransform") {
            f.setValue(image.clampedToExtent(), forKey: kCIInputImageKey)
            f.setValue(echelle, forKey: kCIInputScaleKey)
            f.setValue(1.0, forKey: kCIInputAspectRatioKey)
            if let s = f.outputImage { image = s }
        }
        // taille exacte (pixels entiers), sans bord flou
        let largeur = (Double(grande.width) * echelle).rounded(), hauteur = (Double(grande.height) * echelle).rounded()
        if let f = CIFilter(name: "CIUnsharpMask") {             // accentuation douce, comme « écran » de Lightroom
            f.setValue(image, forKey: kCIInputImageKey)
            f.setValue(0.8, forKey: kCIInputRadiusKey)
            f.setValue(0.35, forKey: kCIInputIntensityKey)
            if let s = f.outputImage { image = s }
        }
        return image.cropped(to: CGRect(x: 0, y: 0, width: largeur, height: hauteur))
    }

    /// Copie pour le serveur local : redressée, côté le plus long = cote, .cube appliqué, sRGB, JPEG qualité %.
    /// Métadonnées gardées : Copyright (le code) et date de prise de vue. L'original n'est pas touché.
    static func fabriquerCopie(de url: URL, vers final: URL, cote: Int, qualite: Int, cube: FichierCube?,
                               copyright: String, priseEXIF: String?) throws {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { throw Erreur.illisible(url.lastPathComponent) }
        guard var image = reduire(src, cote: cote) else { throw Erreur.illisible(url.lastPathComponent) }
        if let cube {
            let filtre = CIFilter(name: "CIColorCubeWithColorSpace")!
            filtre.setValue(cube.taille, forKey: "inputCubeDimension")
            filtre.setValue(cube.valeurs.withUnsafeBufferPointer { Data(buffer: $0) }, forKey: "inputCubeData")
            filtre.setValue(srgb, forKey: "inputColorSpace")
            filtre.setValue(image, forKey: kCIInputImageKey)
            if let sortie = filtre.outputImage { image = sortie }
        }
        guard let rendu = contexte.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: srgb)
        else { throw Erreur.ecriture("rendu de \(url.lastPathComponent)") }

        var tiff: [CFString: Any] = [:]
        if !copyright.isEmpty { tiff[kCGImagePropertyTIFFCopyright] = copyright }
        var exif: [CFString: Any] = [:]
        if let p = priseEXIF { exif[kCGImagePropertyExifDateTimeOriginal] = p }
        let props: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: Double(qualite) / 100,
                                      kCGImagePropertyTIFFDictionary: tiff,
                                      kCGImagePropertyExifDictionary: exif]
        try ecrireSansJamaisDemiFichier(final) { provisoire in
            guard let dest = CGImageDestinationCreateWithURL(provisoire as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
            else { throw Erreur.ecriture(provisoire.path) }
            CGImageDestinationAddImage(dest, rendu, props as CFDictionary)
            guard CGImageDestinationFinalize(dest) else { throw Erreur.ecriture(final.path) }
        }
    }

    // MARK: - IPTC dans l'original, sans recompression

    /// Écrit l'original vers `final` avec les champs IPTC, sans décoder ni recompresser l'image : seules les
    /// métadonnées changent (CGImageDestinationCopyImageSource). Le fichier de départ n'est pas modifié.
    /// `copyright` : le code validé par HUGO, écrit à la place de celui du photographe (nil : on ne touche pas).
    static func copierAvecIPTC(de url: URL, vers final: URL, motsCles: [String], codeOrigine: String,
                               copyright: String? = nil) throws {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { throw Erreur.illisible(url.lastPathComponent) }
        let meta = CGImageSourceCopyMetadataAtIndex(src, 0, nil).flatMap { CGImageMetadataCreateMutableCopy($0) }
            ?? CGImageMetadataCreateMutable()
        if let copyright, !copyright.isEmpty {
            CGImageMetadataSetValueMatchingImageProperty(meta, kCGImagePropertyTIFFDictionary,
                                                         kCGImagePropertyTIFFCopyright, copyright as CFString)
            CGImageMetadataSetValueMatchingImageProperty(meta, kCGImagePropertyIPTCDictionary,
                                                         kCGImagePropertyIPTCCopyrightNotice, copyright as CFString)
        }
        if !motsCles.isEmpty {
            CGImageMetadataSetValueMatchingImageProperty(meta, kCGImagePropertyIPTCDictionary,
                                                         kCGImagePropertyIPTCKeywords, motsCles as CFArray)
        }
        if !codeOrigine.isEmpty {
            // « Identifiant de la tâche » (Job Identifier) dans Lightroom : garde le code d'origine du photographe.
            CGImageMetadataSetValueMatchingImageProperty(meta, kCGImagePropertyIPTCDictionary,
                                                         kCGImagePropertyIPTCOriginalTransmissionReference,
                                                         codeOrigine as CFString)
        }
        guard let type = CGImageSourceGetType(src) else { throw Erreur.illisible(url.lastPathComponent) }
        try ecrireSansJamaisDemiFichier(final) { provisoire in
            guard let dest = CGImageDestinationCreateWithURL(provisoire as CFURL, type, 1, nil)
            else { throw Erreur.ecriture(provisoire.path) }
            let opts: [CFString: Any] = [kCGImageDestinationMetadata: meta,
                                         kCGImageDestinationMergeMetadata: true]
            var err: Unmanaged<CFError>?
            guard CGImageDestinationCopyImageSource(dest, src, opts as CFDictionary, &err) else {
                throw Erreur.ecriture(err?.takeRetainedValue().localizedDescription ?? final.path)
            }
        }
    }

    /// Réécrit les métadonnées d'une photo là où elle est (import, tampon ou dossier de travail de Lightroom),
    /// sans toucher l'image : nouvelle version écrite à côté, puis remplacement.
    static func reecrireMetadonnees(_ url: URL, motsCles: [String], codeOrigine: String, copyright: String?) throws {
        try copierAvecIPTC(de: url, vers: url, motsCles: motsCles, codeOrigine: codeOrigine, copyright: copyright)
    }

    // MARK: - Outils

    /// Écrit dans un fichier caché « .nom.part » du même dossier, puis le renomme : ni Lightroom ni le serveur ne
    /// voient jamais un fichier à moitié écrit.
    static func ecrireSansJamaisDemiFichier(_ final: URL, _ ecrire: (URL) throws -> Void) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: final.deletingLastPathComponent(), withIntermediateDirectories: true)
        let provisoire = final.deletingLastPathComponent().appendingPathComponent(".\(final.lastPathComponent).part")
        try? fm.removeItem(at: provisoire)
        do {
            try ecrire(provisoire)
            if fm.fileExists(atPath: final.path) { try fm.removeItem(at: final) }
            try fm.moveItem(at: provisoire, to: final)
        } catch {
            try? fm.removeItem(at: provisoire)
            throw error
        }
    }
}

// MARK: - Essai : ancienne et nouvelle copie côte à côte (HUGO 13/12/2026, « effet peinture »)

public enum EssaiCopies {
    /// Écrit « NOM-avant.jpg » (ancienne façon : réduction directe ImageIO, qualité 56) et « NOM-apres.jpg »
    /// (nouvelle façon : Lanczos + accentuation douce, qualité `qualite`) pour chaque photo. Rend une ligne par photo.
    public static func comparer(photos: [URL], sortie: URL, cote: Int, qualite: Int, cube: FichierCube?) -> [String] {
        try? FileManager.default.createDirectory(at: sortie, withIntermediateDirectories: true)
        var lignes: [String] = []
        for u in photos {
            let nom = u.deletingPathExtension().lastPathComponent
            let avant = sortie.appendingPathComponent(nom + "-avant.jpg"), apres = sortie.appendingPathComponent(nom + "-apres.jpg")
            let t0 = Date()
            let ok1 = (try? ancienneCopie(de: u, vers: avant, cote: cote, cube: cube)) != nil
            let t1 = Date()
            let ok2 = (try? TraitementPhoto.fabriquerCopie(de: u, vers: apres, cote: cote, qualite: qualite, cube: cube,
                                                         copyright: "", priseEXIF: nil)) != nil
            let t2 = Date()
            func ko(_ v: URL) -> Int { ((try? FileManager.default.attributesOfItem(atPath: v.path)[.size] as? Int) ?? 0) / 1024 }
            lignes.append(String(format: "%@ : avant %d Ko %.0f ms%@ · après %d Ko %.0f ms%@", nom,
                                 ko(avant), t1.timeIntervalSince(t0) * 1000, ok1 ? "" : " (ÉCHEC)",
                                 ko(apres), t2.timeIntervalSince(t1) * 1000, ok2 ? "" : " (ÉCHEC)"))
        }
        return lignes
    }

    /// La copie telle qu'elle était faite jusqu'au 13/12/2026.
    static func ancienneCopie(de url: URL, vers final: URL, cote: Int, cube: FichierCube?) throws {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { throw TraitementPhoto.Erreur.illisible(url.lastPathComponent) }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: cote]
        guard let petite = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
        else { throw TraitementPhoto.Erreur.illisible(url.lastPathComponent) }
        var image = CIImage(cgImage: petite)
        if let cube {
            let filtre = CIFilter(name: "CIColorCubeWithColorSpace")!
            filtre.setValue(cube.taille, forKey: "inputCubeDimension")
            filtre.setValue(cube.valeurs.withUnsafeBufferPointer { Data(buffer: $0) }, forKey: "inputCubeData")
            filtre.setValue(TraitementPhoto.srgb, forKey: "inputColorSpace")
            filtre.setValue(image, forKey: kCIInputImageKey)
            if let s = filtre.outputImage { image = s }
        }
        guard let rendu = TraitementPhoto.contexte.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: TraitementPhoto.srgb),
              let dest = CGImageDestinationCreateWithURL(final as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw TraitementPhoto.Erreur.ecriture(final.path) }
        CGImageDestinationAddImage(dest, rendu, [kCGImageDestinationLossyCompressionQuality: 0.56] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw TraitementPhoto.Erreur.ecriture(final.path) }
    }
}
