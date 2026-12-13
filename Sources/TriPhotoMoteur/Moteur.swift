import Combine
import Foundation
import TriPhotoCommun

/// Ce dont le moteur a besoin, figé au démarrage de la journée.
public struct ConfigMoteur {
    public var reception: URL
    public var importLightroom: URL
    public var tampon: URL?               // nil : pas de dossier tampon
    public var serveur: URL
    public var cote: Int
    public var qualite: Int
    public var cube: FichierCube?
    public var concours: Concours?
    public var tailleLot: Int
    public var silenceMinutes: Int
    public var retarderSiOccupe: Bool
    public var journal: URL        // fichier du journal (base SQLite)
    public var travailLightroom: URL?   // pour retrouver une photo déjà importée par Lightroom, et la suivre
    public var chrono: ConfigChrono?    // nil : pas de chrono, les photos partent avec le code du photographe
    /// Une photo en _00 (ou sans code) attend tant de minutes une photo de code ou le chrono avant de partir.
    public var attente00Minutes: Double
    /// Rafraîchissement de la galerie du stand (serveur local) par lots. nil : pas de rafraîchissement.
    public var galerie: ConfigGalerie?
    /// Envoi vers la galerie en ligne (FTP, FTP sur TLS ou SFTP). nil : pas d'envoi.
    public var galerieEnLigne: ConfigGalerieEnLigne?
    /// Les engagés terrain du concours (fichier JSON). nil : pas d'engagés terrain gardés.
    public var fichierTerrain: URL?
    /// Étape 5 : mémoire partagée (détections en tâche de fond). nil : pas de détections.
    public var memoire: Memoire?
    /// Remises des prix (_99) : les meilleures photos copiées dans un dossier Google Drive. nil : pas de copie.
    public var remises: ConfigRemises?
    /// Sauvegarde des originaux sur un 2e disque (option) : dossier racine, un sous-dossier par jour. nil : pas de sauvegarde.
    public var sauvegarde: URL?
    /// Rush : dès que tant de photos attendent dans « À valider », tout part avec le code du photographe et reste
    /// « à reprendre au calme ». 0 : jamais automatique (bouton seulement).
    public var rushAuto: Int
    /// Photos traitées en même temps au plus (HUGO 26/11 : « 10, 20 en parallèle »). 0 : automatique, selon les
    /// cœurs du Mac (Mac mini 10 cœurs : jusqu'à 8). Le tri reste en priorité basse : Lightroom passe toujours avant.
    public var ouvriersMax: Int

    public init(reception: URL, importLightroom: URL, tampon: URL?, serveur: URL, cote: Int, qualite: Int,
                cube: FichierCube?, concours: Concours?, tailleLot: Int, silenceMinutes: Int,
                retarderSiOccupe: Bool, journal: URL, travailLightroom: URL? = nil, chrono: ConfigChrono? = nil,
                attente00Minutes: Double = 2, galerie: ConfigGalerie? = nil,
                galerieEnLigne: ConfigGalerieEnLigne? = nil, fichierTerrain: URL? = nil,
                memoire: Memoire? = nil, remises: ConfigRemises? = nil, sauvegarde: URL? = nil, rushAuto: Int = 0, ouvriersMax: Int = 0) {
        self.reception = reception
        self.importLightroom = importLightroom
        self.tampon = tampon
        self.serveur = serveur
        self.cote = cote
        self.qualite = qualite
        self.cube = cube
        self.concours = concours
        self.tailleLot = tailleLot
        self.silenceMinutes = silenceMinutes
        self.retarderSiOccupe = retarderSiOccupe
        self.journal = journal
        self.travailLightroom = travailLightroom
        self.chrono = chrono
        self.attente00Minutes = attente00Minutes
        self.galerie = galerie
        self.galerieEnLigne = galerieEnLigne
        self.fichierTerrain = fichierTerrain
        self.memoire = memoire
        self.remises = remises
        self.sauvegarde = sauvegarde
        self.rushAuto = rushAuto
        self.ouvriersMax = ouvriersMax
    }
}

