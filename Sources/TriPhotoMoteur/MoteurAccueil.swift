import Combine
import Foundation
import TriPhotoCommun

// Le moteur, partie « ce que voient l'Accueil et les iPhone » : résumé publié, pistes, photo de synchro (QR).
// Découpé de Moteur.swift le 30/11/2026 (rien n'a changé dans le code).
extension Moteur {
    // MARK: - Accueil

    /// Ce qui, en changeant, demande de rafraîchir l'écran.
    struct SignaturePublication: Equatable {
        var version: Int
        var enFile: Int
        var enAttenteChrono: Int
        var pause: Bool
        var message: String
        var chronoOK: Bool?
        var passages: Int
        var galerie: EtatGalerie?
        var enLigne: EtatGalerieEnLigne?
        var detections: EtatDetections
        var remises: EtatRemises
        var terrain: Int
        var alertes: String
        var synchro: Bool
        var historique: Int
        var copiesNAS: Int
        var erreurNAS: String
    }

    /// Le fichier existe-t-il encore ? Revérifié au plus toutes les 10 s par fichier (au lieu de chaque seconde).
    func existeEncore(_ chemin: String, _ maintenant: Date) -> Bool {
        if let e = existe[chemin], maintenant.timeIntervalSince(e.vu) < 10 { return e.oui }
        let oui = FileManager.default.fileExists(atPath: chemin)
        if existe.count > 20_000 { existe.removeAll() }
        existe[chemin] = (oui, maintenant)
        return oui
    }

