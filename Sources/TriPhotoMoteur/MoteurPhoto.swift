import Combine
import Foundation
import TriPhotoCommun

// Le moteur, partie « une photo » : contrôle, code, renommage, copie (boîte d'envoi), IPTC, Lightroom ;
// dossier tampon. Découpé de Moteur.swift le 30/11/2026 (rien n'a changé dans le code).
extension Moteur {
    // MARK: - Une photo

    func traiter(_ url: URL, config c: ConfigMoteur) {
        let chemin = url.path
        var fiche = file.sync { journal?.fiche(chemin: chemin) } ?? FichePhoto(
            origine: url.lastPathComponent, nom: url.lastPathComponent, boitier: "", prise: nil, code: "",
            etat: .recue, chemin: chemin, copie: "", erreur: "", recue: Date(), maj: Date())
        if fiche.id == 0 { fiche.id = file.sync { journal?.ajouter(fiche) ?? 0 } }

        do {
            // 1. Contrôle : photo mal transférée → mise de côté, à redemander au boîtier (nom d'origine).
            // contrôle et aperçu d'analyse en une seule lecture de la photo (30/11/2026)
            let apercu = TraitementPhoto.controler(url)
            guard let infos = TraitementPhoto.infos(url), apercu != nil else {
                // Transfert lent (wifi du boîtier qui hésite) : le fichier a encore bougé il y a peu, il est peut-être
                // en train d'arriver. On le reprend un peu plus tard au lieu de le déclarer abîmé trop tôt.
                let modif = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                if Date().timeIntervalSince(modif) < 20 {
                    file.sync {
                        enCours.remove(chemin)
                        tailles[chemin] = nil
                        reessayerApres[chemin] = Date().addingTimeInterval(5)
                    }
                    return
                }
                let cote = c.reception.appendingPathComponent(Moteur.dossierARenvoyer, isDirectory: true)
                try FileManager.default.createDirectory(at: cote, withIntermediateDirectories: true)
                let dest = cote.appendingPathComponent(Renommage.libre(fiche.origine) {
                    FileManager.default.fileExists(atPath: cote.appendingPathComponent($0).path)
                })
                try FileManager.default.moveItem(at: url, to: dest)
                fiche.etat = .aRenvoyer
                fiche.chemin = dest.path
                fiche.erreur = "Mal transférée"
                terminer(fiche, chemin: chemin)
                return
            }
            fiche.boitier = infos.boitier
            fiche.prise = infos.prise

            let prefixe = Moteur.prefixe(fiche.origine)
            if !prefixe.isEmpty, !infos.boitier.isEmpty {
                let bt = infos.boitier
                // plusieurs boîtiers au même début de nom (« IMG_ ») : « * », la photo illisible est montrée à toutes les pistes
                file.sync {
                    if let avant = prefixeBoitier[prefixe] { if avant != bt { prefixeBoitier[prefixe] = "*" } }
                    else { prefixeBoitier[prefixe] = bt }
                }
            }

            // 1a. Photo de synchro : pendant que la fenêtre du QR est ouverte, une photo du QR règle l'heure du
            //     boîtier, lui donne son nom, sa piste et son photographe. Elle n'est jamais envoyée.
            if let session = file.sync(execute: { () -> (debut: Date, demande: DemandeSynchro)? in
                   guard let d = demandeSynchro, Date() < synchroJusqua else { return nil }
                   return (synchroDebut, d)
               }), let qr = Synchro.lireQR(url), qr >= session.debut.timeIntervalSince1970 - 5, let prise = fiche.prise {
                let demande = session.demande
                let cote = c.reception.appendingPathComponent(Moteur.dossierSynchro, isDirectory: true)
                try mettreDeCote(url, dans: cote, fiche: &fiche)
                let b = fiche.boitier
                let avant = file.sync { boitiersSynchro[b] }
                let s = BoitierSynchro(boitier: b, nom: demande.nom.isEmpty ? (avant?.nom ?? "") : demande.nom,
                                       piste: demande.piste, source: demande.source, photographe: demande.photographe,
                                       ecart: (prise.timeIntervalSince1970 - qr), le: Date(), photo: fiche.origine)
                fiche.etat = .synchro
                fiche.erreur = "Photo de synchro : \(s.nomAffiche), \(s.ecartTexte)"
                fiche.noter("synchro", s.ecartTexte)
                file.sync { enregistrerSynchro(s) }
                terminer(fiche, chemin: chemin)
                return
            }

            // 1b. Photo renvoyée par le photographe (elle était mal arrivée) : l'ancienne, abîmée, va à la corbeille
            //     et sort de la liste « à renvoyer » de l'iPhone.
            let cleNom = fiche.origine.lowercased()
            let idFiche = fiche.id
            if let ancien = file.sync(execute: { nomsARenvoyer[cleNom] }), ancien != idFiche,
               var vieille = file.sync(execute: { journal?.fiche(id: ancien) }), vieille.etat == .aRenvoyer {
                try? FileManager.default.trashItem(at: URL(fileURLWithPath: vieille.chemin), resultingItemURL: nil)
                vieille.etat = .retiree
                vieille.erreur = Moteur.bienArrivee
                let v = vieille
                file.sync {
                    journal?.mettreAJour(v)
                    nomsARenvoyer[cleNom] = nil
                    cacheBienArrivees.insert(v, at: 0)
                }
            }

            // 2. Code du photographe (Copyright). Un code validé par HUGO prend le pas.
            let codePhotographe = CodePassage.lire(infos.copyright)
            fiche.code = codePhotographe?.texte ?? ""
            if fiche.historique.isEmpty { fiche.noter("boîtier", fiche.code.isEmpty ? "sans code (code d'origine)" : "\(fiche.code) (code d'origine)") }

            // 2b. Photo de code (ciel, plafond) ? Elle n'est jamais envoyée : elle sert à recoder les photos d'avant.
            if fiche.nettete == 0, let a = apercu.flatMap({ Analyse.analyser($0) }) ?? Analyse.analyser(url) {
                fiche.nettete = a.nettete
                // « code » d'après l'analyse : plus utilisé (photos de code = mémoire seulement, 06/12/2026)
                fiche.scene = a.scene == .code ? "" : a.scene.rawValue
            }
            // Photo de code (refonte HUGO 06/12/2026) : un FAISCEAU D'INDICES au lieu du seul regard de la Mémoire.
            // 1) son code est différent des photos d'avant du même boîtier (obligatoire, et seules ces photos-là sont
            //    regardées : c'est rare, donc ça ne charge pas le Mac) ; 2) l'image est un repère : vide (Mémoire, ni
            //    cheval ni cavalier, ciel ou plafond) ou numéro du dossard lisible (panneau, têtière, HUGO 07/12) ; 3) très peu de photos d'après ont son code : on attend quelques photos du
            //    même boîtier (2 minutes au plus) avant de décider. Ce n'est qu'une proposition dans « À valider ».
            var estCode = false
            var raisonCode = ""
            if fiche.codeFinal.isEmpty, !fiche.a(Moteur.pasPhotoCode), let code = codePhotographe, code.special != .inconnu,
               let im = apercu, let prise = fiche.prise {
                let b = fiche.boitier
                let avant = file.sync { journal?.precedentes(boitier: b, avant: prise, n: 3, avecPhotosCode: true) ?? [] }
                let avantIsole = !avant.contains { CodePassage.lire($0.code) == code }
                // clé du regard déjà fait : chemin + date du fichier (une photo renvoyée sous le même nom est regardée à neuf)
                let modif = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                let cleRegard = chemin + "|" + String(modif?.timeIntervalSince1970 ?? 0)
                if avantIsole {
                    let deja: IndicesCode? = file.sync { regardsCode[cleRegard] }
                    var ind: IndicesCode
                    if let deja {
                        ind = deja
                    } else {
                        let det: DetecteurCode = file.sync {
                            if let d = detecteurCode { return d }
                            let d = DetecteurCode(memoire: c.memoire, cache: c.journal.deletingLastPathComponent()
                                .appendingPathComponent("Empreintes", isDirectory: true))
                            detecteurCode = d
                            return d
                        }
                        ind = det.regarder(im, url: url, code: code)
                        ind.avantIsole = true
                        let r = ind
                        file.sync { regardsCode[cleRegard] = r }
                    }
                    if ind.imageRepere {
                        let apres = file.sync { journal?.suivantes(boitier: b, apres: prise, n: IndicesCode.apresAttendues) ?? [] }
                        ind.apresVues = apres.count
                        ind.apresMemeCode = apres.filter { CodePassage.lire($0.code) == code }.count
                        let attendu = Date().timeIntervalSince(fiche.recue)
                        // pas encore assez de photos d'après pour savoir si elle est isolée : on attend un peu
                        if apres.count < IndicesCode.apresAttendues, ind.apresIsole, attendu < 120 {
                            let f = fiche
                            file.sync {
                                journal?.mettreAJour(f)
                                enCours.remove(chemin)
                                tailles[chemin] = nil
                                vuesEnAttente[chemin] = nil
                                if enAttenteChrono[chemin] == nil { enAttenteChrono[chemin] = Date() }
                                reessayerApres[chemin] = Date().addingTimeInterval(8)
                            }
                            return
                        }
                        if ind.estCode {
                            estCode = true
                            fiche.confiance = ind.confiance
                            fiche.noter("photo de code ?", ind.texte)
                            raisonCode = ind.texte
                        }
                    }
                    file.sync { regardsCode[cleRegard] = nil }
                } else if let det = file.sync(execute: { () -> DetecteurCode? in
                              if let d = detecteurCode { return d }
                              guard let m = c.memoire else { return nil }
                              let d = DetecteurCode(memoire: m, cache: c.journal.deletingLastPathComponent()
                                  .appendingPathComponent("Empreintes", isDirectory: true))
                              detecteurCode = d
                              return d
                          }),
                          let ind = det.regarderMemeCode(im, url: url, code: code), ind.estCode {
                    // Code PAS changé sur le boîtier (HUGO 10/12/2026) : la Mémoire (seuil réglé sur le 06/12) suffit pour
                    // proposer la photo comme photo de code. HUGO choisit le bon code dans « À valider ».
                    estCode = true
                    fiche.confiance = ind.confiance
                    fiche.proposition = ind.codeLu
                    fiche.noter("photo de code ?", ind.texte)
                    raisonCode = ind.texte
                }
            }
            if estCode {
                let cote = c.reception.appendingPathComponent(Moteur.dossierPhotosCode, isDirectory: true)
                try mettreDeCote(url, dans: cote, fiche: &fiche)
                fiche.etat = .photoCode
                fiche.serie = "code-\(fiche.id)"
                fiche.raison = "Photo de code \(fiche.code) : choisir les photos d'avant qu'elle concerne"
                    + (raisonCode.isEmpty ? "" : " (\(raisonCode))")
                terminer(fiche, chemin: chemin)
                return
            }

            // 2c. Chrono : le code est-il celui du couple en piste ? Sinon, proposition « À valider ».
            if fiche.codeFinal.isEmpty, !fiche.a(Moteur.codeGarde) {
                let attendu = Date().timeIntervalSince(fiche.recue)
                let sans = codePhotographe == nil || codePhotographe?.special == .inconnu
                var garderEnReception = false
                // « info seule » : le chrono ne corrige rien, la photo fait comme s'il n'y avait pas de chrono
                if let ch = file.sync(execute: { corrigerCodes ? chrono : nil }), let prise = fiche.prise {
                    let b0 = fiche.boitier
                    // Piste du boîtier (HUGO 06/12/2026) : choisie à la main ou par la photo du QR, elle est IMPOSÉE et
                    // seuls les passages de cette piste comptent ; sinon, celle apprise sur ses photos au bon code
                    // sert seulement à départager deux pistes.
                    let (fixe, apprise) = file.sync { (pisteFixe(b0), pisteDuBoitier[b0]) }
                    let piste = fixe ?? apprise
                    let passages = fixe.map { f in ch.passages.filter { $0.source == f } } ?? ch.passages
                    // plusieurs chronos : seul l'état du chrono de cette piste compte (un chrono qui tombe ne bloque pas les autres)
                    if ch.okPour(piste: piste) == true {
                        let d = Attribution.decider(code: codePhotographe, t: ch.heureChrono(prise, boitier: b0), passages: passages,
                                                    apres: ch.config.apresArrivee, latence: ch.config.latence, piste: piste)
                        switch d {
                        case .conforme:
                            if fixe == nil, case .trouve(let places) = Attribution.placer(t: ch.heureChrono(prise, boitier: b0), passages: passages,
                                                                              apres: ch.config.apresArrivee),
                               let p = places.first(where: { $0.passage.code == codePhotographe }) {
                                let b = fiche.boitier
                                file.sync { pisteDuBoitier[b] = p.passage.source }
                            }
                        case .garder:
                            garderEnReception = sans && attendu < c.attente00Minutes * 60
                        case .attendre:
                            garderEnReception = attendu < ch.config.attenteMaxMinutes * 60
                            if !garderEnReception { fiche.marquer(Moteur.sansChrono) }
                        case .proposer(let propose, let raison, let confiance, _):
                            let cote = c.reception.appendingPathComponent(Moteur.dossierAValider, isDirectory: true)
                            try mettreDeCote(url, dans: cote, fiche: &fiche)
                            fiche.etat = .aValider
                            fiche.proposition = propose.texte
                            fiche.raison = raison
                            fiche.confiance = confiance
                            let f0 = fiche
                            fiche.serie = file.sync { serie(pour: f0) }
                            fiche.noter("proposition", "\(propose.texte) · en attente")
                            terminer(fiche, chemin: chemin)
                            return
                        }
                    } else {
                        // chrono pas encore joint, ou injoignable : on attend un peu, puis la photo part avec son code
                        garderEnReception = attendu < ch.config.attenteMaxMinutes * 60
                        if !garderEnReception { fiche.marquer(Moteur.sansChrono) }
                    }
                } else if sans {
                    // pas de chrono : une photo en _00 attend un peu une photo de code du même boîtier
                    garderEnReception = attendu < c.attente00Minutes * 60
                }
                if garderEnReception {
                    let f = fiche
                    file.sync {
                        journal?.mettreAJour(f)
                        enCours.remove(chemin)
                        tailles[chemin] = nil
                        vuesEnAttente[chemin] = nil
                        if enAttenteChrono[chemin] == nil { enAttenteChrono[chemin] = Date() }
                        reessayerApres[chemin] = Date().addingTimeInterval(8)
                    }
                    return
                }
            }
            // Jamais de copyright vide (HUGO 06/12/2026) : une photo sans code part en « _00 » de l'épreuve en piste
            // sur la piste de son boîtier, sinon de l'épreuve du dernier code de ce boîtier, sinon « #00_00 ».
            if fiche.codeFinal.isEmpty, codePhotographe == nil {
                let b = fiche.boitier, p = fiche.prise
                let secours = file.sync { codeDeSecours(boitier: b, prise: p) }
                fiche.codeFinal = secours.texte
                fiche.noter("sans code", "\(secours.texte) (copyright vide complété)")
            }
            let code = fiche.codeFinal.isEmpty ? codePhotographe : CodePassage.lire(fiche.codeFinal)
            if let code, let couple = c.concours?.couple(pour: code) {
                fiche.cavalier = couple.cavalier
                fiche.cheval = couple.cheval
            }
            let dossierServeur = Moteur.dossierServeur(pour: code, config: c)
            // NAS du stand absent : plus d'attente (30/11/2026). La copie attend dans la boîte d'envoi du Mac,
            // l'original part quand même vers Lightroom.

            // 3. Renommage (une seule fois) : nom d'origine + -minute de prise de vue.
            //    Normalement aucun doublon n'est possible : s'il y en a un, la photo est mise de côté et
            //    n'entre pas dans Lightroom tant que HUGO n'a pas décidé (garder sous un autre nom, ou jeter).
            let destination = c.tampon ?? c.importLightroom
            if fiche.erreur != Moteur.doublonAccepte {
                let nom = Renommage.nom(origine: fiche.origine, priseEXIF: infos.priseEXIF,
                                        secours: (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate)
                let id = fiche.id
                // Reprise après un plantage (ou une erreur) entre le dépôt pour Lightroom et le retrait de la
                // réception : le fichier déjà déposé sous ce nom est le NÔTRE, pas un doublon.
                let dejaANous = fiche.nom == nom && !fiche.copie.isEmpty && (fiche.etat == .copiee || fiche.etat == .erreur)
                let pris = file.sync { journal?.nomDejaUtilise(nom, sauf: id) ?? false }
                    || (!dejaANous && FileManager.default.fileExists(atPath: destination.appendingPathComponent(nom).path))
                    || (!dejaANous && FileManager.default.fileExists(atPath: c.importLightroom.appendingPathComponent(nom).path))
                if dejaANous, !FileManager.default.fileExists(atPath: destination.appendingPathComponent(nom).path),
                   let dansLR = Moteur.trouverOriginal(FichePhoto(origine: fiche.origine, nom: nom, boitier: "", prise: nil, code: "",
                                                                  etat: .envoyee, chemin: "", copie: "", erreur: "", recue: Date(), maj: Date()),
                                                       travail: c.travailLightroom) {
                    // Lightroom l'a déjà importée : on ne la redépose pas (pas de double dans le catalogue).
                    // L'exemplaire resté en réception va à la Corbeille (récupérable).
                    try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                    fiche.chemin = dansLR.path
                    fiche.etat = .envoyee
                    fiche.erreur = ""
                    terminer(fiche, chemin: chemin)
                    return
                }
                if pris {
                    let cote = c.reception.appendingPathComponent(Moteur.dossierDoublons, isDirectory: true)
                    try FileManager.default.createDirectory(at: cote, withIntermediateDirectories: true)
                    let dest = cote.appendingPathComponent(Renommage.libre(fiche.origine) {
                        FileManager.default.fileExists(atPath: cote.appendingPathComponent($0).path)
                    })
                    try FileManager.default.moveItem(at: url, to: dest)
                    fiche.nom = nom
                    fiche.etat = .doublon
                    fiche.chemin = dest.path
                    fiche.erreur = "Même nom qu'une photo déjà reçue : \(nom)"
                    terminer(fiche, chemin: chemin)
                    return
                }
                fiche.nom = nom
            }

            // 4. Copie compressée avec le .cube, déposée dans la boîte d'envoi du Mac ; l'envoyeur la pousse vers
            //    le NAS du stand (et la galerie du stand est rafraîchie à son arrivée sur le NAS).
            let copie = dossierServeur.appendingPathComponent(fiche.nom)
            guard let boite = file.sync(execute: { self.boite }) else { throw TraitementPhoto.Erreur.ecriture("boîte d'envoi du NAS") }
            let copyright = code?.texte ?? infos.copyright
            try boite.ecrire(vers: copie) {
                try TraitementPhoto.fabriquerCopie(de: url, vers: $0, cote: c.cote, qualite: c.qualite, cube: c.cube,
                                                   copyright: copyright, priseEXIF: infos.priseEXIF)
            }
            fiche.copie = copie.path
            fiche.etat = .copiee
            let enregistrer = fiche
            file.sync { journal?.mettreAJour(enregistrer) }

            // 5. IPTC écrit dans l'original (sans recompression), déposé dans le tampon ou l'import Lightroom.
            //    Code validé par HUGO : il remplace le Copyright ; le code d'origine reste dans Job Identifier.
            let final = destination.appendingPathComponent(fiche.nom)
            try TraitementPhoto.copierAvecIPTC(de: url, vers: final, motsCles: Moteur.motsCles(fiche, code: code, config: c),
                                               codeOrigine: fiche.code,
                                               copyright: fiche.codeFinal.isEmpty ? nil : fiche.codeFinal)
            fiche.serie = ""
            enAttenteFini(chemin)

            // L'original n'est retiré de la réception qu'une fois sa copie complète vérifiée à destination.
            let tailleFinale = (try? FileManager.default.attributesOfItem(atPath: final.path)[.size] as? UInt64) ?? 0
            guard tailleFinale > 0 else { throw TraitementPhoto.Erreur.ecriture(final.path) }
            // Sauvegarde (option) : l'original tel qu'il est arrivé du boîtier, sous son nouveau nom, sur le 2e disque.
            // Un disque absent ou plein ne bloque jamais le tri : alerte sur l'accueil.
            if let s = c.sauvegarde { sauvegarder(url, nom: fiche.nom, dans: s) }
            try FileManager.default.removeItem(at: url)
            fiche.chemin = final.path
            fiche.etat = c.tampon == nil ? .envoyee : .tampon
            fiche.erreur = fiche.a(Moteur.sansChrono) ? Moteur.sansChrono : ""
            terminer(fiche, chemin: chemin)
        } catch {
            fiche.etat = .erreur
            let texte = error.localizedDescription
            JournalTechnique.partage.noter("Photo", "\(fiche.origine) : \(texte)")
            if fiche.erreur != Moteur.doublonAccepte { fiche.erreur = texte }   // un doublon accepté le reste
            let f = fiche
            file.sync {
                journal?.mettreAJour(f)
                message = texte
                reessayerApres[chemin] = Date().addingTimeInterval(15)
                enCours.remove(chemin)
                tailles[chemin] = nil
            }
        }
    }

    /// Copie de l'original sur le disque de sauvegarde, dans un dossier par jour (« 2026-11-29 »).
    func sauvegarder(_ source: URL, nom: String, dans racine: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: racine.path) else {
            file.sync { alerteSauvegarde = "Disque de sauvegarde absent (\(racine.path)) : les originaux ne sont pas sauvegardés." }
            return
        }
        let j = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        let dossier = racine.appendingPathComponent(String(format: "%04d-%02d-%02d", j.year ?? 0, j.month ?? 0, j.day ?? 0),
                                                    isDirectory: true)
        do {
            try fm.createDirectory(at: dossier, withIntermediateDirectories: true)
            let cible = dossier.appendingPathComponent(nom)
            if !fm.fileExists(atPath: cible.path) { try fm.copyItem(at: source, to: cible) }
            file.sync { alerteSauvegarde = "" }
        } catch {
            file.sync { alerteSauvegarde = "Sauvegarde impossible sur le 2e disque : \(error.localizedDescription)" }
        }
    }