/// Résumé affiché sur l'accueil, recalculé chaque seconde.
public struct ResumeMoteur {
    public struct Boitier: Identifiable {
        public var id: String { nom }
        public var nom: String
        public var photos: Int
        public var derniere: Date?
        /// Photo de synchro : nom donné, piste, photographe, écart d'heure.
        public var synchro: BoitierSynchro?
        public var nomAffiche: String { synchro?.nomAffiche ?? nom }
    }
    public struct Recente: Identifiable {
        public var id: Int64
        public var nom: String
        public var code: String
        public var boitier: String
        public var etat: EtatPhoto
    }

    public var recues = 0
    public var parMinute = 0.0
    public var enFile = 0
    public var retardSecondes = 0.0
    public var aRenvoyer: [FichePhoto] = []
    public var doublons: [FichePhoto] = []
    public var enErreur = 0
    public var derniereErreur = ""
    public var dansTampon = 0
    public var boitiers: [Boitier] = []
    public var recentes: [Recente] = []
    public var chargeLightroom = 0.0
    public var ouvriers = 3
    public var message = ""
    /// Bouton Pause : plus rien ne part (serveur, Lightroom, galerie) ; les photos attendent dans la réception.
    public var enPause = false
    /// Depuis quand (pour l'alerte « en pause depuis plus de 15 min » du stand, HUGO 30/11/2026).
    public var pauseDepuis: Date?
    /// Numéro de publication (augmente à chaque rafraîchissement) : les iPhone ne sont recalculés que s'il change.
    public var numero = 0

    // Étape 2
    public var series: [SerieAValider] = []
    /// Photos mises de côté en attente de validation (les photos de code comptent pour une).
    public var aValider: Int { series.reduce(0) { $0 + ($1.genre == .photoCode ? 1 : $1.genre == .rush ? 0 : $1.photos.count) } }
    /// Photos envoyées en rush avec le code du photographe, dont la proposition du chrono reste à reprendre au calme.
    public var aReprendre: Int { series.reduce(0) { $0 + ($1.genre == .rush ? $1.photos.count : 0) } }
    public var enAttenteChrono = 0
    public var chrono: EtatChrono?
    public var enPiste: [EnPiste] = []
    public var passagesRecents: [Passage] = []
    public var sans00: [FichePhoto] = []
    public var photosParCode: [CodeCompte] = []
    public var epreuveCourbe = ""
    public var alertes: [String] = []
    /// Accueil « Toutes les épreuves » (retours du 29/11) : une ligne par épreuve du jour.
    public var epreuves: [LigneEpreuve] = []
    /// Photos jamais retrouvées dans le dossier de travail Lightroom (vide : tout va bien) — voyant de l'accueil.
    public var alerteLightroom = ""
    /// Changements de code du jour, le plus récent d'abord (60 au plus).
    public var historiqueCodes: [ChangementCode] = []

    // Étape 3 : app Piste
    /// Ce qui se passe sur chaque piste, par nom de piste du chrono (« source »).
    public var suivis: [String: SuiviPiste] = [:]
    /// Boîtier → piste du chrono (apprise sur les photos au bon code).
    public var boitierPiste: [String: String] = [:]
    public var alertesCode: [AlerteCodePiste] = []
    /// Photos parties par code aujourd'hui (« #12_03 » → 8).
    public var compteParCode: [String: Int] = [:]
    /// Photos renvoyées et bien arrivées ces 10 dernières minutes (nom d'origine).
    public var bienArrivees: [FichePhoto] = []
    /// Heure du chrono maintenant (horloge du Mac + écart).
    public var heureChrono: Double = 0
    /// Change dès qu'une photo est ajoutée ou modifiée dans le journal (Revue en direct).
    public var versionJournal = 0
    /// Début du nom des photos d'un boîtier (« DERB ») → boîtier : retrouve le boîtier d'une photo illisible.
    public var prefixeBoitier: [String: String] = [:]

    // Photo de synchro (QR) et galerie du stand
    public var synchro = EtatSynchro()
    public var boitiersSynchro: [BoitierSynchro] = []
    /// Piste choisie à la main pour chaque boîtier (boîtier → piste des réglages).
    public var pistesManuelles: [String: String] = [:]
    /// Heure du chrono − heure du Mac (pour l'heure affichée dans le QR).
    public var ecartChrono: Double = 0
    public var galerie: EtatGalerie?

