import Combine
import Foundation
import TriPhotoCommun

// Le moteur, partie « décisions de HUGO » : doublons, Capture Horse & Comp, codes (À valider, photos de code,
// revue), suppression depuis l'app et recodage. Découpé de Moteur.swift le 30/11/2026 (rien n'a changé dans le code).
extension Moteur {
    // MARK: - Doublons (décision de HUGO)

    /// Garder la photo : elle repart dans le tri sous un nom libre (« DERB1340-35-2.JPG »).
    public func garderDoublon(_ f: FichePhoto) {
        file.async { [weak self] in
            guard let self, let c = self.config, let j = self.journal else { return }
            let fm = FileManager.default
            let source = URL(fileURLWithPath: f.chemin)
            guard fm.fileExists(atPath: source.path) else { return }
            let destination = c.tampon ?? c.importLightroom
            let nom = Renommage.libre(f.nom) { n in
                j.nomDejaUtilise(n, sauf: f.id) || fm.fileExists(atPath: destination.appendingPathComponent(n).path)
                    || fm.fileExists(atPath: c.importLightroom.appendingPathComponent(n).path)
            }
            let retour = c.reception.appendingPathComponent(Renommage.libre(f.origine) {
                fm.fileExists(atPath: c.reception.appendingPathComponent($0).path)
            })
            do {
                try fm.moveItem(at: source, to: retour)
                var g = f
                g.nom = nom
                g.chemin = retour.path
                g.etat = .recue
                g.erreur = Moteur.doublonAccepte
                j.mettreAJour(g)
                self.message = "Doublon gardé : il part sous le nom \(nom)."
            } catch {
                self.message = "Doublon : \(error.localizedDescription)"
            }
        }
    }

    /// Jeter la photo : elle va à la corbeille du Mac (récupérable), rien n'est envoyé.
    public func jeterDoublon(_ f: FichePhoto) {
        file.async { [weak self] in
            guard let self, let j = self.journal else { return }
            do {
                try FileManager.default.trashItem(at: URL(fileURLWithPath: f.chemin), resultingItemURL: nil)
                var g = f
                g.etat = .ecartee
                g.erreur = "Mise à la corbeille par HUGO"
                j.mettreAJour(g)
                self.message = "Doublon \(f.origine) mis à la corbeille."
            } catch {
                self.message = "Doublon : \(error.localizedDescription)"
            }
        }
    }

    /// La photo déjà reçue sous le même nom qu'un doublon (pour les montrer côte à côte).
    public func premiere(pour doublon: FichePhoto) -> FichePhoto? {
        file.sync { journal?.fiche(nom: doublon.nom, sauf: doublon.id) }
    }