    func publier(journal j: Journal, maintenant: Date, forcer: Bool = false) {
        let sig = SignaturePublication(version: j.version, enFile: vuesEnAttente.count, enAttenteChrono: enAttenteChrono.count,
                                       pause: pause, message: message, chronoOK: chrono?.ok, passages: chrono?.passages.count ?? 0,
                                       galerie: galerie?.etat, enLigne: enLigne?.etat, detections: etatDetections,
                                       remises: etatRemises, terrain: terrain.count, alertes: alerteLightroom + "|" + alerteSauvegarde,
                                       synchro: demandeSynchro != nil && maintenant < synchroJusqua, historique: historique?.liste.count ?? 0,
                                       copiesNAS: copiesNASEnAttente, erreurNAS: erreurNAS)
        if sig != signaturePubliee { noterChangements(maintenant) }
        if !forcer, sig == signaturePubliee, maintenant.timeIntervalSince(dernierePublication) < 5 { return }
        signaturePubliee = sig
        dernierePublication = maintenant
        numeroPublication += 1
        var r = ResumeMoteur()
        r.numero = numeroPublication
        let compte = j.compter(depuis: debutJournee)
        r.recues = compte.values.reduce(0, +)
        // « en ce moment » : les 2 dernières minutes (sur 5 minutes, le chiffre restait affiché longtemps après la rafale)
        r.parMinute = Double(j.terminees(depuis: maintenant.addingTimeInterval(-120))) / 2
        r.enFile = vuesEnAttente.count
        r.retardSecondes = vuesEnAttente.values.min().map { maintenant.timeIntervalSince($0) } ?? 0
        // à renvoyer : tant que le fichier abîmé est encore dans « _À renvoyer » (HUGO le supprime une fois renvoyé)
        r.aRenvoyer = j.fiches(etat: .aRenvoyer, limite: 500).filter { existeEncore($0.chemin, maintenant) }
        nomsARenvoyer = Dictionary(r.aRenvoyer.map { ($0.origine.lowercased(), $0.id) }, uniquingKeysWith: { a, _ in a })
        r.doublons = j.fiches(etat: .doublon, limite: 500).filter { existeEncore($0.chemin, maintenant) }
        r.enErreur = compte[.erreur] ?? 0
        r.dansTampon = compte[.tampon] ?? 0
        r.boitiers = j.boitiers(depuis: debutJournee).filter { !$0.nom.isEmpty }
            .map { ResumeMoteur.Boitier(nom: $0.nom, photos: $0.photos, derniere: $0.derniere, synchro: boitiersSynchro[$0.nom]) }
        var es = EtatSynchro()
        es.ouverte = demandeSynchro != nil && maintenant < synchroJusqua
        es.jusqua = es.ouverte ? synchroJusqua : nil
        es.dernier = dernierSynchro
        r.synchro = es
        r.boitiersSynchro = boitiersSynchro.values.sorted { $0.le > $1.le }
        r.pistesManuelles = pistesManuelles.mapValues(\.piste)
        r.ecartChrono = chrono?.ecart ?? 0
        r.galerie = galerie?.etat
        r.galerieEnLigne = enLigne?.etat
        r.detections = etatDetections
        r.remises = etatRemises
        r.engagesTerrain = terrain
        r.recentes = j.dernieres(12).map { ResumeMoteur.Recente(id: $0.id, nom: $0.nom, code: $0.codeRetenu, boitier: $0.boitier, etat: $0.etat) }
        r.chargeLightroom = charge
        r.ouvriers = ouvriers.maxConcurrentOperationCount
        r.message = message
        r.versionJournal = j.version
        r.enPause = pause
        r.pauseDepuis = pause ? pauseDepuis : nil

        // Étape 2 : séries à valider, photos de code, chrono, _00, courbe.
        r.enAttenteChrono = enAttenteChrono.count
        var series: [String: SerieAValider] = [:]
        var ordre: [String] = []
        // Séries : photos d'un même boîtier qui se suivent (moins d'une minute d'écart à la prise de vue), avec le
        // même code et la même proposition. Calculées ici, sur l'heure de prise de vue : l'ordre de traitement
        // (plusieurs photos à la fois) ne coupe plus une série en morceaux.
        let enAttente = j.fiches(etat: .aValider, limite: 2000)
            .filter { existeEncore($0.chemin, maintenant) }
            .sorted { ($0.boitier, $0.prise ?? $0.recue) < ($1.boitier, $1.prise ?? $1.recue) }
        var courante: String?
        var precedente: FichePhoto?
        for f in enAttente {
            let meme = precedente.map { p in
                p.boitier == f.boitier && p.code == f.code && p.proposition == f.proposition
                    && (f.prise ?? f.recue).timeIntervalSince(p.prise ?? p.recue) < 60
            } ?? false
            if !meme || courante == nil {
                let id = "chrono-\(f.id)"
                courante = id
                ordre.append(id)
                series[id] = SerieAValider(id: id, genre: .chrono, boitier: f.boitier, photos: [], photoCode: nil,
                                           code: f.code, proposition: f.proposition, raison: f.raison,
                                           confiance: f.confiance, preselection: [])
            }
            if let id = courante {
                series[id]?.photos.append(f)
                // Le code du photographe n'est JAMAIS coché d'office (HUGO 06/12/2026) : seules les photos en _00 ou
                // sans code le sont ; pour remplacer un vrai code, HUGO coche lui-même.
                let k = CodePassage.lire(f.code)
                if k == nil || k?.special == .inconnu { series[id]?.preselection.insert(f.id) }
                // lecture d'abord dans une variable : lire et modifier « series » dans la même ligne est refusé
                let confiance = series[id]?.confiance ?? 100
                series[id]?.confiance = min(confiance, f.confiance)
            }
            precedente = f
        }
        for pc in j.fiches(etat: .photoCode, limite: 200) where !pc.serie.isEmpty {
            guard let prise = pc.prise else { continue }
            let avant = j.precedentes(boitier: pc.boitier, avant: prise, n: 15)
            // cochées d'office : en remontant depuis la photo de code, les photos en _00 ou sans code, puis celles
            // qui portent l'ancien code juste avant (le photographe a oublié de changer son code)
            var coches: Set<Int64> = []
            for f in avant.reversed() {
                let k = CodePassage.lire(f.codeRetenu)
                if k == nil || k?.special == .inconnu { coches.insert(f.id) } else { break }
            }
            ordre.append(pc.serie)
            series[pc.serie] = SerieAValider(id: pc.serie, genre: .photoCode, boitier: pc.boitier, photos: avant, photoCode: pc,
                                             code: "", proposition: pc.proposition.isEmpty ? pc.code : pc.proposition, raison: pc.raison, confiance: coches.isEmpty ? 60 : 90,
                                             preselection: coches)
        }
        r.series = ordre.compactMap { series[$0] }
        // Rush automatique : trop de photos attendent, tout part avec le code du photographe (à reprendre au calme).
        let enAttenteChronoSeries = r.series.reduce(0) { $0 + ($1.genre == .chrono ? $1.photos.count : 0) }
        if let c = config, c.rushAuto > 0, enAttenteChronoSeries >= c.rushAuto {
            rushSurFile(qui: "rush automatique")
            r.series.removeAll { $0.genre == .chrono }
        }
        // Envoyées en rush : la proposition du chrono reste à reprendre, série par série, quand c'est calme.
        var rushs: [SerieAValider] = []
        var prec: FichePhoto?
        for f in j.fiches(drapeau: Moteur.aReprendre).sorted(by: { ($0.boitier, $0.prise ?? $0.recue) < ($1.boitier, $1.prise ?? $1.recue) }) {
            let meme = prec.map { p in
                p.boitier == f.boitier && p.code == f.code && p.proposition == f.proposition
                    && (f.prise ?? f.recue).timeIntervalSince(p.prise ?? p.recue) < 60
            } ?? false
            let sansVraiCode = CodePassage.lire(f.code).map { $0.special == .inconnu } ?? true
            if meme, !rushs.isEmpty {
                rushs[rushs.count - 1].photos.append(f)
                if sansVraiCode { rushs[rushs.count - 1].preselection.insert(f.id) }
                let confiance = rushs[rushs.count - 1].confiance
                rushs[rushs.count - 1].confiance = min(confiance, f.confiance)
            } else {
                rushs.append(SerieAValider(id: "rush-\(f.id)", genre: .rush, boitier: f.boitier, photos: [f], photoCode: nil,
                                           code: f.code, proposition: f.proposition, raison: f.raison,
                                           confiance: f.confiance, preselection: sansVraiCode ? [f.id] : []))
            }
            prec = f
        }
        r.series += rushs
        if let ch = chrono {
            r.chrono = EtatChrono(ok: ch.ok, erreur: ch.erreur, vu: ch.vu, passages: ch.passages.count, liens: ch.etats)
            let ps = ch.passages
            var parPiste: [String: Passage] = [:]
            for p in ps where (parPiste[p.source]?.debut ?? -1) < p.debut { parPiste[p.source] = p }
            let t = maintenant.timeIntervalSince1970 + ch.ecart
            r.enPiste = parPiste.map { EnPiste(piste: $0.key, passage: $0.value, termine: ($0.value.fin ?? .infinity) + 60 < t) }
                .sorted { $0.piste < $1.piste }
            r.passagesRecents = Array(ps.sorted { $0.debut > $1.debut }.prefix(40))
        }
        if maintenant.timeIntervalSince(dernierCalcul) >= 10 {
            dernierCalcul = maintenant
            // « 80 » = divers (ligne 80 du fichier d'attribution) : jamais à attribuer (HUGO 06/12/2026)
            cache00 = j.fiches00(depuis: debutJournee).filter { !$0.a(Moteur.garde00) && !Moteur.divers($0.codeRetenu) }
            let derniere = j.dernieres(30).compactMap { CodePassage.lire($0.codeRetenu) }.first { $0.special == nil }
            if let e = derniere?.epreuve { cacheCourbe = (e, j.photosParCode(epreuve: e, depuis: debutJournee).map { CodeCompte(code: $0.code, photos: $0.photos) }) }
        }
        r.sans00 = cache00
        r.epreuveCourbe = cacheCourbe.0
        r.photosParCode = cacheCourbe.1
        // alerte : beaucoup de _00 sur un boîtier (30 dernières photos)
        var parBoitier: [String: (Int, Int)] = [:]
        for f in j.dernieres(150) where (f.etat == .envoyee || f.etat == .tampon) && !Moteur.divers(f.codeRetenu) {
            let k = CodePassage.lire(f.codeRetenu)
            let v = parBoitier[f.boitier] ?? (0, 0)
            if v.0 < 30 { parBoitier[f.boitier] = (v.0 + 1, v.1 + ((k == nil || k?.special == .inconnu) ? 1 : 0)) }
        }
        for (b, v) in parBoitier where v.0 >= 10 && Double(v.1) / Double(v.0) > 0.4 {
            r.alertes.append("\(b) : \(v.1) photos sur \(v.0) en _00 ou sans code.")
        }
        publierPistes(&r, journal: j, maintenant: maintenant)
        // boîtier qui travaille sans photo de synchro (son heure n'est pas vérifiée)
        if chrono != nil {
            for b in r.boitiers where b.synchro == nil && b.photos >= 5 && maintenant.timeIntervalSince(b.derniere ?? .distantPast) < 1800 {
                r.alertes.append("\(b.nom) : pas de photo de synchro (heure du boîtier non vérifiée).")
            }
        }
        if !alerteSauvegarde.isEmpty { r.alertes.append(alerteSauvegarde) }
        if !alerteLightroom.isEmpty { r.alertes.append(alerteLightroom) }
        r.alerteLightroom = alerteLightroom
        r.copiesNASEnAttente = copiesNASEnAttente
        r.erreurNAS = erreurNAS
        r.historiqueCodes = Array((historique?.liste ?? []).suffix(60).reversed())
        // tableau des épreuves : refait quand des photos ou des passages arrivent, sinon toutes les 10 s
        let cleEpreuves = "\(j.version)|\(chrono?.passages.count ?? -1)"
        if let c = cacheEpreuves, c.cle == cleEpreuves, maintenant.timeIntervalSince(c.le) < 10 {
            r.epreuves = c.l
        } else {
            if let ch = chrono {
                let t = maintenant.timeIntervalSince1970 + ch.ecart
                r.epreuves = TableauEpreuves.calculer(concours: config?.concours, passages: ch.passages, compteParCode: r.compteParCode,
                                                      suivis: Array(r.suivis.values), jour: Moteur.jourISO(maintenant), maintenant: t)
            } else {
                r.epreuves = TableauEpreuves.calculer(concours: config?.concours, passages: [], compteParCode: r.compteParCode,
                                                      suivis: [], jour: Moteur.jourISO(maintenant), maintenant: maintenant.timeIntervalSince1970)
            }
            cacheEpreuves = (cleEpreuves, maintenant, r.epreuves)
        }
        if let g = r.galerie, g.ok == false { r.alertes.append(g.message) }
        if let g = r.galerieEnLigne, g.ok == false { r.alertes.append(g.message) }
        DispatchQueue.main.async { self.resume = r }
    }