    // Étape 4 : galerie en ligne, engagés terrain
    public var galerieEnLigne: EtatGalerieEnLigne?
    public var engagesTerrain: [EngageTerrain] = []

    // Étape 5 : mémoire, détections, remises des prix
    public var detections = EtatDetections()
    public var remises = EtatRemises()
    // Boîte d'envoi du NAS (analyse du 30/11/2026) : copies .cube qui attendent d'aller sur le NAS du stand.
    public var copiesNASEnAttente = 0
    public var erreurNAS = ""

    public init() {}
}

/// Nombre de photos d'un code (courbe photos par cavalier).
public struct CodeCompte: Sendable {
    public var code: String
    public var photos: Int
}

/// Le lien avec le chrono, pour l'accueil.
public struct EtatChrono: Sendable {
    public var ok: Bool?
    public var erreur: String
    public var vu: Date?
    public var passages: Int
    /// Un état par chrono (plusieurs HM Timing, plusieurs captures Horse & Comp).
    public var liens: [EtatLienChrono] = []
}

/// Ce qui est en piste en ce moment, piste par piste (d'après le chrono).
public struct EnPiste: Identifiable, Sendable {
    public var id: String { piste }
    public var piste: String
    public var passage: Passage
    public var termine: Bool
}

/// Une série « À valider » : photos qui se suivent, même boîtier, même code, même proposition.
/// Ou une photo de code, avec les photos d'avant parmi lesquelles choisir.
public struct SerieAValider: Identifiable, Sendable {
    public enum Genre: Sendable { case chrono, photoCode, rush }
    public var id: String
    public var genre: Genre
    public var boitier: String
    public var photos: [FichePhoto]          // chrono : les photos de la série ; photo de code : les 15 d'avant
    public var photoCode: FichePhoto?
    public var code: String                  // code du photographe
    public var proposition: String
    public var raison: String
    public var confiance: Int
    public var preselection: Set<Int64>      // photos cochées d'office
}

/// Le moteur photos (étape 1) : surveille le dossier de réception et, pour chaque photo :
/// contrôle → renommage → copie .cube vers le serveur local → IPTC dans l'original → import Lightroom.
///
/// Tout tourne en priorité basse (« utility », comme au test de vitesse), 1 à 3 photos à la fois selon le
/// travail de Lightroom. Le journal note chaque étape : après un plantage, on reprend là où on en était.
public final class Moteur: ObservableObject {
    public init() {}

    @Published public internal(set) var actif = false
    @Published public internal(set) var resume = ResumeMoteur()

    let file = DispatchQueue(label: "tri-photo.moteur", qos: .utility)
    let ouvriers: OperationQueue = {
        let q = OperationQueue()
        q.name = "tri-photo.ouvriers"
        q.qualityOfService = .utility
        q.maxConcurrentOperationCount = 3
        return q
    }()
    let regulateur = Regulateur()