    /// Remplacer la première photo par le doublon (le dernier reçu) : nouvelle copie .cube sur le serveur, et
    /// l'original remplacé là où il est (import Lightroom, tampon ou dossier de travail de Lightroom). L'ancien
    /// original va à la corbeille du Mac : tout reste récupérable.
    public func remplacerPremiere(par doublon: FichePhoto) {
        file.async { [weak self] in
            guard let self, let c = self.config, let j = self.journal else { return }
            let fm = FileManager.default
            let nouvelle = URL(fileURLWithPath: doublon.chemin)
            guard fm.fileExists(atPath: nouvelle.path), var premiere = j.fiche(nom: doublon.nom, sauf: doublon.id) else {
                self.message = "Remplacement impossible : photo introuvable."
                return
            }
            // Où est l'original de la première ? Là où on l'a déposé, sinon dans le dossier de travail de Lightroom.
            var cible: URL? = fm.fileExists(atPath: premiere.chemin) ? URL(fileURLWithPath: premiere.chemin) : nil
            if cible == nil, let travail = c.travailLightroom,
               let e = fm.enumerator(at: travail, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                for case let u as URL in e where u.lastPathComponent.caseInsensitiveCompare(premiere.nom) == .orderedSame {
                    cible = u
                    break
                }
            }
            guard let cible else {
                self.message = "Remplacement impossible : l'original de \(premiere.nom) n'a pas été retrouvé."
                return
            }
            do {
                guard let infos = TraitementPhoto.infos(nouvelle) else { throw TraitementPhoto.Erreur.illisible(nouvelle.lastPathComponent) }
                // La photo garde le code de la première : celui validé par HUGO s'il y en a un, sinon celui du boîtier.
                let code = CodePassage.lire(premiere.codeFinal) ?? CodePassage.lire(premiere.code) ?? CodePassage.lire(infos.copyright)
                if !premiere.copie.isEmpty, let b = self.boite {
                    try b.ecrire(vers: URL(fileURLWithPath: premiere.copie)) {
                        try TraitementPhoto.fabriquerCopie(de: nouvelle, vers: $0, cote: c.cote,
                                                           qualite: c.qualite, cube: c.cube,
                                                           copyright: code?.texte ?? infos.copyright, priseEXIF: infos.priseEXIF)
                    }
                }
                // la nouvelle version est d'abord écrite à côté, puis l'ancienne part à la corbeille
                let provisoire = cible.deletingLastPathComponent().appendingPathComponent(".remplacement-\(cible.lastPathComponent)")
                try TraitementPhoto.copierAvecIPTC(de: nouvelle, vers: provisoire, motsCles: Moteur.motsCles(premiere, code: code, config: c),
                                                   codeOrigine: premiere.code.isEmpty ? (CodePassage.lire(infos.copyright)?.texte ?? "") : premiere.code,
                                                   copyright: premiere.codeFinal.isEmpty ? nil : premiere.codeFinal)
                try fm.trashItem(at: cible, resultingItemURL: nil)
                try fm.moveItem(at: provisoire, to: cible)
                try fm.removeItem(at: nouvelle)
                premiere.erreur = "Remplacée par le doublon \(doublon.origine)"
                premiere.chemin = cible.path
                j.mettreAJour(premiere)
                var d = doublon
                d.etat = .ecartee
                d.erreur = "A remplacé la première photo \(premiere.nom)"
                j.mettreAJour(d)
                self.message = "\(premiere.nom) remplacée par le dernier reçu. Dans Lightroom, si l'aperçu n'a pas changé : clic droit > Mettre à jour l'aperçu."
            } catch {
                self.message = "Remplacement : \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Capture Horse & Comp

    /// Les passages lus sur une page d'incrustation de Horses & Competitions (capture), envoyés par l'app.
    /// `lien` : l'identifiant du chrono Horse & Comp dans les réglages (vide : le seul chrono Horse & Comp).
    public func passagesExternes(lien: String = "", _ passages: [Passage], erreur: String = "") {
        file.async { [weak self] in
            self?.chrono?.recevoir(lien: lien, passages, erreur: erreur)
        }
    }

    // MARK: - Codes : décisions de HUGO (« À valider », photos de code, revue)

    /// Applique un code à des photos, où qu'elles en soient :
    /// - mises de côté « À valider » ou gardées en réception : le code est retenu, elles repartent dans le tri ;
    /// - déjà envoyées : la copie du serveur est refaite dans le bon dossier et les métadonnées de l'original
    ///   (Copyright, mots-clés) sont réécrites là où il est, sans toucher l'image. Le code d'origine reste dans
    ///   Job Identifier.
    public func appliquer(code texte: String, a ids: [Int64], qui: String = "HUGO") {
        guard let code = CodePassage.lire(texte) else { return }
        file.async { [weak self] in self?.appliquerSurFile(code: code, ids: ids, qui: qui, essai: 0) }
    }

    /// Annule un changement de l'historique : chaque photo reprend son code d'avant (une photo qui n'avait pas de
    /// code reprend _00). Rien n'est effacé : c'est un nouveau changement, noté lui aussi.
    public func annuler(_ changement: ChangementCode) {
        var parCode: [String: [Int64]] = [:]
        for id in changement.ids {
            let avant = changement.avantParPhoto[String(id)] ?? ""
            let code = CodePassage.lire(avant)?.texte
                ?? CodePassage.lire(changement.apres).map { CodePassage(epreuve: $0.epreuve, dossard: "00").texte } ?? ""
            if !code.isEmpty { parCode[code, default: []].append(id) }
        }
        for (code, ids) in parCode { appliquer(code: code, a: ids, qui: "annulation") }
    }

    func appliquerSurFile(code: CodePassage, ids: [Int64], qui: String, essai: Int) {
        guard let c = config, let j = journal else { return }
        if essai == 0 {
            let fiches = ids.compactMap { j.fiche(id: $0) }
            historique?.noter(ids: fiches.map(\.id), avant: fiches.map { CodePassage.lire($0.codeRetenu)?.texte ?? "" },
                              apres: code.texte, par: qui)
        }
        var plusTard: [Int64] = []
        for id in ids {
            guard var f = j.fiche(id: id) else { continue }
            if enCours.contains(f.chemin) { plusTard.append(id); continue }    // en plein traitement : juste après
            if f.a(Moteur.aReprendre) { f.retirer(Moteur.aReprendre); j.mettreAJour(f) }   // repris au calme
            switch f.etat {
            case .aValider, .recue, .erreur:
                f.codeFinal = code.texte
                f.noter(qui, "\(code.texte) · validé")
                f.serie = ""
                if f.etat == .aValider { remettreEnReception(&f, config: c) }
                f.etat = .recue
                j.mettreAJour(f)
                historique?.resultat(id: f.id, apres: code.texte, probleme: "")    // part au tri avec le bon code
                reessayerApres[f.chemin] = nil
            case .copiee, .tampon, .envoyee:
                let id = f.id
                let travail = c.travailLightroom
                ouvriers.addOperation { [weak self] in self?.recoder(id: id, code: code, qui: qui, config: c, travail: travail) }
            default:
                continue
            }
        }
        if !plusTard.isEmpty && essai < 20 {
            file.asyncAfter(deadline: .now() + 1) { [weak self] in
                self?.appliquerSurFile(code: code, ids: plusTard, qui: qui, essai: essai + 1)
            }
        }
        message = "Code \(code.texte) appliqué à \(ids.count - plusTard.count) photo\(ids.count - plusTard.count > 1 ? "s" : "")."
    }

    /// Refuser une proposition : la photo part avec le code du photographe, sans redemander au chrono.
    public func garderCodePhotographe(_ ids: [Int64]) {
        file.async { [weak self] in
            guard let self, let c = self.config, let j = self.journal else { return }
            for id in ids {
                guard var f = j.fiche(id: id) else { continue }
                if f.etat != .aValider, f.a(Moteur.aReprendre) {        // envoyée en rush : le code du photographe reste
                    f.retirer(Moteur.aReprendre)
                    f.noter("HUGO", "repris au calme : \(f.code.isEmpty ? "sans code" : f.code) gardé")
                    j.mettreAJour(f)
                    continue
                }
                guard f.etat == .aValider else { continue }
                f.marquer(Moteur.codeGarde)
                f.noter("HUGO", "proposition \(f.proposition) refusée, \(f.code.isEmpty ? "sans code" : f.code) gardé")
                f.serie = ""
                self.remettreEnReception(&f, config: c)
                f.etat = .recue
                j.mettreAJour(f)
            }
        }
    }

    /// Bouton Pause / Reprendre. En pause, le tri ne prend plus de nouvelle photo : rien ne part vers le serveur,
    /// Lightroom ni la galerie en ligne, les photos attendent dans la réception (la file d'attente le montre).
    /// Les photos déjà en cours finissent proprement. « Reprendre » : tout repart, dans l'ordre.
    public func mettreEnPause(_ p: Bool) {
        file.async { [weak self] in
            guard let self else { return }
            if p != self.pause { self.pauseDepuis = p ? Date() : nil }
            self.pause = p
            self.enLigne?.mettreEnPause(p)
            self.message = p ? "En pause : plus rien ne part. Les photos attendent dans la réception." : "Reprise : les photos repartent."
            if let j = self.journal { self.publier(journal: j, maintenant: Date(), forcer: true) }
        }
    }

    // MARK: - Supprimer depuis l'app

    static let supprimeeApp = "Supprimée depuis l'app"

    /// Supprimer des photos depuis l'app : la copie est retirée du serveur local (la galerie en ligne suit), et
    /// l'original part à la Corbeille du Mac. Lightroom ne peut pas être piloté de l'extérieur : il montre la photo
    /// « manquante » ; clic droit sur le dossier › Synchroniser le dossier la retire du catalogue.
    /// Tout est annulable : `annulerSuppression` remet l'original à sa place et refait la copie.
    public func supprimer(_ ids: [Int64]) {
        file.async { [weak self] in
            guard let self, let c = self.config, let j = self.journal else { return }
            var n = 0
            for id in ids {
                guard var f = j.fiche(id: id), [.copiee, .tampon, .envoyee].contains(f.etat) else { continue }
                if !f.copie.isEmpty, self.boite?.retirer(f.copie) == true {
                    self.galerie?.copieFaite(dans: URL(fileURLWithPath: f.copie).deletingLastPathComponent(), nouveau: false)
                }
                var place = ""
                if let original = Moteur.trouverOriginal(f, travail: c.travailLightroom) {
                    var corbeille: NSURL?
                    if (try? FileManager.default.trashItem(at: original, resultingItemURL: &corbeille)) != nil {
                        place = original.path
                        f.chemin = (corbeille as URL?)?.path ?? f.chemin
                    }
                }
                f.raison = place                 // où remettre l'original si HUGO annule
                f.etat = .retiree
                f.marquer(Moteur.supprimeeApp)
                f.noter("HUGO", place.isEmpty ? "supprimée depuis l'app : copie retirée du serveur (original introuvable)"
                                              : "supprimée depuis l'app : copie retirée du serveur, original à la Corbeille")
                j.mettreAJour(f)
                n += 1
            }
            if n > 0 {
                self.message = "\(n) photo\(n > 1 ? "s" : "") supprimée\(n > 1 ? "s" : "") : retirée\(n > 1 ? "s" : "") du serveur, original à la Corbeille. Dans Lightroom : clic droit sur le dossier › Synchroniser le dossier."
                self.dernierEnLigne = .distantPast       // la galerie en ligne suit tout de suite
            }
        }
    }

    /// Annule une suppression faite depuis l'app : l'original revient à sa place, la copie du serveur est refaite.
    public func annulerSuppression(_ ids: [Int64]) {
        file.async { [weak self] in
            guard let self, let c = self.config, let j = self.journal else { return }
            for id in ids {
                guard var f = j.fiche(id: id), f.etat == .retiree, f.a(Moteur.supprimeeApp) else { continue }
                let fm = FileManager.default
                if !f.raison.isEmpty, fm.fileExists(atPath: f.chemin), !fm.fileExists(atPath: f.raison) {
                    try? fm.createDirectory(at: URL(fileURLWithPath: f.raison).deletingLastPathComponent(), withIntermediateDirectories: true)
                    if (try? fm.moveItem(atPath: f.chemin, toPath: f.raison)) != nil { f.chemin = f.raison }
                }
                guard fm.fileExists(atPath: f.chemin) else {
                    self.message = "Annulation impossible : \(f.nom) n'est plus dans la Corbeille."
                    continue
                }
                let original = URL(fileURLWithPath: f.chemin)
                let code = CodePassage.lire(f.codeRetenu)
                let copie = Moteur.dossierCopie(f, code: code, config: c).appendingPathComponent(f.nom)
                if let b = self.boite, let infos = TraitementPhoto.infos(original),
                   (try? b.ecrire(vers: copie) {
                       try TraitementPhoto.fabriquerCopie(de: original, vers: $0, cote: c.cote, qualite: c.qualite, cube: c.cube,
                                                          copyright: code?.texte ?? infos.copyright, priseEXIF: infos.priseEXIF)
                   }) != nil {
                    f.copie = copie.path
                }
                f.retirer(Moteur.supprimeeApp)
                f.raison = ""
                // Remise dans le dossier tampon : elle y attend son lot (sinon elle n'irait jamais à Lightroom).
                let dansTampon = c.tampon.map { f.chemin.hasPrefix($0.standardizedFileURL.path + "/") } ?? false
                f.etat = dansTampon ? .tampon : .envoyee
                f.noter("HUGO", "suppression annulée : original remis, copie du serveur refaite")
                j.mettreAJour(f)
            }
            self.dernierEnLigne = .distantPast
        }
    }

    /// Les fiches de ces photos (revue d'une série validée), dans l'ordre de prise de vue.
    public func fiches(ids: [Int64]) -> [FichePhoto] {
        file.sync { ids.compactMap { journal?.fiche(id: $0) } }
            .filter { [.copiee, .tampon, .envoyee, .recue].contains($0.etat) }
            .sorted { ($0.prise ?? $0.recue) < ($1.prise ?? $1.recue) }
    }

    /// Rush : toutes les photos « À valider » partent tout de suite avec le code du photographe. La proposition du
    /// chrono est gardée : elles restent dans « À valider », rubrique « À reprendre au calme », pour corriger plus tard
    /// (la copie du serveur et les métadonnées de l'original sont alors refaites, comme dans la revue).
    public func rushToutEnvoyer() {
        file.async { [weak self] in self?.rushSurFile(qui: "HUGO (rush)") }
    }

    func rushSurFile(qui: String) {
        guard let c = config, let j = journal else { return }
        var n = 0
        for var f in j.fiches(etat: .aValider, limite: 5000) {
            f.marquer(Moteur.codeGarde)
            if !f.proposition.isEmpty { f.marquer(Moteur.aReprendre) }
            f.noter(qui, "envoyée avec \(f.code.isEmpty ? "sans code" : f.code), proposition \(f.proposition) à reprendre")
            f.serie = ""
            remettreEnReception(&f, config: c)
            f.etat = .recue
            j.mettreAJour(f)
            reessayerApres[f.chemin] = nil
            n += 1
        }
        if n > 0 { message = "Rush : \(n) photo\(n > 1 ? "s" : "") envoyée\(n > 1 ? "s" : "") avec le code du photographe, à reprendre au calme." }
    }

    /// Photo de code utilisée : son code est appliqué aux photos choisies, et elle sort de « À valider ».
    /// Elle-même n'est jamais envoyée (elle reste dans « _Photos de code » de la réception).
    /// `apprendre` : la photo a bien servi de photo de code (par défaut : si elle recode des photos). Vrai aussi quand
    /// HUGO a tapé un autre code que celui du boîtier (le code est alors appliqué à part).
    public func utiliserPhotoCode(_ photoCode: FichePhoto, pour ids: [Int64], apprendre: Bool? = nil) {
        if !ids.isEmpty { appliquer(code: photoCode.code, a: ids, qui: "photo de code") }
        let aApprendre = apprendre ?? !ids.isEmpty
        file.async { [weak self] in
            guard let j = self?.journal, var f = j.fiche(id: photoCode.id) else { return }
            // La Mémoire apprend toute seule (HUGO 06/12/2026) : une photo de code utilisée devient un exemple « code ».
            if aApprendre, f.etat == .photoCode, !f.serie.isEmpty { self?.apprendre(f, categorie: "code") }
            f.serie = ""
            f.noter("HUGO", ids.isEmpty ? "photo de code ignorée" : "photo de code appliquée à \(ids.count) photos")
            j.mettreAJour(f)
        }
    }

    /// « Ce n'est pas une photo de code » : elle repart dans le tri comme une photo normale.
    public func pasUnePhotoDeCode(_ photoCode: FichePhoto) {
        file.async { [weak self] in
            guard let self, let c = self.config, let j = self.journal, var f = j.fiche(id: photoCode.id), f.etat == .photoCode else { return }
            // contre-exemple pour la Mémoire : une vraie photo (avant qu'elle reparte dans le tri et change de place)
            self.apprendre(f, categorie: "bonne")
            f.marquer(Moteur.pasPhotoCode)
            f.proposition = ""
            f.serie = ""
            self.remettreEnReception(&f, config: c)
            f.etat = .recue
            j.mettreAJour(f)
        }
    }

    /// Sur `file` : ajoute la photo à la Mémoire. La vignette est lue tout de suite (la photo peut bouger juste après),
    /// l'écriture dans le dossier iCloud se fait en arrière-plan. L'original n'est que lu.
    func apprendre(_ f: FichePhoto, categorie: String) {
        guard let m = config?.memoire, m.accessible else { return }
        let url = URL(fileURLWithPath: f.chemin)
        guard let im = Memoire.image(url, cote: Memoire.cote) else { return }
        let nom = Memoire.nomExemple(photo: f.origine)
        DispatchQueue.global(qos: .utility).async {
            _ = try? m.ajouter(image: im, categorie: categorie, nom: nom)
        }
    }

    /// Marquer (ou non) une chute : mot-clé CHUTE dans l'original.
    public func marquerChute(_ id: Int64, _ chute: Bool) {
        file.async { [weak self] in
            guard let self, let c = self.config, let j = self.journal, var f = j.fiche(id: id) else { return }
            f.chute = chute
            j.mettreAJour(f)
            guard [.copiee, .tampon, .envoyee].contains(f.etat) else { return }    // pas encore parti : écrit au départ
            let travail = c.travailLightroom
            self.ouvriers.addOperation { [weak self] in self?.reecrireOriginal(id: id, config: c, travail: travail) }
        }
    }

    /// Classement de la revue (bonne, floue, sol, code) : noté pour la mémoire (étape 5), rien n'est retiré.
    public func classer(_ id: Int64, _ classe: String) {
        file.async { [weak self] in
            guard let j = self?.journal, var f = j.fiche(id: id) else { return }
            f.classe = f.classe == classe ? "" : classe
            j.mettreAJour(f)
        }
    }

    static let garde00 = "garde00"

    /// « OK, on garde comme ça » (HUGO 26/11) : ces photos restent en _00 (ou sans code) et quittent la liste des _00.
    /// Rien n'est déplacé ni effacé. `garder00(ids, false)` les remet dans la liste.
    public func garder00(_ ids: [Int64], _ garder: Bool = true) {
        file.async { [weak self] in
            guard let self, let j = self.journal else { return }
            for id in ids {
                guard var f = j.fiche(id: id) else { continue }
                if garder { f.marquer(Moteur.garde00); f.noter("HUGO", "gardée en \(f.codeRetenu.isEmpty ? "sans code" : f.codeRetenu)") }
                else { f.retirer(Moteur.garde00) }
                j.mettreAJour(f)
            }
            self.cache00 = j.fiches00(depuis: self.debutJournee).filter { !$0.a(Moteur.garde00) && !Moteur.divers($0.codeRetenu) }
            self.publier(journal: j, maintenant: Date(), forcer: true)
        }
    }

    /// Marque de la revue en plus du classement (« meilleure », « reseaux ») : pour la mémoire et les remises des prix.
    public func marquer(_ id: Int64, _ drapeau: String, _ actif: Bool) {
        file.async { [weak self] in
            guard let j = self?.journal, var f = j.fiche(id: id) else { return }
            if actif { f.marquer(drapeau) } else {
                f.drapeaux = f.drapeaux.split(separator: "|").filter { $0 != drapeau }.joined(separator: "|")
            }
            j.mettreAJour(f)
        }
    }

    /// Photos pour l'écran de revue (lecture seule, depuis n'importe quel fil).
    public func photosRevue(epreuve: String?) -> [FichePhoto] {
        file.sync { journal?.fichesRevue(epreuve: epreuve) ?? [] }
    }

    public func fiche(id: Int64) -> FichePhoto? { file.sync { journal?.fiche(id: id) } }

    /// Remet une photo mise de côté dans la réception (elle y est reprise au tour suivant). Appelé depuis `file`.
    func remettreEnReception(_ f: inout FichePhoto, config c: ConfigMoteur) {
        let fm = FileManager.default
        let source = URL(fileURLWithPath: f.chemin)
        guard fm.fileExists(atPath: source.path), source.deletingLastPathComponent().standardizedFileURL != c.reception.standardizedFileURL
        else { return }
        let retour = c.reception.appendingPathComponent(Renommage.libre(f.origine) { fm.fileExists(atPath: c.reception.appendingPathComponent($0).path) })
        do {
            try fm.moveItem(at: source, to: retour)
            f.chemin = retour.path
        } catch {
            message = "Remise en réception : \(error.localizedDescription)"
        }
    }

    /// Où est l'original d'une photo envoyée : là où on l'a déposé, sinon dans le dossier de travail de Lightroom.
    static func trouverOriginal(_ f: FichePhoto, travail: URL?) -> URL? {
        let fm = FileManager.default
        if fm.fileExists(atPath: f.chemin) { return URL(fileURLWithPath: f.chemin) }
        guard let travail, let e = fm.enumerator(at: travail, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return nil }
        for case let u as URL in e where u.lastPathComponent.caseInsensitiveCompare(f.nom) == .orderedSame { return u }
        return nil
    }

    /// Change le code d'une photo déjà envoyée (tourne sur un ouvrier, priorité basse).
    func recoder(id: Int64, code: CodePassage, qui: String, config c: ConfigMoteur, travail: URL?) {
        guard var f = file.sync(execute: { journal?.fiche(id: id) }) else { return }
        // Rien n'a pu être refait : le nouveau code est quand même noté (visible dans la Revue et l'historique),
        // avec la raison, pour ne pas croire qu'il est appliqué.
        func noterSeulement(_ raison: String) {
            f.codeFinal = code.texte
            if let couple = c.concours?.couple(pour: code) { f.cavalier = couple.cavalier; f.cheval = couple.cheval }
            f.noter(qui, "\(code.texte) · noté, mais \(raison)")
            let g = f
            file.sync {
                journal?.mettreAJour(g); message = "Recodage de \(g.nom) en \(code.texte) : \(raison)."
                historique?.resultat(id: g.id, apres: code.texte, probleme: raison)
            }
        }
        guard let original = Moteur.trouverOriginal(f, travail: travail) else {
            // Essai du 29/11 : Lightroom avait rangé les originaux hors du « dossier de travail » réglé, et tous les
            // changements de code étaient perdus. La copie du serveur suffit pour suivre : elle change de dossier et
            // reçoit le nouveau code (sans recompression). Seul l'original reste avec l'ancien code.
            let fm = FileManager.default
            let b = file.sync { boite }
            let lisible = b?.lisible(f.copie) ?? f.copie
            guard let b, !f.copie.isEmpty, fm.fileExists(atPath: lisible) else {
                noterSeulement("original introuvable (ni à sa place, ni dans le dossier de travail de Lightroom) et pas de copie sur le serveur : rien n'a pu être refait")
                return
            }
            f.codeFinal = code.texte
            let ancienne = URL(fileURLWithPath: f.copie)
            let dossier = Moteur.dossierCopie(f, code: code, config: c)
            let nouvelle = dossier.appendingPathComponent(ancienne.lastPathComponent)
            do {
                // la copie recodée passe par la boîte d'envoi, comme une nouvelle (le NAS peut être absent)
                try b.ecrire(vers: nouvelle) {
                    try TraitementPhoto.copierAvecIPTC(de: URL(fileURLWithPath: lisible), vers: $0, motsCles: [], codeOrigine: f.code, copyright: code.texte)
                }
                if ancienne.path != nouvelle.path, b.retirer(ancienne.path) {
                    galerie?.copieFaite(dans: ancienne.deletingLastPathComponent(), nouveau: false)
                }
                f.copie = nouvelle.path
                noterSeulement("copie du serveur recodée et rangée dans la bonne épreuve ; original introuvable (Lightroom l'a rangé ailleurs que le dossier de travail réglé) : l'original garde l'ancien code")
            } catch {
                noterSeulement("original introuvable et copie du serveur pas recodée (\(error.localizedDescription))")
            }
            file.sync { dernierEnLigne = .distantPast }
            return
        }
        // NAS du stand absent : la nouvelle copie attend dans la boîte d'envoi du Mac (30/11/2026), rien n'est écrit
        // dans un faux dossier du NAS.
        guard let boite = file.sync(execute: { self.boite }) else {
            noterSeulement("concours arrêté : copie et original pas refaits")
            return
        }
        // Le code est noté dans le journal quoi qu'il arrive ensuite (essai du 29/11 : on ne doit jamais avoir
        // l'impression que le changement est perdu). L'ancienne copie n'est retirée qu'une fois la nouvelle faite.
        let ancienne = f.copie
        f.codeFinal = code.texte
        if let couple = c.concours?.couple(pour: code) { f.cavalier = couple.cavalier; f.cheval = couple.cheval } else { f.cavalier = ""; f.cheval = "" }
        var problemes: [String] = []
        let nouvelle = Moteur.dossierCopie(f, code: code, config: c).appendingPathComponent(f.nom)
        if let infos = TraitementPhoto.infos(original) {
            do {
                try boite.ecrire(vers: nouvelle) {
                    try TraitementPhoto.fabriquerCopie(de: original, vers: $0, cote: c.cote, qualite: c.qualite, cube: c.cube,
                                                       copyright: code.texte, priseEXIF: infos.priseEXIF)
                }
                if !ancienne.isEmpty, ancienne != nouvelle.path, boite.retirer(ancienne) {
                    galerie?.copieFaite(dans: URL(fileURLWithPath: ancienne).deletingLastPathComponent(), nouveau: false)
                }
                f.copie = nouvelle.path
            } catch {
                problemes.append("copie du serveur pas refaite (\(error.localizedDescription))")
            }
        } else {
            problemes.append("original illisible, copie du serveur pas refaite")
        }
        do {
            try TraitementPhoto.reecrireMetadonnees(original, motsCles: Moteur.motsCles(f, code: code, config: c),
                                                    codeOrigine: f.code, copyright: code.texte)
        } catch {
            problemes.append("original pas mis à jour (\(error.localizedDescription))")
        }
        f.chemin = original.path
        f.noter(qui, problemes.isEmpty ? "\(code.texte) · appliqué (copie du serveur refaite, original mis à jour)"
                                       : "\(code.texte) · noté, mais " + problemes.joined(separator: " ; "))
        let g = f
        file.sync {
            journal?.mettreAJour(g)
            dernierEnLigne = .distantPast             // la galerie en ligne suit tout de suite
            historique?.resultat(id: g.id, apres: code.texte, probleme: problemes.joined(separator: " ; "))
            if !problemes.isEmpty { message = "Recodage de \(g.nom) en \(code.texte) : " + problemes.joined(separator: " ; ") }
        }
    }

    /// Réécrit les métadonnées de l'original (après CHUTE).
    func reecrireOriginal(id: Int64, config c: ConfigMoteur, travail: URL?) {
        guard let f = file.sync(execute: { journal?.fiche(id: id) }), let original = Moteur.trouverOriginal(f, travail: travail) else { return }
        let code = CodePassage.lire(f.codeRetenu)
        do {
            try TraitementPhoto.reecrireMetadonnees(original, motsCles: Moteur.motsCles(f, code: code, config: c), codeOrigine: f.code,
                                                    copyright: f.codeFinal.isEmpty ? nil : f.codeFinal)
        } catch {
            file.sync { message = "Mot-clé CHUTE sur \(f.nom) : \(error.localizedDescription)" }
        }
    }

}