    /// « 2026-11-29 » (dates des épreuves FFE).
    static func jourISO(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    // MARK: - Pistes (app Piste sur les iPhone)

    func publierPistes(_ r: inout ResumeMoteur, journal j: Journal, maintenant: Date) {
        if maintenant.timeIntervalSince(dernierCalcul) < 1 {       // recalculé en même temps que la courbe (10 s)
            cacheCompte = j.compteParCode(depuis: debutJournee)
            cacheBienArrivees = j.fiches(etat: .retiree, majDepuis: maintenant.addingTimeInterval(-600))
                .filter { $0.erreur == Moteur.bienArrivee }
        }
        r.compteParCode = cacheCompte
        r.bienArrivees = cacheBienArrivees.filter { maintenant.timeIntervalSince($0.maj) < 600 }
        r.boitierPiste = pisteDuBoitier
        r.prefixeBoitier = prefixeBoitier
        guard let ch = chrono else { return }
        let t = maintenant.timeIntervalSince1970 + ch.ecart
        r.heureChrono = t
        let ps = ch.passages
        for source in Set(ps.map(\.source)) {
            r.suivis[source] = SuiviPiste.calculer(source: source, passages: ps, concours: config?.concours, maintenant: t)
        }
        // dernières photos de chaque boîtier (code du photographe, tel que réglé sur le boîtier)
        var photos: [String: [(code: String, prise: Double)]] = [:]
        var derniere: [String: Double] = [:]
        for f in j.dernieres(150) where ![.aRenvoyer, .doublon, .ecartee].contains(f.etat) {
            guard let p = f.prise, !f.boitier.isEmpty else { continue }
            let h = ch.heureChrono(p, boitier: f.boitier)
            photos[f.boitier, default: []].append((code: f.code, prise: h))
            derniere[f.boitier] = max(derniere[f.boitier] ?? 0, h)
        }
        for (b, l) in photos {
            guard let source = pisteDuBoitier[b], let s = r.suivis[source],
                  let a = SuiviPiste.alerteCode(boitier: b, photos: l, suivi: s) else { continue }
            if let vue = alertesVues[b], (derniere[b] ?? 0) <= vue { continue }    // « c'est changé » : on attend la photo suivante
            r.alertesCode.append(a)
            r.alertes.append("\(b) (\(source)) : photos encore en \(a.ancien), l'épreuve \(s.epreuve) a commencé.")
        }
        // couple sans aucune photo alors que le boîtier de la piste travaille
        for (source, s) in r.suivis {
            guard let p = s.precedent, let fin = p.fin ?? s.enPiste?.debut, fin + 60 < t, t - fin < 900,
                  p.code.special == nil, (cacheCompte[p.code.texte] ?? 0) == 0 else { continue }
            let actif = pisteDuBoitier.contains { $0.value == source && t - (derniere[$0.key] ?? 0) < 600 }
            if actif { r.alertes.append("\(source) : aucune photo de \(p.code.texte) (\(p.cavalier)).") }
        }
    }

    /// Code de l'épreuve 80 (divers ; 180, 280… quand plusieurs concours sont réunis) : ignoré dans les _00.
    public static func divers(_ code: String) -> Bool {
        guard let c = CodePassage.lire(code), let n = Int(c.epreuve) else { return false }
        return n % 100 == 80
    }

    /// « DERB1340-35.JPG » → « DERB », « IMG_8812.JPG » → « IMG_ ».
    public static func prefixe(_ nom: String) -> String {
        String(nom.prefix { !$0.isNumber }).uppercased()
    }

    /// Des iPhone suivent les pistes : le chrono est interrogé toutes les 8 s, même sans photo à vérifier.
    public func suivreEnDirect(_ actif: Bool) { file.async { [weak self] in self?.direct = actif } }

    /// « C'est changé » touché sur l'iPhone : l'alerte ne revient que si la photo suivante a encore l'ancien code.
    public func alerteVue(boitier: String) {
        file.async { [weak self] in
            guard let self, let j = self.journal, let ch = self.chrono else { return }
            let h = j.dernieres(150).filter { $0.boitier == boitier }.compactMap(\.prise).map { ch.heureChrono($0, boitier: boitier) }.max() ?? 0
            self.alertesVues[boitier] = h
        }
    }

    /// Photos prises autour d'une heure (bouton INCIDENT d'un iPhone), tous boîtiers.
    public func photosAutour(_ heure: Date, secondes: Double = 60) -> [FichePhoto] {
        file.sync {
            (journal?.dernieres(3000) ?? []).filter {
                guard let p = $0.prise else { return false }
                return abs(p.timeIntervalSince(heure)) <= secondes && ![.aRenvoyer, .doublon, .ecartee, .photoCode].contains($0.etat)
            }.sorted { ($0.prise ?? .distantPast) < ($1.prise ?? .distantPast) }
        }
    }

    // MARK: - Photo de synchro (QR)

    /// Ouvre la synchro : pendant `minutes`, une photo du QR règle le boîtier qui l'a prise, avec ces choix.
    public func ouvrirSynchro(_ d: DemandeSynchro, minutes: Double = 10) {
        file.async { [weak self] in
            guard let self else { return }
            if self.demandeSynchro == nil || Date() >= self.synchroJusqua { self.synchroDebut = Date() }
            self.demandeSynchro = d
            self.synchroJusqua = Date().addingTimeInterval(minutes * 60)
        }
    }

    public func fermerSynchro() {
        file.async { [weak self] in
            self?.demandeSynchro = nil
            self?.synchroJusqua = .distantPast
        }
    }

    /// Change le nom, la piste ou le photographe d'un boîtier déjà synchronisé (sans refaire la photo).
    public func modifierBoitier(_ s: BoitierSynchro) {
        file.async { [weak self] in
            guard let self, self.boitiersSynchro[s.boitier] != nil else { return }
            self.enregistrerSynchro(s, nouveau: false)
        }
    }

    /// Oublie la synchro d'un boîtier (son heure n'est plus corrigée).
    public func oublierBoitier(_ boitier: String) {
        file.async { [weak self] in
            guard let self else { return }
            self.boitiersSynchro[boitier] = nil
            self.sauverSynchro()
        }
    }

    func enregistrerSynchro(_ s: BoitierSynchro, nouveau: Bool = true) {
        boitiersSynchro[s.boitier] = s
        if !s.source.isEmpty, pistesManuelles[s.boitier] == nil { pisteDuBoitier[s.boitier] = s.source }
        if nouveau {
            dernierSynchro = s
            // le nom est propre à chaque boîtier : le suivant devra en recevoir un autre (piste et photographe restent)
            demandeSynchro?.nom = ""
        }
        sauverSynchro()
    }

    func sauverSynchro() {
        chrono?.regler(ecarts: boitiersSynchro.mapValues(\.ecart))
        guard let f = fichierSynchro else { return }
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let d = try? e.encode(Array(boitiersSynchro.values)) { try? d.write(to: f, options: .atomic) }
    }

    func chargerSynchro() {
        guard let f = fichierSynchro, let d = try? Data(contentsOf: f) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        guard let l = try? dec.decode([BoitierSynchro].self, from: d) else { return }
        boitiersSynchro = Dictionary(l.map { ($0.boitier, $0) }, uniquingKeysWith: { a, _ in a })
        for s in l where !s.source.isEmpty && pistesManuelles[s.boitier] == nil { pisteDuBoitier[s.boitier] = s.source }
        chrono?.regler(ecarts: boitiersSynchro.mapValues(\.ecart))
    }

    /// Correction des codes d'après le chrono : oui, ou « info seule » (rien n'est corrigé, l'iPhone garde ses infos).
    public func reglerCorrection(_ actif: Bool) { file.async { [weak self] in self?.corrigerCodes = actif } }

    // MARK: - Piste de chaque boîtier (HUGO 06/12/2026)

    /// Donne une piste à un boîtier (nil : retour au choix automatique). La correction des codes d'après le chrono
    /// ne regarde plus que les passages de cette piste.
    public func attribuerPiste(boitier: String, piste: String?, source: String) {
        file.async { [weak self] in
            guard let self else { return }
            if let piste, !piste.isEmpty {
                self.pistesManuelles[boitier] = PisteBoitier(boitier: boitier, piste: piste, source: source)
            } else {
                self.pistesManuelles[boitier] = nil
            }
            self.pisteDuBoitier[boitier] = self.pisteFixe(boitier)
            self.sauverPistes()
        }
    }

    /// Piste du chrono imposée pour ce boîtier : choisie à la main, sinon donnée par sa photo du QR. nil : aucune.
    /// Appelé sur la file du moteur.
    func pisteFixe(_ boitier: String) -> String? {
        if let m = pistesManuelles[boitier] {
            return m.source.isEmpty ? retrouverSource(m.piste) : m.source
        }
        if let s = boitiersSynchro[boitier], !s.source.isEmpty { return s.source }
        if let s = boitiersSynchro[boitier], !s.piste.isEmpty { return retrouverSource(s.piste) }
        return nil
    }

    /// Piste du chrono qui porte ce nom (« Piste 2 » → « Piste 2 » ou « HM Timing · Piste 2 »), quand le Mac ne la
    /// connaissait pas encore au moment du choix. Rend le nom tel quel si le chrono ne l'a pas encore vue.
    func retrouverSource(_ piste: String) -> String {
        let sources = Set((chrono?.passages ?? []).map(\.source))
        if sources.contains(piste) { return piste }
        if let s = sources.first(where: { ConfigLienChrono.brut($0).caseInsensitiveCompare(piste) == .orderedSame }) { return s }
        let chiffres = piste.filter(\.isNumber)
        if !chiffres.isEmpty {
            let l = sources.filter { ConfigLienChrono.brut($0).filter(\.isNumber) == chiffres }
            if l.count == 1, let s = l.first { return s }
        }
        return piste
    }

    func sauverPistes() {
        guard let f = fichierPistes else { return }
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let d = try? e.encode(Array(pistesManuelles.values)) { try? d.write(to: f, options: .atomic) }
    }

    func chargerPistes() {
        pistesManuelles = [:]
        guard let f = fichierPistes, let d = try? Data(contentsOf: f),
              let l = try? JSONDecoder().decode([PisteBoitier].self, from: d) else { return }
        pistesManuelles = Dictionary(l.map { ($0.boitier, $0) }, uniquingKeysWith: { a, _ in a })
        for b in pistesManuelles.keys { pisteDuBoitier[b] = pisteFixe(b) }
    }

    /// « Réessayer maintenant » (Boîte noire › Liaisons, HUGO 06/12/2026) : un problème réglé en coulisse (NAS
    /// rebranché, galerie revenue…) est repris tout de suite, sans attendre la fin des délais entre deux essais.
    public func reessayerMaintenant() {
        file.async { [weak self] in
            guard let self else { return }
            self.dernierEnvoiNAS = .distantPast
            self.envoyerBoite(Date())
            self.galerie?.maintenant()
            self.enLigne?.envoyerMaintenant()
            self.chrono?.actualiserSiBesoin(depuis: self.debutJournee)
            if let j = self.journal { self.publier(journal: j, maintenant: Date(), forcer: true) }
        }
    }

    /// Galerie du stand : rafraîchir tout de suite (bouton).
    public func rafraichirGalerie() { file.async { [weak self] in self?.galerie?.maintenant() } }

}