    // Tout ce qui suit n'est touché que depuis `file`.
    var config: ConfigMoteur?
    var journal: Journal?
    var minuterie: DispatchSourceTimer?
    var tailles: [String: UInt64] = [:]        // taille vue au tour précédent (fichier en cours d'arrivée ?)
    var enCours: Set<String> = []
    var reessayerApres: [String: Date] = [:]
    var vuesEnAttente: [String: Date] = [:]    // première fois qu'une photo a été vue (pour le retard)
    var charge = 0.0
    var debutJournee = Calendar.current.startOfDay(for: Date())
    var message = ""
    var alerteSauvegarde = ""
    var historique: HistoriqueCodes?               // changements de code du jour (retours du 29/11)
    var alerteLightroom = ""                     // photos jamais retrouvées dans le dossier de travail (29/11)
    var derniereVerifLightroom = Date.distantPast
    var pause = false
    var pauseDepuis: Date?
    var chrono: Chrono?
    var enAttenteChrono: [String: Date] = [:]           // photos gardées en réception (chrono, _00)
    var pisteDuBoitier: [String: String] = [:]          // apprise sur les photos conformes
    var derniereSerie: [String: (cle: String, id: String, quand: Date)] = [:]
    var suivi: SuiviLightroom?
    var dernierSuivi = Date.distantPast
    var dernierCalcul = Date.distantPast
    // Performances (HUGO 30/11/2026) : l'écran n'est rafraîchi que quand quelque chose a changé (au plus une fois
    // par seconde, sinon toutes les 5 s pour les heures et les débits), et les fichiers ne sont revérifiés que toutes
    // les 10 s.
    var signaturePubliee: SignaturePublication?
    var numeroPublication = 0
    var dernierePublication = Date.distantPast
    var existe: [String: (oui: Bool, vu: Date)] = [:]
    var cacheEpreuves: (cle: String, le: Date, l: [LigneEpreuve])?
    var cache00: [FichePhoto] = []
    var cacheCourbe: (String, [CodeCompte]) = ("", [])
    var cacheCompte: [String: Int] = [:]
    var cacheBienArrivees: [FichePhoto] = []
    var nomsARenvoyer: [String: Int64] = [:]           // nom d'origine (minuscules) → photo mal arrivée
    var alertesVues: [String: Double] = [:]            // boîtier → heure de la dernière photo quand vue
    var direct = false                                  // des iPhone suivent les pistes
    var prefixeBoitier: [String: String] = [:]
    var demandeSynchro: DemandeSynchro?
    var synchroDebut = Date.distantPast
    var synchroJusqua = Date.distantPast
    var dernierSynchro: BoitierSynchro?
    var boitiersSynchro: [String: BoitierSynchro] = [:]
    var pistesManuelles: [String: PisteBoitier] = [:]   // boîtier → piste choisie à la main (06/12)
    /// Faux : « info seule » (HUGO 06/12/2026), le chrono renseigne l'accueil et les iPhone mais ne corrige plus
    /// aucun code ; les photos partent avec le code du photographe.
    var corrigerCodes = true
    var galerie: GalerieStand?
    /// Boîte d'envoi du NAS (30/11/2026) : les copies .cube passent par le disque du Mac, le NAS ne bloque plus le tri.
    var boite: BoiteEnvoi?
    let envoiNAS = DispatchQueue(label: "tri-photo.envoi-nas", qos: .utility)
    var envoiNASEnCours = false
    var minuterieBoite: DispatchSourceTimer?
    var dernierEnvoiNAS = Date.distantPast
    var copiesNASEnAttente = 0
    var erreurNAS = ""
    /// Envois vers le NAS ratés d'affilée : une erreur n'est montrée qu'à la 2e de suite (un raté isolé du partage
    /// SMB repart tout seul au tour suivant, HUGO 13/12/2026).
    var echecsEnvoiNAS = 0
    var dernierMenage = Date.distantPast
    var videsVus: Set<String> = []
    /// Galerie en ligne : gardée après « Arrêter le tri » (les envois de nuit continuent tant que l'app est ouverte).
    var enLigne: GalerieEnLigne?
    var dernierEnLigne = Date.distantPast
    var terrain: [EngageTerrain] = []
    var dernierTerrain = Date.distantPast
    var forcerTampon = false
    // Étape 5 : détections en tâche de fond (une photo à la fois, priorité la plus basse, seulement au calme)
    let detections: OperationQueue = {
        let q = OperationQueue()
        q.name = "tri-photo.detections"
        q.qualityOfService = .background
        q.maxConcurrentOperationCount = 1
        return q
    }()
    var reconnaissance: Reconnaissance?
    var detecteurCode: DetecteurCode?                   // photos de code apprises (06/12)
    var regardsCode: [String: IndicesCode] = [:]        // regard déjà fait sur une photo de code possible (par chemin)
    var dernierDetection = Date.distantPast
    var etatDetections = EtatDetections()
    var dernierRemises = Date.distantPast
    var remisesFaites: [String: [String]] = [:]       // dossier de l'épreuve → noms des photos copiées
    var etatRemises = EtatRemises()
    var fichierPistes: URL? { config.map { $0.journal.deletingLastPathComponent().appendingPathComponent("boitiers-pistes.json") } }
    var fichierSynchro: URL? { config.map { $0.journal.deletingLastPathComponent().appendingPathComponent("boitiers-synchro.json") } }

