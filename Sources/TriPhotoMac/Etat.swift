import AppKit
import Combine
import Foundation
import TriPhotoCommun
import TriPhotoMoteur
import UniformTypeIdentifiers

/// Les écrans de l'app, dans l'ordre des onglets des maquettes.
enum Ecran: String, CaseIterable, Identifiable {
    case accueil = "Accueil"
    case aValider = "À valider"
    case revue = "Revue"
    case messages = "Messages"
    case memoire = "Mémoire"
    case commandes = "Commandes"
    case boiteNoire = "Boîte noire"
    case auBureau = "Au bureau"
    case reglages = "Réglages"
    var id: String { rawValue }
}

/// État général de l'app : écran affiché, panneaux, réglages du concours, fichier FFE chargé.
@MainActor
final class Etat: ObservableObject {
    @Published var ecran: Ecran = .reglages
    @Published var panneauGauche = true
    @Published var panneauDroit = true
    /// Largeur de la fenêtre (passe de responsivité, HUGO 30/11/2026) : fenêtre étroite → le panneau de droite se
    /// replie tout seul (puis celui de gauche si c'est vraiment étroit) et revient quand on élargit. Le choix fait au
    /// menu n'est pas changé ; afficher un panneau replié au menu le montre quand même.
    @Published var largeurFenetre: CGFloat = 1280
    @Published private var forceGauche = false
    @Published private var forceDroit = false
    static let largeurPourDroit: CGFloat = 1180
    static let largeurPourGauche: CGFloat = 860
    var voirGauche: Bool { panneauGauche && (largeurFenetre >= Etat.largeurPourGauche || forceGauche) }
    var voirDroit: Bool { panneauDroit && (largeurFenetre >= Etat.largeurPourDroit || forceDroit) }
    @Published var pleinEcran = false
    /// Photo où en était la Revue, pour y revenir après un tour dans un autre onglet (pas publié : rien à redessiner).
    var revuePhotoId: Int64?            // Revue : la photo seule sur fond noir (touche P)
    @Published var montrerEntrainement = false

    @Published var reglages: ReglagesConcours {
        didSet {
            guard reglages != oldValue else { return }
            Stockage.ecrire(reglages, nom: "reglages.json")
            if reglages.dossierServeurLocal != oldValue.dossierServeurLocal {
                CacheVignettes.prefixesNAS = [reglages.dossierServeurLocal]
                verifierNAS()
            }
            if Etat.reglagesGalerie(reglages) != Etat.reglagesGalerie(oldValue) { galerieEnLigneChangee() }
            if reglages.accesDistance != oldValue.accesDistance || reglages.portAccesDistance != oldValue.portAccesDistance {
                reglerAccesDistance()
            }
            if reglages.dossierListings != oldValue.dossierListings {
                if retourListings { retourListings = false } else { changerDossierListings(depuis: oldValue) }
            }
            if reglages.dossierListings != oldValue.dossierListings {
                boiteNoire.changerRacine(Etat.dossierBoiteNoire(reglages))
                reglerBoiteNoire()
            }
            if reglages.adresseAdminStand != oldValue.adresseAdminStand || reglages.identifiantAdminStand != oldValue.identifiantAdminStand {
                boiteNoire.suivreAdmin(self)
            }
            if reglages.dossierMemoire != oldValue.dossierMemoire {
                if retourMemoire { retourMemoire = false } else { changerDossierMemoire(depuis: oldValue) }
            }
        }
    }
    @Published private(set) var concours: Concours?
    @Published var erreurFFE: String?
    /// Les fichiers du concours tels que lus (pour l'écran Réglages › Concours).
    @Published var fichiersConcours: [FichierConcoursInfo] = []

