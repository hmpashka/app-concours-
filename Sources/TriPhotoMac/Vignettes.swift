import AppKit
import SwiftUI

/// Vignettes des photos, décodées à petite taille en arrière-plan (priorité basse) et gardées en mémoire.
/// Performances (HUGO 30/11/2026) : l'affichage ne lit JAMAIS le NAS du stand quand la photo existe sur le Mac
/// (original dans la réception, le tampon ou le dossier de travail de Lightroom) ; le NAS n'est lu qu'en dernier
/// recours. Les petites vignettes sont aussi gardées sur le disque du Mac (environ 20 Ko chacune) : une photo déjà
/// vue n'est plus jamais redécodée, même après avoir relancé l'app.
/// Une vignette qui sort de l'écran avant d'être lue est abandonnée : défiler vite dans une galerie ne charge
/// que ce qu'on regarde (Lightroom garde le processeur).
final class CacheVignettes {
    static let partage = CacheVignettes()
    private let cache = NSCache<NSString, NSImage>()
    private let fil = OperationQueue()
    /// Début des chemins qui sont sur le NAS du stand (réglé par l'état de l'app).
    static var prefixesNAS: [String] = []
    /// Vignettes gardées sur le disque, au-delà : pas de copie disque (photo en grand).
    static let coteMaxDisque = 480
    static let dossierDisque: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Groom Pix/Vignettes", isDirectory: true)
    }()

    init() {
        cache.countLimit = 600
        fil.qualityOfService = .utility
        fil.maxConcurrentOperationCount = 4
        // ménage : les vignettes de plus de 21 jours partent (au calme, une fois par lancement)
        DispatchQueue.global(qos: .background).asyncAfter(deadline: .now() + 60) {
            let fm = FileManager.default
            try? fm.createDirectory(at: Self.dossierDisque, withIntermediateDirectories: true)
            let limite = Date().addingTimeInterval(-21 * 86400)
            for u in (try? fm.contentsOfDirectory(at: Self.dossierDisque, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
                if let d = try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, d < limite {
                    try? fm.removeItem(at: u)
                }
            }
        }
    }

    /// Clé du cache : le premier chemin NON VIDE. Avant (essai du 26/11), toutes les photos sans copie sur le serveur
    /// partageaient la clé « 260| » : la galerie montrait la même image pour toutes, ou restait vide.
    static func cle(_ chemins: [String], cote: Int) -> NSString {
        "\(cote)|\(chemins.first { !$0.isEmpty } ?? "")" as NSString
    }

    static func surNAS(_ chemin: String) -> Bool { prefixesNAS.contains { !$0.isEmpty && chemin.hasPrefix($0) } }

    /// Les chemins dans l'ordre de lecture : ceux du Mac d'abord, le NAS en dernier.
    static func ordre(_ chemins: [String]) -> [String] {
        let l = chemins.filter { !$0.isEmpty }
        return l.filter { !surNAS($0) } + l.filter(surNAS)
    }

    /// Nom du fichier de la vignette sur le disque : chemin + taille + date du fichier (photo remplacée = autre nom).
    private static func fichierDisque(_ chemin: String, cote: Int, modif: Date) -> URL {
        var h: UInt64 = 1469598103934665603                      // FNV-1a : stable d'un lancement à l'autre
        for b in "\(cote)|\(chemin)|\(Int(modif.timeIntervalSince1970))".utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return dossierDisque.appendingPathComponent(String(h, radix: 36) + ".jpg")
    }

    func image(_ chemins: [String], cote: Int) -> NSImage? { cache.object(forKey: Self.cle(chemins, cote: cote)) }

    /// Lit la vignette en arrière-plan. Rend l'opération, pour pouvoir l'abandonner si la vignette disparaît.
    /// `fini` reçoit l'image (nil si rien de lisible) et si un des fichiers existe (pour réessayer ou pas).
    @discardableResult
    func charger(_ chemins: [String], cote: Int, fini: @escaping (NSImage?, Bool) -> Void) -> Operation? {
        let cle = Self.cle(chemins, cote: cote)
        if let im = cache.object(forKey: cle) { fini(im, true); return nil }
        let op = BlockOperation()
        op.addExecutionBlock { [weak op, cache] in
            if op?.isCancelled ?? true { return }
            let fm = FileManager.default
            var im: NSImage?
            var existe = false
            for c in Self.ordre(chemins) {
                guard let attrs = try? fm.attributesOfItem(atPath: c) else { continue }
                existe = true
                let modif = attrs[.modificationDate] as? Date ?? .distantPast
                let disque = cote <= Self.coteMaxDisque ? Self.fichierDisque(c, cote: cote, modif: modif) : nil
                if let disque, let lu = NSImage(contentsOf: disque) { im = lu; break }
                im = Vignette.charger(c, cote: cote)
                if let im, let disque { Self.ecrire(im, disque) }
                if im != nil { break }
            }
            if let im { cache.setObject(im, forKey: cle) }
            let e = existe
            DispatchQueue.main.async { fini(im, e) }
        }
        fil.addOperation(op)
        return op
    }

    private static func ecrire(_ im: NSImage, _ u: URL) {
        guard let cg = im.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let d = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.75]) else { return }
        try? FileManager.default.createDirectory(at: dossierDisque, withIntermediateDirectories: true)
        try? d.write(to: u, options: .atomic)
    }
}

/// Une vignette de photo : l'original sur le Mac de préférence, la copie du NAS en dernier recours.
/// Elle prend toujours exactement la place qu'on lui donne (jamais plus) : `entiere` montre la photo en entier
/// (portrait ou paysage, sans rien couper) sur fond transparent ; sinon aussi en entier, sur le fond de la case
/// (HUGO 30/11/2026 : une photo verticale qui remplissait la case ne se voyait plus verticale).
struct VignettePhoto: View {
    var chemins: [String]
    var cote = 320
    var entiere = false
    @State private var image: NSImage?
    @State private var lecture: Operation?
    @State private var visible = false
    @State private var essais = 0                        // fichier pas encore là (iCloud qui télécharge) : on réessaie
    @State private var introuvable = false               // plus de fichier à lire : on le dit au lieu de tourner

    var body: some View {
        Rectangle().fill(entiere ? Color.clear : Theme.carte)
            .overlay {
                if let image {
                    if entiere {
                        Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    } else {
                        Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    }
                } else if introuvable {
                    Image(systemName: "photo.badge.exclamationmark").foregroundStyle(Theme.texteTresDiscret)
                        .help("Photo introuvable pour l'instant (déplacée, supprimée, ou serveur débranché).")
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .clipped()
            .onAppear { visible = true; lire(chemins) }
            .onDisappear { visible = false; lecture?.cancel(); lecture = nil }
            .onChange(of: chemins) { nouveaux in
                image = nil
                essais = 0
                introuvable = false
                lire(nouveaux)
            }
    }

    private func lire(_ l: [String]) {
        guard image == nil else { return }
        image = CacheVignettes.partage.image(l, cote: cote)
        guard image == nil else { return }
        lecture?.cancel()
        lecture = CacheVignettes.partage.charger(l, cote: cote) { im, existe in
            image = im
            guard im == nil, visible else { return }
            // Photo pas encore lisible (iCloud qui télécharge, transfert pas fini, serveur lent) : on réessaie un moment.
            // Au bout d'un moment, ou si aucun fichier n'existe, un symbole remplace la roue (essai du 26/11 :
            // des vignettes tournaient pour toujours).
            guard essais < (existe ? 10 : 3) else { introuvable = true; return }
            essais += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                if visible, image == nil, chemins == l { lire(l) }
            }
        }
    }
}