    public static let dossierARenvoyer = "_À renvoyer"
    public static let dossierAAttribuer = "À attribuer"
    public static let dossierDoublons = "_Doublons"
    public static let dossierAValider = "_À valider"
    public static let dossierPhotosCode = "_Photos de code"
    public static let dossierSynchro = "_Synchro"
    /// Dossier de la réception où un concours rangé laisse ses photos pas finies (« Restes – Grand Prix ») :
    /// jamais trié par le concours suivant.
    public static let prefixeRestes = "Restes – "
    static let doublonAccepte = "Doublon accepté par HUGO"
    static let codeGarde = "Code du photographe gardé par HUGO"
    static let pasPhotoCode = "Pas une photo de code (HUGO)"
    static let sansChrono = "Partie sans vérification du chrono"
    static let aReprendre = "Envoyée en rush, à reprendre"
    public static let bienArrivee = "Renvoyée : bien arrivée"

    // MARK: - Démarrer / arrêter

    public func demarrer(_ c: ConfigMoteur) throws {
        let j = try Journal(fichier: c.journal)
        file.sync {
            self.config = c
            self.journal = j
            self.debutJournee = Calendar.current.startOfDay(for: Date())
            self.historique = HistoriqueCodes(dossier: c.journal.deletingLastPathComponent(), jour: Moteur.jourISO(Date()))
            self.message = ""
            self.chrono = c.chrono.map { Chrono(config: $0, concours: c.concours) }
            self.suivi = c.travailLightroom.map { SuiviLightroom(dossier: $0) }
            self.galerie = c.galerie.flatMap { $0.adresse.isEmpty ? nil : GalerieStand(config: $0, racine: c.serveur) }
            self.minuterieBoite?.cancel()
            self.minuterieBoite = nil
            self.boite = BoiteEnvoi(serveur: c.serveur, dossier: c.journal.deletingLastPathComponent())
            JournalTechnique.partage.regler(dossier: c.journal.deletingLastPathComponent())
            JournalTechnique.partage.noter("Tri", "démarré · réception \(c.reception.path) · NAS \(c.serveur.path)")
            self.dernierEnvoiNAS = .distantPast
            if let g = c.galerieEnLigne {
                if let e = self.enLigne { e.regler(g) } else { self.enLigne = GalerieEnLigne(config: g) }
            } else {
                self.enLigne = nil
            }
            self.dernierEnLigne = .distantPast
            self.chargerTerrain()
            self.reconnaissance = nil
            self.detecteurCode = nil
            self.regardsCode = [:]
            self.chargerRemises()
            self.chargerSynchro()
            self.chargerPistes()
            self.enAttenteChrono = [:]
            self.pause = false
            self.enLigne?.mettreEnPause(false)
            self.minuterie?.cancel()       // « Démarrer » cliqué deux fois : jamais deux minuteries en même temps
            let t = DispatchSource.makeTimerSource(queue: file)
            t.schedule(deadline: .now(), repeating: 1.0, leeway: .milliseconds(200))
            t.setEventHandler { [weak self] in self?.tour() }
            self.minuterie = t
            t.resume()
        }
        DispatchQueue.main.async { self.actif = true }
    }

    /// Arrête la surveillance. Les photos en cours de traitement finissent proprement.
    public func arreter() {
        JournalTechnique.partage.noter("Tri", "arrêté")
        file.sync {
            minuterie?.cancel()
            minuterie = nil
            config = nil
            // Les copies qui attendent encore dans la boîte d'envoi continuent de partir vers le NAS tant que
            // l'app est ouverte (fin de journée, NAS rebranché après l'arrêt du tri).
            if boite != nil {
                let t = DispatchSource.makeTimerSource(queue: file)
                t.schedule(deadline: .now() + 2, repeating: 5.0, leeway: .seconds(1))
                t.setEventHandler { [weak self] in
                    guard let self else { return }
                    if self.boite == nil || (self.copiesNASEnAttente == 0 && !self.envoiNASEnCours && self.dernierEnvoiNAS != .distantPast) {
                        self.minuterieBoite?.cancel(); self.minuterieBoite = nil; return
                    }
                    self.envoyerBoite(Date())
                }
                minuterieBoite?.cancel()
                minuterieBoite = t
                t.resume()
            }
        }
        DispatchQueue.main.async { self.actif = false }
    }