    let raccourcis = Raccourcis()
    let moteur = Moteur()
    @Published var erreurDemarrage: String?
    /// Réglages avec lesquels le tri tourne (HUGO 06/12/2026) : s'ils diffèrent des réglages affichés, le bouton
    /// « Appliquer les modifications » apparaît. nil : tri arrêté.
    @Published var reglagesEnCours: ReglagesConcours?
    var modificationsEnAttente: Bool { moteur.actif && reglagesEnCours != nil && reglagesEnCours != reglages }
    let entrainement: Entrainement
    /// Une capture Horse & Comp par chrono Horse & Comp des réglages (page cachée, texte seulement).
    private(set) var captures: [String: CaptureHorseComp] = [:]
    /// Chrono Horse & Comp dont l'écran de capture est ouvert.
    @Published var captureChoisie = ""
    @Published var montrerCapture = false
    @Published var montrerSynchro = false
    /// Mot de passe de la galerie du stand : dans le trousseau du Mac, jamais dans reglages.json.
    @Published var motDePasseGalerie: String = Trousseau.lire("galerie-stand") {
        didSet { Trousseau.ecrire("galerie-stand", motDePasseGalerie) }
    }
    /// Mot de passe de la galerie en ligne (FTP / SFTP) : dans le trousseau du Mac.
    @Published var motDePasseGalerieEnLigne: String = Trousseau.lire("galerie-en-ligne") {
        didSet { Trousseau.ecrire("galerie-en-ligne", motDePasseGalerieEnLigne); galerieEnLigneChangee() }
    }
    /// Jeton du poste « Groom Pix » sur le serveur de vente du stand : dans le trousseau du Mac.
    @Published var jetonServeurVente: String = Trousseau.lire("serveur-vente") {
        didSet { Trousseau.ecrire("serveur-vente", jetonServeurVente) }
    }
    /// Envoi des packs au serveur de vente et lecture des paiements (Zettle, espèces), toutes les 30 s.
    let suiviVente = SuiviServeurVente()
    /// Mot de passe du compte « groompix » de l'admin du stand (boîte noire) : dans le trousseau du Mac, tapé par HUGO.
    @Published var motDePasseAdminStand: String = Trousseau.lire("admin-stand") {
        didSet { Trousseau.ecrire("admin-stand", motDePasseAdminStand) }
    }
    /// Boîte noire (HUGO 02/12/2026) : tout ce que le stand vit, gardé dans iCloud, avec stats et fiches cavaliers.
    let boiteNoire: BoiteNoire
    var minuterieBoiteNoire: Timer?
    /// Liaisons OK / pas OK (HUGO 02/12/2026), écran « Liaisons » de la boîte noire.
    let liaisons = SuiviLiaisons()
    /// Commandes de l'admin du stand sur l'iPad Comptoir (HUGO 03/12/2026).
    let comptoirAdmin = ComptoirAdmin()
    @Published var montrerTerrain = false
    @Published var cloture: GenreCloture?
    /// Fenêtre « Commencer un nouveau concours » / « Rouvrir un concours rangé » (HUGO 26/11).
    @Published var nouveauConcours: DemandeNouveauConcours?
    /// Concours rangés sur ce Mac (pas finis ou finis), à rouvrir.
    @Published var concoursRanges: [ConcoursRange] = []
    /// Engagés terrain quand le tri ne tourne pas (sinon : ceux du moteur, qui ajoute aussi ceux du chrono).
    @Published var terrainHorsTri: [EngageTerrain] = []
    @Published var messageAttribution = ""
    let serveur = ServeurPiste()
    /// Photo test du « Démarrer la journée » (retours du 29/11).
    let test = EtatTest()
    private var suiviTest: AnyCancellable?
    @Published var messageMemoire = ""
    /// Listings des concours et commandes de pack photo (dossier iCloud partagé entre les Mac).
    let archives: Archives
    /// Onglet « Au bureau » : archives des années passées, index, recherche, copies sur le Bureau.
    let bureau = EtatBureau()
    /// Ancien dossier de la mémoire, s'il y reste des vignettes pas encore téléchargées d'iCloud.
    @Published var ancienDossierMemoire: URL?
    /// Retour à l'ancien dossier de la mémoire après un choix refusé (rien à déplacer).
    var retourMemoire = false
    var retourListings = false
    /// La mémoire partagée (dossier iCloud des stands).
    @Published var memoire: Memoire
    let acces = AccesDistance()
    /// Loupedeck CT : pont local (ce Mac seulement) et ordres passés aux écrans Revue / À valider.
    let loupedeck = PontLoupedeck()
    let ordresLoupedeck = PassthroughSubject<OrdreLoupedeck, Never>()
    /// Tenus à jour par la Revue et « À valider » (pas @Published : rien à redessiner).
    var infoRevueLoupedeck: EtatLoupedeck.Revue?
    var infoSerieLoupedeck: EtatLoupedeck.Serie?
    var photoLoupedeck: Int64?
    @Published var etatAccesDistance = ""
    /// « Voir les photos de ce moment » (incident d'un iPhone) : la revue montre les photos autour de cette heure.
    @Published var momentRevue: (heure: Date, titre: String)?
    /// Code à chercher dans la Revue (accueil → clic sur un couple).
    @Published var rechercheRevue: String?
    /// Aide des raccourcis clavier (touche ?) et historique complet des codes (retours du 29/11).
    @Published var aideRaccourcis = false
    @Published var montrerHistoriqueCodes = false
    /// « Revoir » une série validée : la revue montre seulement ces photos (ids), pour les trier.
    @Published var photosRevue: (ids: [Int64], titre: String)?
    /// Les dernières séries validées ou refusées dans « À valider » (les plus récentes d'abord), pour les revoir.
    @Published var seriesValidees: [(ids: [Int64], titre: String, heure: Date)] = []
    /// L'état en cours (pour les clics sur les notifications du Mac).
    static weak var courant: Etat?