    func terminer(_ f: FichePhoto, chemin: String) {
        file.sync {
            journal?.mettreAJour(f)
            enCours.remove(chemin)
            tailles[chemin] = nil
            vuesEnAttente[chemin] = nil
            reessayerApres[chemin] = nil
            enAttenteChrono[chemin] = nil
        }
    }

    func enAttenteFini(_ chemin: String) { file.sync { enAttenteChrono[chemin] = nil } }

    /// Met une photo de côté dans un sous-dossier de la réception (rien n'est envoyé tant que HUGO n'a pas choisi).
    func mettreDeCote(_ url: URL, dans cote: URL, fiche: inout FichePhoto) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: cote, withIntermediateDirectories: true)
        let dest = cote.appendingPathComponent(Renommage.libre(fiche.origine) { fm.fileExists(atPath: cote.appendingPathComponent($0).path) })
        try fm.moveItem(at: url, to: dest)
        fiche.chemin = dest.path
    }

    /// Série « À valider » : les photos qui se suivent sur un boîtier avec le même code et la même proposition.
    /// Appelé depuis `file`.
    func serie(pour f: FichePhoto) -> String {
        let cle = "\(f.code)>\(f.proposition)"
        let maintenant = Date()
        if let d = derniereSerie[f.boitier], d.cle == cle, maintenant.timeIntervalSince(d.quand) < 120 {
            derniereSerie[f.boitier] = (cle, d.id, maintenant)
            return d.id
        }
        let id = "chrono-\(f.id)"
        derniereSerie[f.boitier] = (cle, id, maintenant)
        return id
    }

    /// Dossier de l'épreuve sur le serveur local (« À attribuer » pour _00 ou sans code).
    static func dossierServeur(pour code: CodePassage?, config c: ConfigMoteur) -> URL {
        var d = c.serveur
        if let code {
            let ep = c.concours?.epreuve(numero: code.epreuve)
            d.appendPathComponent(ep?.nomDossier ?? NomDossier.pourEpreuve(numero: code.epreuve, nom: ""), isDirectory: true)
            if code.special == .inconnu { d.appendPathComponent(dossierAAttribuer, isDirectory: true) }
        } else {
            d.appendPathComponent(dossierAAttribuer, isDirectory: true)
        }
        return d
    }

    /// Mots-clés IPTC : cavalier, cheval, épreuve, et CHUTE si HUGO l'a marquée.
    /// Mots-clés écrits dans l'original : cavalier et cheval seulement, comme « modif mots cles v3.py » (HUGO 24/11 :
    /// pas le nom de l'épreuve), plus CHUTE si besoin.
    static func motsCles(_ f: FichePhoto, code: CodePassage?, config c: ConfigMoteur) -> [String] {
        var m: [String] = []
        if let code, let couple = c.concours?.couple(pour: code) {
            m += couple.motsCles
        }
        if f.chute { m.append("CHUTE") }
        return m
    }

    /// Sur `file` : code « _00 » d'une photo arrivée sans code (copyright vide).
    func codeDeSecours(boitier: String, prise: Date?) -> CodePassage {
        if let ch = chrono, let piste = pisteFixe(boitier) ?? pisteDuBoitier[boitier] {
            let t = prise.map { ch.heureChrono($0, boitier: boitier) } ?? Date().timeIntervalSince1970 + ch.ecart
            if let p = ch.passages.filter({ $0.source == piste && $0.debut <= t + 5 }).max(by: { $0.debut < $1.debut }) {
                return CodePassage(epreuve: p.epreuve, dossard: "0")
            }
        }
        if let dernier = (journal?.dernieres(300) ?? []).first(where: { $0.boitier == boitier && CodePassage.lire($0.codeRetenu) != nil }),
           let c = CodePassage.lire(dernier.codeRetenu) {
            return CodePassage(epreuve: c.epreuve, dossard: "0")
        }
        return CodePassage(epreuve: "0", dossard: "0")
    }

    // MARK: - Dossier tampon

    func verifierTampon(tampon: URL, config c: ConfigMoteur, journal j: Journal, maintenant: Date) {
        let enAttente = j.fiches(etat: .tampon)
        var derniere: [String: Date] = [:]
        for f in enAttente { derniere[f.boitier] = max(derniere[f.boitier] ?? .distantPast, f.recue) }
        let decision = forcerTampon && !enAttente.isEmpty ? RegleTampon.Decision.envoyer(raison: "vidé à la main")
            : RegleTampon.decider(enAttente: enAttente.count, tailleLot: c.tailleLot,
                                           derniereParBoitier: derniere, premiereEnAttente: enAttente.map(\.recue).min(),
                                           maintenant: maintenant, silenceMinutes: c.silenceMinutes,
                                           lightroomOccupe: RegleRegulateur.lightroomOccupe(chargeLightroom: charge),
                                           retarderSiOccupe: c.retarderSiOccupe)
        if enAttente.isEmpty { forcerTampon = false }
        guard case .envoyer(let raison) = decision else { return }
        let fm = FileManager.default
        var envoyees = 0
        for var f in enAttente {
            let source = URL(fileURLWithPath: f.chemin)
            guard fm.fileExists(atPath: source.path) else { continue }
            let nom = Renommage.libre(f.nom) { fm.fileExists(atPath: c.importLightroom.appendingPathComponent($0).path) }
            let dest = c.importLightroom.appendingPathComponent(nom)
            do {
                try fm.moveItem(at: source, to: dest)
                f.nom = nom
                f.chemin = dest.path
                f.etat = .envoyee
                j.mettreAJour(f)
                envoyees += 1
            } catch {
                message = "Tampon : \(error.localizedDescription)"
            }
        }
        if envoyees > 0 { message = "Lot de \(envoyees) photos envoyé à Lightroom : \(raison)." }
    }

}