    /// Sur `file` : note dans le journal technique ce qui a changé (NAS, chrono, Lightroom, galeries, pause, erreurs).
    func noterChangements(_ maintenant: Date) {
        let jt = JournalTechnique.partage
        jt.suivre("Pause", pause ? "envois en pause" : "", normal: "reprise")
        jt.suivre("NAS", erreurNAS, normal: "OK, plus rien en attente")
        if let ch = chrono {
            jt.suivre("Chrono", ch.ok == false ? "injoignable" : (ch.ok == true ? "" : "pas encore joint"), normal: "OK")
        }
        jt.suivre("Lightroom", alerteLightroom)
        jt.suivre("Sauvegarde", alerteSauvegarde)
        if let g = galerie?.etat { jt.suivre("Galerie du stand", g.ok == false ? g.message : "") }
        if let g = enLigne?.etat { jt.suivre("Galerie en ligne", g.ok == false ? g.message : "") }
        jt.suivre("Message", message, normal: "—")
    }

    /// Sur `file` : lance un envoi de la boîte vers le NAS (au plus un à la fois, toutes les 2 s au plus).
    func envoyerBoite(_ maintenant: Date) {
        // régulateur (§3.8) : en rafale ou quand Lightroom travaille, les copies du NAS passent après
        let retard = (vuesEnAttente.values.min().map { maintenant.timeIntervalSince($0) } ?? 0) > 5
        let cadence = RegleRegulateur.envoiNAS(fileEnRetard: retard, chargeLightroom: charge)
        guard let b = boite, !envoiNASEnCours, maintenant.timeIntervalSince(dernierEnvoiNAS) >= cadence.intervalle else { return }
        envoiNASEnCours = true
        dernierEnvoiNAS = maintenant
        envoiNAS.async { [weak self] in
            let r = b.envoyer(duree: cadence.duree) { dossier, neuf in self?.file.async { self?.galerie?.copieFaite(dans: dossier, nouveau: neuf) } }
            let reste = b.nombreEnAttente
            let absent = b.absentDurablement
            self?.file.async {
                guard let self else { return }
                self.envoiNASEnCours = false
                self.copiesNASEnAttente = reste
                self.echecsEnvoiNAS = r.erreur == nil ? 0 : self.echecsEnvoiNAS + 1
                self.erreurNAS = (self.echecsEnvoiNAS >= 2 ? r.erreur : nil) ?? (absent && reste > 0
                    ? "NAS du stand absent : \(reste) copie\(reste > 1 ? "s" : "") attend\(reste > 1 ? "ent" : "") sur le Mac, envoi à son retour." : "")
            }
        }
    }

    /// Photos JPEG d'un dossier (sous-dossiers compris), comme le tri les voit. `toutCompter` : aussi celles des
    /// sous-dossiers de travail (_À valider, _Doublons…), mais jamais les « Restes – » d'un concours rangé.
    public static func nombreDePhotos(dans dossier: URL, toutCompter: Bool = false) -> Int {
        if !toutCompter { return lister(dossier).count }
        let fm = FileManager.default
        guard let e = fm.enumerator(at: dossier, includingPropertiesForKeys: nil,
                                    options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return 0 }
        var n = 0
        for case let url as URL in e {
            if url.lastPathComponent.hasPrefix(prefixeRestes) { e.skipDescendants(); continue }
            let ext = url.pathExtension.lowercased()
            if ext == "jpg" || ext == "jpeg" { n += 1 }
        }
        return n
    }