    /// Rafraîchissement de la galerie du stand (serveur local). nil : pas d'adresse.
    func configGalerieStand() -> ConfigGalerie? {
        let r = reglages
        guard !r.urlGalerieStand.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return ConfigGalerie(adresse: r.urlGalerieStand, identifiant: r.identifiantGalerieStand,
                             motDePasse: motDePasseGalerie,
                             // 0 = « en direct » (HUGO 26/11) : toutes les 30 s pendant une rafale, 10 s après la dernière photo
                             minutes: r.minutesGalerieStand == 0 ? 0.5 : Double(r.minutesGalerieStand),
                             calmeSecondes: r.minutesGalerieStand == 0 ? 10 : 30,
                             empreinte: r.empreinteGalerieStand,
                             sauverEmpreinte: { emp in
                                 Task { @MainActor in Etat.courant?.reglages.empreinteGalerieStand = emp }
                             })
    }

    /// NAS du stand branché ? Vérifié en arrière-plan toutes les 10 s (performances, HUGO 30/11/2026) : l'écran ne
    /// touche jamais au NAS lui-même (un NAS lent ou en veille figeait l'app). nil : pas réglé ou pas encore vérifié.
    @Published private(set) var nasPresent: Bool?
    private var minuterieNAS: Timer?
    private static let fileNAS = DispatchQueue(label: "groompix.nas", qos: .utility)

    private func surveillerNAS() {
        minuterieNAS?.invalidate()
        minuterieNAS = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.verifierNAS() }
        }
        verifierNAS()
    }

    /// Vérifications ratées d'affilée (HUGO 13/12/2026 : « on perd un dossier sur le serveur local alors qu'il est
    /// bien présent ») : un partage SMB peut ne pas répondre une seconde (veille, reconnexion, Wi-Fi). Le NAS n'est
    /// déclaré absent qu'après 3 vérifications ratées de suite (≈ 30 s) ; il revient dès la première réussie.
    private var echecsNAS = 0
    private var verificationNASEnCours = false

    func verifierNAS() {
        let chemin = reglages.dossierServeurLocal
        guard !chemin.isEmpty else { nasPresent = nil; echecsNAS = 0; return }
        // un NAS qui ne répond plus peut bloquer la vérification : jamais deux à la fois
        guard !verificationNASEnCours else { return }
        verificationNASEnCours = true
        Etat.fileNAS.async {
            let oui = BoiteEnvoi.present(chemin)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.verificationNASEnCours = false
                guard self.reglages.dossierServeurLocal == chemin else { return }
                if oui {
                    if self.echecsNAS >= 3 { JournalTechnique.partage.noter("NAS", "de retour") }
                    self.echecsNAS = 0
                } else {
                    self.echecsNAS += 1
                    if self.echecsNAS == 1 { JournalTechnique.partage.noter("NAS", "pas de réponse (1 fois, on revérifie)") }
                    if self.echecsNAS < 3, self.nasPresent != nil { return }
                }
                if self.nasPresent != oui { self.nasPresent = oui }
            }
        }
    }

    init() {
        JournalTechnique.partage.regler(dossier: Stockage.dossier)
        JournalTechnique.partage.noter("App", "Groom Pix \(VersionApp.texte) ouverte")
        let r = Stockage.lire(ReglagesConcours.self, nom: "reglages.json") ?? ReglagesConcours()
        reglages = r
        memoire = Memoire(dossier: Etat.dossierMemoire(r))
        archives = Archives(dossier: Etat.dossierListings(r))
        boiteNoire = BoiteNoire(racine: Etat.dossierBoiteNoire(r))
        concours = Stockage.lire(Concours.self, nom: "concours.json")
        fichiersConcours = r.fichiersFFE.enumerated().compactMap { i, ch in
            (try? Etat.lireFichierConcours(URL(fileURLWithPath: ch)))
                .map { FichierConcoursInfo(chemin: ch, concours: $0, decalage: ReunionConcours.decalage(place: i)) }
        }
        concoursRanges = ConcoursRange.tous()
        entrainement = Entrainement()
        if !reglages.dossierReception.isEmpty {
            entrainement.dossierCible = URL(fileURLWithPath: reglages.dossierReception)
        }
        let m = moteur
        bureau.concoursEnCours = { m.actif }
        serveur.resume = { m.resume }
        serveur.reglages = { [weak self] in self?.reglages ?? ReglagesConcours() }
        serveur.nasPresent = { [weak self] in self?.nasPresent }
        CacheVignettes.prefixesNAS = [r.dossierServeurLocal]
        DispatchQueue.main.async { [weak self] in self?.surveillerNAS() }
        serveur.concours = { [weak self] in self?.concours }
        serveur.surMessages = { [weak self] in self?.ecran == .messages }
        serveur.alerteVue = { m.alerteVue(boitier: $0) }
        serveur.chercherClients = { [weak self] t in self?.chercherClients(t) ?? [] }
        serveur.commandesDuConcours = { [weak self] in
            guard let self else { return [] }
            self.archives.relire(forcer: false)          // les commandes prises sur les autres Mac (toutes les 20 s)
            return self.archives.commandes(concours: self.idConcours)
        }
        serveur.commandesAEncaisser = { [weak self] in
            guard let self else { return [] }
            self.archives.relire(forcer: false)
            let depuis = Date().addingTimeInterval(-7 * 24 * 3600)
            return self.archives.commandes.filter { $0.creeeLe >= depuis }
        }
        serveur.ventesDuConcours = { [weak self] in
            guard let self else { return [] }
            let id = self.idConcours
            return self.ventesNoires.filter { $0.concours == id }
        }
        serveur.objectifDuConcours = { [weak self] in
            guard let self else { return 0 }
            return self.boiteNoire.objectifs[self.idConcours] ?? 0
        }
        serveur.enregistrerCommande = { [weak self] k in self?.archives.enregistrer(k) }   // garde l'état du serveur de vente
        serveur.serveurVente = { [weak self] in (self?.reglages.adresseServeurVente ?? "", self?.jetonServeurVente ?? "") }
        serveur.paiementComptoir = { [weak self] id, p in self.map { $0.paiementComptoir(id, p) } ?? false }
        serveur.adminAEncaisser = { [weak self] in self?.comptoirAdmin.packs ?? [] }
        serveur.attenteAdmin = { [weak self] in self?.comptoirAdmin.file.count ?? 0 }
        serveur.paiementAdmin = { [weak self] numero, p, montant, note in
            self?.comptoirAdmin.ajouter(numero: numero, paiement: p, montant: montant, note: note) ?? false
        }
        serveur.suivreEnDirect = { m.suivreEnDirect($0) }
        Etat.courant = self
        suiviVente.demarrer()
        archives.remorqueParDefaut = { Etat.courant?.nomRemorque ?? "" }
        archives.surCommande = { k, supprimee in SuiviHMPro.partage.commande(k, supprimee: supprimee) }
        SuiviHMPro.partage.demarrer()
        demarrerBoiteNoire()
        liaisons.demarrer()
        comptoirAdmin.demarrer(self)
        StandsUniFi.partages.demarrer()        // l'UDM de la remorque où le Mac est branché
        Notifieur.partage.surveiller(m) { [weak self] in self?.reglages.silenceBoitierMinutes ?? 5 }
        serveur.demarrer()
        terrainHorsTri = fichierTerrain.map { Moteur.engagesTerrain(fichier: $0) } ?? []
        acces.moteur = m
        acces.surEtat = { t in Task { @MainActor in Etat.courant?.etatAccesDistance = t } }
        acces.code = { [weak self] in self?.reglages.codeAccesDistance ?? "" }
        acces.etat = { [weak self] in self?.etatDistance() }
        reglerAccesDistance()
        brancherLoupedeck()
        // la photo test change : les écrans qui l'affichent (fenêtre, bandeau de l'accueil) suivent
        suiviTest = test.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    /// Pistes vues aujourd'hui dans un chrono, telles qu'il les nomme (pour relier les pistes des réglages aux siennes).
    func sourcesChrono(_ c: ReglagesConcours.ChronoConcours?, plus: String) -> [String] {
        var l = Set<String>()
        if let c, let e = moteur.resume.chrono?.liens.first(where: { $0.id == c.id.uuidString }) {
            l.formUnion(e.sources)
        } else if c == nil {
            l.formUnion(moteur.resume.suivis.keys.map(ConfigLienChrono.brut))
        }
        if !plus.isEmpty { l.insert(plus) }
        return l.sorted()
    }

    /// La capture Horse & Comp d'un chrono (créée à la première demande).
    func capture(pour id: String) -> CaptureHorseComp {
        if let c = captures[id] { return c }
        let c = CaptureHorseComp(id: id)
        c.zones = { [weak self] in self?.reglages.chrono(id: id)?.zones ?? [:] }
        c.concours = { [weak self] in self?.concours }
        c.epreuveForcee = { [weak self] in self?.reglages.chrono(id: id)?.epreuveForcee ?? "" }
        captures[id] = c
        return c
    }

    /// Les chronos en quelques mots (sous-titre, clôture, accès à distance).
    var texteChronos: String {
        let prets = reglages.chronos.filter(\.pret)
        if prets.isEmpty { return reglages.fichierPassagesEntrainement.isEmpty ? "Sans chrono" : "Entraînement" }
        if prets.count == 1 { return prets[0].genre == .horseComp ? "Capture Horse & Comp" : "HM Timing" }
        return "\(prets.count) chronos"
    }

    /// Ouvre la synchro des boîtiers (photo du QR) avec ces choix pour le prochain boîtier.
    func demanderSynchro(nom: String, piste: String, photographe: String) {
        let source = ServeurPiste.source(pour: piste, reglages: reglages, sources: Array(moteur.resume.suivis.keys)) ?? ""
        moteur.ouvrirSynchro(DemandeSynchro(nom: nom, piste: piste, source: source, photographe: photographe))
    }

    /// Ouvre la revue sur les photos prises autour d'une heure (incident).
    func voirMoment(_ heure: Date, titre: String) {
        photosRevue = nil
        momentRevue = (heure, titre)
        ecran = .revue
    }

    /// Ouvre la revue sur un code (clic sur un bâton de l'accueil) : la recherche de la Revue reçoit le code.
    func voirCode(_ code: String) {
        momentRevue = nil
        photosRevue = nil
        rechercheRevue = code
        ecran = .revue
    }

    /// Ouvre la revue sur ces photos seulement (série validée).
    func voirPhotos(_ ids: [Int64], titre: String) {
        momentRevue = nil
        photosRevue = (ids, titre)
        ecran = .revue
    }

    /// Note une série validée pour pouvoir la revoir ensuite (20 dernières).
    func noterSerieValidee(_ ids: [Int64], titre: String) {
        guard !ids.isEmpty else { return }
        seriesValidees.insert((ids, titre, Date()), at: 0)
        if seriesValidees.count > 20 { seriesValidees.removeLast(seriesValidees.count - 20) }
    }

    // MARK: - Panneaux

    func basculerTousLesPanneaux() {
        let afficher = !(voirGauche || voirDroit)
        panneauGauche = afficher
        panneauDroit = afficher
        forceGauche = afficher
        forceDroit = afficher
    }

    /// Les deux panneaux visibles, même dans une fenêtre étroite (visite guidée).
    func montrerPanneaux() { panneauGauche = true; panneauDroit = true; forceGauche = true; forceDroit = true }

    func basculerGauche() {
        if panneauGauche && !voirGauche { forceGauche = true } else { panneauGauche.toggle(); forceGauche = panneauGauche }
    }

    func basculerDroit() {
        if panneauDroit && !voirDroit { forceDroit = true } else { panneauDroit.toggle(); forceDroit = panneauDroit }
    }

    /// La fenêtre change de taille : un panneau montré « de force » se replie de nouveau quand on rétrécit encore.
    func changerLargeur(_ l: CGFloat) {
        let avant = largeurFenetre
        largeurFenetre = l
        if l < avant {
            if l < Etat.largeurPourDroit { forceDroit = false }
            if l < Etat.largeurPourGauche { forceGauche = false }
        }
    }

    // MARK: - Fichier FFE

    /// Ouvre le sélecteur de fichier puis ajoute le ou les fichiers choisis (XML FFE ou Excel fait à la main).
    /// Plusieurs concours le même jour (Hunter + Club, Club + Amateur…) : un fichier par concours.
    func choisirFichierFFE() {
        let p = NSOpenPanel()
        p.title = "Fichiers du concours"
        p.message = "Choisis le fichier du SIF (conc….xml), de FFE Compet, ou ton Excel (.xlsx). Plusieurs concours le même jour : un fichier par concours."
        p.allowedContentTypes = [.xml, .commaSeparatedText] + ["xlsx", "xls"].compactMap { UTType(filenameExtension: $0) }
        p.allowsMultipleSelection = true
        if p.runModal() == .OK { ajouterFichiersFFE(p.urls) }
    }

    /// Lit un fichier du concours : XML (SIF ou FFE Compet) ou Excel.
    static func lireFichierConcours(_ url: URL) throws -> Concours {
        LecteurExcel.estExcel(url) ? try LecteurExcel.lire(fichier: url) : try LecteurFFE.lire(fichier: url)
    }

    /// Ajoute des fichiers à ceux du concours. Un Amateur passe en premier (il garde ses numéros, HUGO 02/12/2026),
    /// sauf si le tri a déjà commencé : les numéros déjà donnés ne bougent plus.
    func ajouterFichiersFFE(_ urls: [URL]) {
        var liste = reglages.fichiersFFE
        for u in urls where !liste.contains(u.path) {
            do {
                let c = try Etat.lireFichierConcours(u)
                if ReunionConcours.estAmateur(c), !moteur.actif,
                   let premier = liste.first, let cp = try? Etat.lireFichierConcours(URL(fileURLWithPath: premier)),
                   !ReunionConcours.estAmateur(cp) {
                    liste.insert(u.path, at: 0)
                } else {
                    liste.append(u.path)
                }
            } catch {
                erreurFFE = "\(u.lastPathComponent) : \(error.localizedDescription)"
                return
            }
        }
        appliquerFichiersFFE(liste)
    }

    /// Ancien nom : un seul fichier, qui REMPLACE les autres (concours rouvert, entraînement…).
    func chargerFFE(_ url: URL) { appliquerFichiersFFE([url.path]) }

    /// Relit les fichiers dans cet ordre et réunit leurs épreuves (1er tel quel, 2e +100, 3e +200…).
    func appliquerFichiersFFE(_ chemins: [String]) {
        var lus: [Concours] = []
        var infos: [FichierConcoursInfo] = []
        for (i, ch) in chemins.enumerated() {
            let u = URL(fileURLWithPath: ch)
            do {
                let c = try Etat.lireFichierConcours(u)
                lus.append(c)
                infos.append(FichierConcoursInfo(chemin: ch, concours: c, decalage: ReunionConcours.decalage(place: i)))
            } catch {
                erreurFFE = "\(u.lastPathComponent) : \(error.localizedDescription)"
                return
            }
        }
        reglages.fichiersFFE = chemins
        fichiersConcours = infos
        erreurFFE = nil
        guard let c = ReunionConcours.reunir(lus) else {
            concours = nil
            try? FileManager.default.removeItem(at: Stockage.dossier.appendingPathComponent("concours.json"))
            return
        }
        concours = c
        if reglages.nomConcours.isEmpty { reglages.nomConcours = c.nom.capitalized }
        Stockage.ecrire(c, nom: "concours.json")
        garderListing()
    }

    func retirerFichierFFE(_ chemin: String) {
        appliquerFichiersFFE(reglages.fichiersFFE.filter { $0 != chemin })
    }

    /// Ce fichier garde ses numéros (passe en premier). Les autres sont renumérotés.
    func mettreEnPremier(_ chemin: String) {
        var l = reglages.fichiersFFE.filter { $0 != chemin }
        l.insert(chemin, at: 0)
        appliquerFichiersFFE(l)
    }

    /// Concours rangé (plus de fichier FFE) ou rouvert (son fichier FFE lu relu).
    func remplacerConcours(_ c: Concours?) {
        concours = c
        fichiersConcours = reglages.fichiersFFE.enumerated().compactMap { i, ch in
            (try? Etat.lireFichierConcours(URL(fileURLWithPath: ch)))
                .map { FichierConcoursInfo(chemin: ch, concours: $0, decalage: ReunionConcours.decalage(place: i)) }
        }
    }

    /// Relit les mêmes fichiers (après une mise à jour du SIF par exemple).
    func rechargerFFE() {
        guard !reglages.fichiersFFE.isEmpty else { return choisirFichierFFE() }
        appliquerFichiersFFE(reglages.fichiersFFE)
    }

    // MARK: - Modèles de concours

    func enregistrerModele(nom: String) {
        let n = NomDossier.nettoyer(nom)
        guard !n.isEmpty else { return }
        var modele = reglages
        modele.cheminFFE = ""          // le fichier FFE change à chaque concours
        modele.nomConcours = ""
        Stockage.ecrire(modele, vers: Stockage.dossierModeles.appendingPathComponent(n + ".json"))
    }

    func chargerModele(nom: String) {
        let url = Stockage.dossierModeles.appendingPathComponent(nom + ".json")
        guard let data = try? Data(contentsOf: url),
              var m = try? JSONDecoder().decode(ReglagesConcours.self, from: data) else { return }
        m.cheminFFE = reglages.cheminFFE
        m.nomConcours = reglages.nomConcours
        reglages = m
    }

    // MARK: - Journée (moteur photos)

    /// Démarre le tri : vérifie les dossiers, lit le .cube, puis lance le moteur et ouvre l'accueil.
    /// « Appliquer les modifications » (HUGO 06/12/2026) : le tri repart tout de suite avec les nouveaux réglages
    /// (pistes, chronos, dossiers…), sans repasser par l'accueil ni la photo test. La pause est gardée.
    func appliquerModifications() {
        let enPause = moteur.resume.pauseDepuis != nil
        demarrerJournee(appliquer: true)
        if enPause, moteur.actif { moteur.mettreEnPause(true) }
    }

    func demarrerJournee(appliquer: Bool = false) {
        let r = reglages
        func dossier(_ chemin: String, _ nom: String) throws -> URL {
            var estDossier: ObjCBool = false
            guard !chemin.isEmpty, FileManager.default.fileExists(atPath: chemin, isDirectory: &estDossier),
                  estDossier.boolValue else {
                throw NSError(domain: "TriPhoto", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(nom) : dossier introuvable."])
            }
            return URL(fileURLWithPath: chemin, isDirectory: true)
        }
        do {
            let reception = try dossier(r.dossierReception, "Dossier de réception")
            let importLR = try dossier(r.dossierImportLightroom, "Import Lightroom")
            let serveur = try dossier(r.dossierServeurLocal, "Serveur local")
            var tampon: URL?
            if r.tamponActif { tampon = try dossier(r.dossierTampon, "Dossier tampon") }
            if Set([reception, importLR, serveur].map(\.standardizedFileURL)).count < 3 {
                throw NSError(domain: "TriPhoto", code: 2, userInfo: [NSLocalizedDescriptionKey:
                    "La réception, l'import Lightroom et le serveur local doivent être trois dossiers différents."])
            }
            if let t = tampon?.standardizedFileURL, [reception, importLR, serveur].map(\.standardizedFileURL).contains(t) {
                throw NSError(domain: "TriPhoto", code: 2, userInfo: [NSLocalizedDescriptionKey:
                    "Le dossier tampon doit être un dossier à part (ni la réception, ni l'import Lightroom, ni le serveur local)."])
            }
            var cube: FichierCube?
            if !r.cubeServeur.isEmpty { cube = try FichierCube(fichier: URL(fileURLWithPath: r.cubeServeur)) }
            // Les chronos : chaque HM Timing réglé, chaque Horse & Comp ; le mode entraînement remplace les HM Timing.
            var liens: [ConfigLienChrono] = []
            if !r.fichierPassagesEntrainement.isEmpty {
                liens.append(ConfigLienChrono(id: "entrainement", nom: "Entraînement",
                                              fichierPassages: URL(fileURLWithPath: r.fichierPassagesEntrainement)))
            } else {
                liens += r.chronos.filter { $0.genre == .hmTiming && $0.pret && $0.actif }.map(r.lien)
            }
            let horseComp = r.chronos.filter { $0.genre == .horseComp && $0.pret && $0.actif }
            liens += horseComp.map(r.lien)
            let chrono: ConfigChrono? = liens.isEmpty ? nil
                : ConfigChrono(liens: liens, apresArrivee: Double(r.finDeTourSecondes), latence: Double(r.latenceSecondes),
                               attenteMaxMinutes: Double(r.attenteChronoMinutes))
            moteur.reglerCorrection(r.corrigerAvecChrono)
            try moteur.demarrer(ConfigMoteur(reception: reception, importLightroom: importLR, tampon: tampon,
                                             serveur: serveur, cote: r.coteServeur, qualite: r.qualiteServeur,
                                             cube: cube, concours: concours, tailleLot: r.tailleLot,
                                             silenceMinutes: r.silenceBoitierMinutes,
                                             retarderSiOccupe: r.retarderSiLightroomOccupe,
                                             journal: Stockage.dossier.appendingPathComponent("journal.sqlite"),
                                             travailLightroom: r.dossierTravailLightroom.isEmpty ? nil
                                                 : URL(fileURLWithPath: r.dossierTravailLightroom, isDirectory: true),
                                             chrono: chrono, attente00Minutes: Double(r.attente00Minutes),
                                             galerie: configGalerieStand(),
                                             galerieEnLigne: configGalerieEnLigne(),
                                             fichierTerrain: fichierTerrain,
                                             memoire: r.detectionsActives ? memoire : nil,
                                             remises: configRemises(),
                                             sauvegarde: r.sauvegardeActive && !r.dossierSauvegarde.isEmpty
                                                 ? URL(fileURLWithPath: r.dossierSauvegarde, isDirectory: true) : nil,
                                             rushAuto: r.rushAutoPhotos, ouvriersMax: r.photosEnMemeTemps))
            if !fichierDebutExiste { creerFichierDebut(silencieux: true) } else { ecrireListingTexte() }
            garderListing()
            let m = moteur
            for c in horseComp {
                let id = c.id.uuidString
                let cap = capture(pour: id)
                cap.envoyer = { p, e in m.passagesExternes(lien: id, p, erreur: e) }
                if !cap.ouverte { cap.ouvrir(c.urlIncrustation) }
                m.passagesExternes(lien: id, cap.passages)
            }
            // captures de chronos retirés des réglages : fermées
            for (id, cap) in captures where !horseComp.contains(where: { $0.id.uuidString == id }) && cap.ouverte { cap.fermer() }
            erreurDemarrage = nil
            reglagesEnCours = r
            if appliquer { return }
            ecran = .accueil
            if r.testAuDemarrage { test.lancer(self) }
        } catch {
            erreurDemarrage = error.localizedDescription
        }
    }

    func arreterJournee() { moteur.arreter(); reglagesEnCours = nil }

    // MARK: - Prêt à démarrer ?

    struct Verification: Identifiable {
        let id: String
        let ok: Bool
        let detail: String
    }

    var verifications: [Verification] {
        let fm = FileManager.default
        func dossierOK(_ chemin: String) -> Bool {
            var estDossier: ObjCBool = false
            return !chemin.isEmpty && fm.fileExists(atPath: chemin, isDirectory: &estDossier) && estDossier.boolValue
        }
        var v: [Verification] = []
        if let c = concours {
            v.append(.init(id: "Fichier FFE", ok: true,
                           detail: "\(c.format.rawValue) · \(c.epreuves.count) épreuves · \(c.nombreEngages) engagés"))
        } else {
            v.append(.init(id: "Fichier FFE", ok: false, detail: "À charger"))
        }
        let dossiers: [(String, String)] = [
            ("Dossier de réception", reglages.dossierReception),
            ("Import Lightroom", reglages.dossierImportLightroom),
            ("Travail Lightroom", reglages.dossierTravailLightroom),
            ("Serveur local", reglages.dossierServeurLocal),
        ]
        for (nom, chemin) in dossiers {
            let ok = dossierOK(chemin)
            v.append(.init(id: nom, ok: ok, detail: ok ? "Trouvé" : (chemin.isEmpty ? "À choisir" : "Introuvable (disque ou serveur absent ?)")))
        }
        if reglages.tamponActif {
            let ok = dossierOK(reglages.dossierTampon)
            v.append(.init(id: "Dossier tampon", ok: ok, detail: ok ? "Trouvé" : "À choisir"))
        }
        let cubeOK = !reglages.cubeServeur.isEmpty && fm.isReadableFile(atPath: reglages.cubeServeur)
        v.append(.init(id: "Fichier .cube", ok: cubeOK, detail: cubeOK ? (reglages.cubeServeur as NSString).lastPathComponent : "À choisir"))
        if reglages.chronos.isEmpty {
            v.append(.init(id: "Chronométrage", ok: false, detail: "Aucun chrono : les codes du photographe sont gardés"))
        }
        for c in reglages.chronos {
            let id = reglages.chronos.count > 1 ? "Chrono « \(c.nom) »" : "Chronométrage"
            switch c.genre {
            case .hmTiming:
                let entrainement = !reglages.fichierPassagesEntrainement.isEmpty
                let ok = c.pret || entrainement
                v.append(.init(id: id, ok: ok, detail: ok ? "HM Timing · \(entrainement ? "fichier d'entraînement" : c.adresse)"
                                                  : "Adresse de HM Timing à régler (sinon : codes du photographe gardés)"))
            case .horseComp:
                let ok = c.pret && c.zones["dossard"] != nil
                v.append(.init(id: id, ok: ok, detail: ok ? "Capture Horse & Comp · zones réglées"
                                                  : "Capture Horse & Comp : adresse et zones à régler"))
            }
        }
        return v
    }
}

/// Un fichier du concours, pour l'écran : son concours d'origine et son décalage (+0, +100, +200…).
struct FichierConcoursInfo: Identifiable, Hashable {
    var chemin: String
    var concours: Concours
    var decalage: Int
    var id: String { chemin }
    var nomFichier: String { (chemin as NSString).lastPathComponent }

    /// « numéros 1 à 6 » ou « numéros 1 à 6 → 101 à 106 ».
    var numeros: String {
        let n = concours.epreuves.map(\.numero)
        guard let a = n.first, let b = n.last else { return "aucune épreuve" }
        let txt = a == b ? "n° \(a)" : "n° \(a) à \(b)"
        guard decalage > 0 else { return txt + " (gardés)" }
        let da = ReunionConcours.decaler(a, de: decalage), db = ReunionConcours.decaler(b, de: decalage)
        return txt + " → " + (da == db ? da : "\(da) à \(db)")
    }

    var dates: String {
        let ds = Array(Set(concours.epreuves.map(\.date).filter { !$0.isEmpty })).sorted()
        return ds.map(FichierEngages.dateFR).joined(separator: ", ")
    }
}