    /// Nouveau concours (HUGO 26/11) : arrête le tri ET oublie tout ce qui tient au concours en cours (journal
    /// fermé, galerie en ligne arrêtée, chrono, engagés terrain, synchro…), pour que ses fichiers puissent être
    /// rangés. Les photos déjà en traitement finissent d'abord. À appeler hors du fil principal (attend).
    public func fermerConcours() {
        file.sync {
            minuterie?.cancel()
            minuterie = nil
            config = nil
        }
        ouvriers.waitUntilAllOperationsAreFinished()
        detections.cancelAllOperations()
        detections.waitUntilAllOperationsAreFinished()
        let galerieEnLigne = file.sync { enLigne }
        galerieEnLigne?.arreter()
        envoiNAS.sync {}           // l'envoi en cours vers le NAS finit sa photo ; le reste attend dans la boîte
        file.sync {
            minuterieBoite?.cancel()
            minuterieBoite = nil
            boite = nil
            journal = nil
            historique = nil
            enLigne = nil
            galerie = nil
            suivi = nil
            chrono = nil
            reconnaissance = nil
            detecteurCode = nil
            regardsCode = [:]
            tailles = [:]
            enCours = []
            reessayerApres = [:]
            vuesEnAttente = [:]
            enAttenteChrono = [:]
            pisteDuBoitier = [:]
            derniereSerie = [:]
            cache00 = []
            cacheCourbe = ("", [])
            cacheCompte = [:]
            cacheBienArrivees = []
            nomsARenvoyer = [:]
            alertesVues = [:]
            prefixeBoitier = [:]
            demandeSynchro = nil
            dernierSynchro = nil
            boitiersSynchro = [:]
            pistesManuelles = [:]
            terrain = []
            remisesFaites = [:]
            etatRemises = EtatRemises()
            etatDetections = EtatDetections()
            forcerTampon = false
            pause = false
            message = ""
            alerteSauvegarde = ""
            alerteLightroom = ""
        }
        DispatchQueue.main.async {
            self.actif = false
            self.resume = ResumeMoteur()
        }
    }

    // MARK: - Un tour (chaque seconde)

    func tour() {
        guard let c = config, let j = journal else { return }
        let maintenant = Date()
        if maintenant.timeIntervalSince(dernierMenage) >= 60 { dernierMenage = maintenant; menageReception(c) }

        // Régulateur : Lightroom travaille-t-il ?
        charge = regulateur.chargeLightroom()
        let retard = vuesEnAttente.values.min().map { maintenant.timeIntervalSince($0) } ?? 0
        // Photos en attente depuis plus de 5 s (rafale) : on ouvre toutes les files d'un coup.
        ouvriers.maxConcurrentOperationCount = RegleRegulateur.ouvriers(chargeLightroom: charge, fileEnRetard: retard > 5,
                                                                        plafond: RegleRegulateur.plafond(reglage: c.ouvriersMax))

        // Nouvelles photos complètes dans le dossier de réception.
        let presentes = Moteur.lister(c.reception)
        let chemins = Set(presentes.map { $0.0.path })
        for k in vuesEnAttente.keys where !chemins.contains(k) && !enCours.contains(k) {
            vuesEnAttente[k] = nil      // photo retirée à la main du dossier de réception
            tailles[k] = nil
        }
        for k in enAttenteChrono.keys where !chemins.contains(k) && !enCours.contains(k) { enAttenteChrono[k] = nil }
        for (url, taille) in presentes {
            let chemin = url.path
            if pause { if vuesEnAttente[chemin] == nil && enAttenteChrono[chemin] == nil { vuesEnAttente[chemin] = maintenant }; continue }
            if enCours.contains(chemin) { continue }
            if let r = reessayerApres[chemin], r > maintenant { continue }
            if vuesEnAttente[chemin] == nil && enAttenteChrono[chemin] == nil { vuesEnAttente[chemin] = maintenant }
            // Prête quand sa taille n'a pas bougé depuis le tour précédent (le boîtier a fini de l'écrire).
            defer { tailles[chemin] = taille }
            // Un fichier vide (transfert raté) est mis « à renvoyer » au bout d'une minute : il ne bloque jamais la
            // file d'attente ni la clôture.
            let vide = taille == 0 && maintenant.timeIntervalSince(vuesEnAttente[chemin] ?? enAttenteChrono[chemin] ?? maintenant) > 60
            guard tailles[chemin] == taille, taille > 0 || vide else { continue }
            enCours.insert(chemin)
            ouvriers.addOperation { [weak self] in self?.traiter(url, config: c) }
        }

        // Chrono : les passages, seulement quand des photos en ont besoin (quelques Ko toutes les 8 s au plus).
        // Des iPhone suivent les pistes : passages demandés toutes les 8 s même sans photo.
        if let ch = chrono, !presentes.isEmpty || !enAttenteChrono.isEmpty || ch.ok == nil || direct
            || maintenant.timeIntervalSince(ch.vu ?? .distantPast) > 60 {
            ch.actualiserSiBesoin(depuis: maintenant.addingTimeInterval(-4 * 3600))
        }

        // Dossier tampon : faut-il envoyer le lot à Lightroom ?
        if !pause, let tampon = c.tampon { verifierTampon(tampon: tampon, config: c, journal: j, maintenant: maintenant) }

        // Dossier de travail de Lightroom : suppressions et codes changés (toutes les 15 s).
        if let s = suivi, maintenant.timeIntervalSince(dernierSuivi) >= 15 {
            dernierSuivi = maintenant
            s.examiner { [weak self] constat in self?.file.async { self?.appliquer(constat) } }
        }
        if maintenant.timeIntervalSince(derniereVerifLightroom) >= 60 {
            derniereVerifLightroom = maintenant
            verifierLightroom(config: c, journal: j, maintenant: maintenant)
        }

        if !pause { galerie?.peutEtre() }

        // Boîte d'envoi → NAS du stand (toutes les 2 s, à part : un NAS lent ou absent ne freine jamais le tri).
        if !pause { envoyerBoite(maintenant) }

        // Engagés terrain vus par le chrono (toutes les 10 s), galerie en ligne (liste complète toutes les minutes).
        if chrono != nil, maintenant.timeIntervalSince(dernierTerrain) >= 10 {
            dernierTerrain = maintenant
            detecterTerrain()
        }
        if let e = enLigne, let g = c.galerieEnLigne, maintenant.timeIntervalSince(dernierEnLigne) >= 60 {
            dernierEnLigne = maintenant
            e.synchroniser(photosEnLigne(journal: j, config: g))
        }
        detecterSiCalme(journal: j, config: c, maintenant: maintenant)
        if !pause { copierRemisesSiBesoin(journal: j, config: c, maintenant: maintenant) }
        publier(journal: j, maintenant: maintenant)
    }

    /// JPEG du dossier de réception (sous-dossiers compris, sauf « _À renvoyer »), avec leur taille.
    static func lister(_ dossier: URL) -> [(URL, UInt64)] {
        let fm = FileManager.default
        guard let e = fm.enumerator(at: dossier, includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey],
                                    options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var l: [(URL, UInt64)] = []
        for case let url as URL in e {
            if [dossierARenvoyer, dossierDoublons, dossierAValider, dossierPhotosCode, dossierSynchro].contains(url.lastPathComponent)
                || url.lastPathComponent.hasPrefix(prefixeRestes) {
                e.skipDescendants()
                continue
            }
            let ext = url.pathExtension.lowercased()
            guard ext == "jpg" || ext == "jpeg" else { continue }
            let taille = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            l.append((url, UInt64(taille)))
        }
        return l
    }
}

extension Moteur {
    /// Sous-dossiers de travail de la réception (« _À valider », « _Doublons », « _Photos de code »…) enlevés
    /// quand ils sont vides (HUGO 13/12/2026 : « une fois vide, on les enlève de partout »). Vu vide deux fois de
    /// suite (une minute d'écart) et aucune photo en cours : rien n'est en train d'y arriver. Ils sont recréés
    /// tout seuls à la prochaine photo qui en a besoin.
    func menageReception(_ c: ConfigMoteur) {
        guard enCours.isEmpty else { return }
        let fm = FileManager.default
        var vides: Set<String> = []
        for nom in [Moteur.dossierARenvoyer, Moteur.dossierDoublons, Moteur.dossierAValider, Moteur.dossierPhotosCode, Moteur.dossierSynchro] {
            let d = c.reception.appendingPathComponent(nom, isDirectory: true)
            guard let contenu = try? fm.contentsOfDirectory(atPath: d.path) else { continue }
            guard contenu.allSatisfy({ $0 == ".DS_Store" || $0.hasPrefix("._") }) else { continue }
            if videsVus.contains(d.path) {
                if (try? fm.removeItem(at: d)) != nil { JournalTechnique.partage.noter("Réception", "dossier vide enlevé : \(nom)") }
            } else {
                vides.insert(d.path)
            }
        }
        videsVus = vides
    }
}
