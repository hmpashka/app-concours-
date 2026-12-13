import AppKit
import Foundation
import Network
import TriPhotoCommun
import TriPhotoMoteur
import UserNotifications

/// Le lien avec les iPhone de l'app Piste : le Mac s'annonce sur le wifi (Bonjour « _triphoto._tcp »), les iPhone le
/// trouvent tout seuls. Toutes les 2 s, chaque iPhone reçoit l'écran Direct de sa piste, seulement s'il a changé.
/// Messages et incidents sont gardés sur le Mac (un fichier par jour).
@MainActor
final class ServeurPiste: ObservableObject {
    struct Connecte: Identifiable {
        let id: UUID
        var nom = ""
        var piste = ""
        var appareil = ""
        var depuis = Date()
        let canal: Canal<DepuisPiste, VersPiste>
        var dernierAccueil: AccueilPiste?
        var dernierDirect: DirectPiste?
        var derniersMessages: [MessagePiste]?
        var dernieresCommandes: [Commande]?
        /// Mode « Stand » (HUGO 30/11/2026) : reçoit le récap au lieu de l'écran Direct d'une piste.
        var stand = false
        var dernierStand: StandPiste?
        /// Appli Comptoir (02/12/2026) : reçoit seulement le thème et le serveur de vente.
        var comptoir = false
        var dernierServeurVente: [String]?
        var derniersPacks: [PackAEncaisser]?
        var dernierTableau: TableauComptoir?
        var derniereAttenteAdmin: Int?
        /// Version du langage annoncée par l'iPhone (0 : pas encore dite).
        var version = 0
        /// Phrase à montrer si cet iPhone et ce Mac n'ont pas la même version (nil : tout va bien).
        var avertissement: String? { version == 0 ? nil : LienPiste.avertissement(iPhone: version, mac: LienPiste.version) }
    }

    /// iPhone connectés dont l'app n'a pas la même version que ce Mac.
    var iPhoneAMettreAJour: [Connecte] { connectes.filter { $0.avertissement != nil } }

    /// Réglages › Notifications iPhone : alerte du stand quand les envois sont en pause depuis X min (15 par défaut),
    /// boîtier « silencieux » quand il n'a rien envoyé depuis Y min pendant une épreuve (10 par défaut).
    static let cleMinutesPause = "standMinutesPause"
    static let cleMinutesSilence = "standMinutesSilence"
    static var minutesPause: Int { let n = UserDefaults.standard.integer(forKey: cleMinutesPause); return n > 0 ? n : 15 }
    static var minutesSilence: Int { let n = UserDefaults.standard.integer(forKey: cleMinutesSilence); return n > 0 ? n : 10 }
    /// Nom de « piste » des iPhone du stand pour le service d'Apple (bulles visées).
    static let pisteStand = "Stand"
    private var pauseSignalee: Date?

    @Published private(set) var connectes: [Connecte] = []
    @Published private(set) var messages: [MessagePiste] = []
    @Published private(set) var etat = "Pas encore démarré"
    @Published private(set) var enLigne = false
    /// Messages pas encore vus sur le Mac, par conversation (« » : toutes les pistes, sinon le nom).
    @Published var nonLus: [String: Int] = [:]

    /// Fournis par l'état de l'app.
    var resume: () -> ResumeMoteur = { ResumeMoteur() }
    var reglages: () -> ReglagesConcours = { ReglagesConcours() }
    var concours: () -> Concours? = { nil }
    /// NAS du stand branché (vérifié en arrière-plan par l'état de l'app, jamais ici).
    var nasPresent: () -> Bool? = { nil }
    var surMessages: () -> Bool = { false }
    var alerteVue: ((String) -> Void)?
    var suivreEnDirect: ((Bool) -> Void)?
    // Commandes de pack photo
    var chercherClients: (String) -> [ClientTrouve] = { _ in [] }
    var commandesDuConcours: () -> [Commande] = { [] }
    /// Pour l'appli Comptoir : packs pas payés de TOUS les concours, pris ces 7 derniers jours
    /// (une commande peut être rangée sous un autre listing que le concours ouvert, HUGO 02/12/2026).
    var commandesAEncaisser: () -> [Commande] = { [] }
    /// Commandes de l'admin du stand à encaisser (relues toutes les minutes quand l'appli Comptoir est là).
    var adminAEncaisser: () -> [PackAEncaisser] = { [] }
    /// Paiements de commandes de l'admin encaissés, pas encore écrits dans l'admin.
    var attenteAdmin: () -> Int = { 0 }
    /// Commande de l'admin payée sur l'iPad : mise dans la file d'écriture (vrai : gardée, on peut confirmer à l'iPad).
    var paiementAdmin: ((_ numero: String, _ paiement: FormulaireAdmin.Paiement, _ montant: Double, _ note: String) -> Bool)?
    /// Vrai si une appli Comptoir est connectée.
    var comptoirConnecte: Bool { connectes.contains(where: \.comptoir) }
    /// Pour le tableau de bord de l'appli Comptoir : les ventes du concours en cours (packs + admin du stand).
    var ventesDuConcours: () -> [VenteNoire] = { [] }
    /// Objectif du concours en packs (0 : pas fixé), pour l'encart de l'iPad.
    var objectifDuConcours: () -> Int = { 0 }
    var enregistrerCommande: ((Commande) -> Void)?
    /// Serveur de vente réglé dans Groom Pix (adresse, jeton), donné à l'appli Comptoir.
    var serveurVente: () -> (adresse: String, jeton: String) = { ("", "") }
    /// Paiement carte reçu de l'appli Comptoir : écrit dans la commande (faux si la commande est introuvable).
    var paiementComptoir: ((String, Commande.PaiementComptoir) -> Bool?)?

    private var ecoute: NWListener?
    private var minuterie: Timer?
    private var personnes: [String] = []
    private var fichierMessages: String { "messages-\(ServeurPiste.jour()).json" }

    init() {
        messages = Stockage.lire([MessagePiste].self, nom: fichierMessages) ?? []
        personnes = Stockage.lire([String].self, nom: "personnes-piste.json") ?? []
    }

    static func jour(_ d: Date = Date()) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }

    // MARK: - Démarrer

    func demarrer() {
        ouvrirEcoute()
        guard minuterie == nil else { return }
        minuterie = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.surveillerEcoute()
                self?.actualiser(minuterie: true)
            }
        }
        // réveil du Mac (veille) : l'annonce Bonjour est parfois perdue sans que l'écoute le dise → on la refait
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.relancerEcoute(pourquoi: "réveil du Mac", dans: 3) }
        }
        // réseau changé (wifi ↔ câble, autre routeur, wifi revenu) : on se réannonce sur le nouveau réseau
        let m = NWPathMonitor()
        m.pathUpdateHandler = { [weak self] chemin in
            let empreinte = chemin.status == .satisfied
                ? chemin.availableInterfaces.map(\.name).sorted().joined(separator: ",") : "aucun"
            Task { @MainActor in
                guard let self else { return }
                defer { self.empreinteReseau = empreinte }
                guard let avant = self.empreinteReseau, avant != empreinte, empreinte != "aucun" else { return }
                self.relancerEcoute(pourquoi: "réseau changé", dans: 2)
            }
        }
        m.start(queue: DispatchQueue(label: "tri-photo.reseau-piste", qos: .utility))
        surveillanceReseau = m
        demanderNotifications()
    }

    /// Nom annoncé sur le wifi : « Groom Pix · <concours> ».
    private var nomAnnonce: String {
        let n = reglages().nomConcours.isEmpty ? "Groom Pix" : "Groom Pix · \(reglages().nomConcours)"
        return String(n.prefix(60))
    }
    /// Nom sous lequel l'écoute en cours est annoncée.
    private var nomEcoute = ""
    private var ecoutePasPreteDepuis: Date?
    private var relancePrevue = false
    private var surveillanceReseau: NWPathMonitor?
    private var empreinteReseau: String?
    private var dernierPourquoi = ""

    /// Ouvre l'écoute (s'annonce aux iPhone). Les iPhone déjà connectés ne sont pas coupés.
    private func ouvrirEcoute() {
        guard ecoute == nil else { return }
        do {
            let l = try NWListener(using: Canal<DepuisPiste, VersPiste>.parametres)
            let nom = nomAnnonce
            l.service = NWListener.Service(name: nom, type: LienPiste.service)
            l.stateUpdateHandler = { [weak self, weak l] e in
                Task { @MainActor in
                    guard let self, let l, self.ecoute === l else { return }
                    switch e {
                    case .ready:
                        self.enLigne = true
                        self.ecoutePasPreteDepuis = nil
                        self.dernierPourquoi = ""
                        self.etat = "Visible des iPhone sur le wifi"
                    case .failed(let err):
                        self.relancerEcoute(pourquoi: "arrêtée (\(err.localizedDescription))", dans: 5)
                    case .waiting(let err):
                        // réseau absent ou changé : l'écoute ne s'annonce plus ; on la refait dès que possible
                        self.relancerEcoute(pourquoi: "en attente du réseau (\(err.localizedDescription))", dans: 5)
                    case .cancelled:
                        break
                    default: break
                    }
                }
            }
            l.newConnectionHandler = { [weak self] c in
                Task { @MainActor in self?.accueillir(c) }
            }
            l.start(queue: DispatchQueue(label: "tri-photo.ecoute", qos: .utility))
            ecoute = l
            nomEcoute = nom
            ecoutePasPreteDepuis = Date()
        } catch {
            etat = "Lien iPhone impossible : \(error.localizedDescription)"
            relancerEcoute(pourquoi: "impossible à ouvrir", dans: 10)
        }
    }

    /// Coupe l'écoute et la rouvre un peu plus tard (une seule relance à la fois).
    private func relancerEcoute(pourquoi: String, dans secondes: Double) {
        enLigne = false
        etat = "Lien iPhone \(pourquoi) : nouvel essai…"
        ecoute?.cancel()
        ecoute = nil
        guard !relancePrevue else { return }
        relancePrevue = true
        if pourquoi != dernierPourquoi { JournalTechnique.partage.noter("iPhone", "Lien relancé : \(pourquoi)") }
        dernierPourquoi = pourquoi
        DispatchQueue.main.asyncAfter(deadline: .now() + secondes) { [weak self] in
            guard let self else { return }
            self.relancePrevue = false
            self.ouvrirEcoute()
        }
    }

    /// Toutes les 2 s : écoute jamais prête (bloquée), ou concours renommé → on se réannonce.
    private func surveillerEcoute() {
        if ecoute == nil { if !relancePrevue { ouvrirEcoute() }; return }
        if let d = ecoutePasPreteDepuis, Date().timeIntervalSince(d) > 20 {
            relancerEcoute(pourquoi: "pas prêt après 20 s", dans: 1)
        } else if enLigne, nomAnnonce != nomEcoute {
            relancerEcoute(pourquoi: "nouveau nom de concours", dans: 1)
        }
    }

    private func accueillir(_ c: NWConnection) {
        let canal = Canal<DepuisPiste, VersPiste>(c)
        let id = canal.id
        connectes.append(Connecte(id: id, canal: canal))
        canal.recu = { [weak self] m in self?.recevoir(m, de: id) }
        canal.etat = { [weak self] pret in
            guard let self else { return }
            if pret { self.actualiser() } else { self.connectes.removeAll { $0.id == id } }
            self.suivreEnDirect?(!self.connectes.isEmpty)
        }
        canal.demarrer()
    }

    // MARK: - Reçu d'un iPhone

    private func recevoir(_ m: DepuisPiste, de id: UUID) {
        guard let i = connectes.firstIndex(where: { $0.id == id }) else { return }
        switch m {
        case .bonjour(let nom, let piste, let appareil, let version):
            let avant = connectes[i].version
            connectes[i].version = version
            connectes[i].canal.envoyer(.mac(version: LienPiste.version, app: VersionApp.texte))
            if avant != version {
                JournalTechnique.partage.noter("iPhone", "\(nom.isEmpty ? "?" : nom) · \(appareil) · lien v\(version)"
                                               + (connectes[i].avertissement.map { " · \($0)" } ?? ""))
            }
            if avant != version, let a = connectes[i].avertissement {
                Notifieur.partage.signaler(.erreur, titre: "iPhone à mettre à jour · \(nom.isEmpty ? appareil : nom)", texte: a)
            }
            connectes[i].nom = nom
            connectes[i].piste = piste
            connectes[i].appareil = appareil
            connectes[i].dernierDirect = nil
            connectes[i].derniersMessages = nil
            connectes[i].dernieresCommandes = nil
            connectes[i].dernierStand = nil
            connectes[i].canal.envoyer(.theme(ChoixTheme.courant.code))
            APNs.partage.misAJour(nom: nom, appareil: appareil, piste: connectes[i].stand ? ServeurPiste.pisteStand : piste)
            if !nom.isEmpty && !personnes.contains(nom) {
                personnes.append(nom)
                Stockage.ecrire(personnes, nom: "personnes-piste.json")
            }
            actualiser()
        case .message(let texte, let pour):
            let c = connectes[i]
            ajouter(MessagePiste(qui: c.nom.isEmpty ? "iPhone" : c.nom, piste: c.piste, texte: texte,
                                 heure: Date().timeIntervalSince1970, pour: pour))
        case .incident(let heure, let note):
            let c = connectes[i]
            let h = Date(timeIntervalSince1970: heure).formatted(date: .omitted, time: .standard)
            ajouter(MessagePiste(qui: c.nom.isEmpty ? "iPhone" : c.nom, piste: c.piste,
                                 texte: "INCIDENT à \(h)" + (note.isEmpty ? "" : " : \(note)"),
                                 heure: heure, pour: "", incident: true))
        case .role(let stand):
            connectes[i].stand = stand
            connectes[i].dernierStand = nil
            connectes[i].dernierDirect = nil
            if stand { connectes[i].piste = "" }
            let c = connectes[i]
            if !c.appareil.isEmpty { APNs.partage.misAJour(nom: c.nom, appareil: c.appareil, piste: stand ? ServeurPiste.pisteStand : c.piste) }
            actualiser()
        case .comptoir(let appareil):
            let nouveau = !connectes[i].comptoir
            connectes[i].comptoir = true
            connectes[i].appareil = appareil
            connectes[i].dernierServeurVente = nil
            connectes[i].derniersPacks = nil
            connectes[i].derniereAttenteAdmin = nil
            connectes[i].dernierTableau = nil
            if nouveau { JournalTechnique.partage.noter("Comptoir", appareil) }
            connectes[i].canal.envoyer(.mac(version: LienPiste.version, app: VersionApp.texte))
            connectes[i].canal.envoyer(.theme(ChoixTheme.courant.code))
            actualiser()
        case .paiementComptoir(let id, let montant, let reference, let recu, let carte) where id.hasPrefix(PackAEncaisser.prefixeAdmin):
            // commande de l'admin du stand payée par carte : écrite « Payée CB » dans l'admin (file d'attente du Mac)
            let numero = String(id.dropFirst(PackAEncaisser.prefixeAdmin.count))
            let note = "Payée CB sur l'iPad (Zettle) \(Commande.euros(montant)) · réf. \(reference)\(recu.isEmpty ? "" : " · reçu \(recu)")\(carte.isEmpty ? "" : " · \(carte)")"
            if paiementAdmin?(numero, .cb, montant, note) == true { connectes[i].canal.envoyer(.paiementEnregistre(id: id)) }
            actualiser()
        case .especesComptoir(let id, let montant):
            if id.hasPrefix(PackAEncaisser.prefixeAdmin) {
                let numero = String(id.dropFirst(PackAEncaisser.prefixeAdmin.count))
                let note = "Payée en espèces sur l'iPad \(Commande.euros(montant))"
                if paiementAdmin?(numero, .especes, montant, note) == true { connectes[i].canal.envoyer(.paiementEnregistre(id: id)) }
            } else {
                // pack Groom Pix payé en espèces (l'iPad ne le propose pas aujourd'hui) : noté au journal, confirmé
                JournalTechnique.partage.noter("Comptoir", "Espèces \(Commande.euros(montant)) pour le pack \(id) : à noter à la main")
                connectes[i].canal.envoyer(.paiementEnregistre(id: id))
            }
            actualiser()
        case .paiementComptoir(let id, let montant, let reference, let recu, let carte):
            let c = connectes[i]
            let p = Commande.PaiementComptoir(montant: montant, reference: reference, recu: recu, carte: carte,
                                              appareil: c.appareil)
            let resultat: Bool? = paiementComptoir.map { $0(id, p) } ?? false
            // écriture ratée (iCloud plein, dossier absent…) : pas de confirmation, l'iPad renverra le paiement
            guard let trouve = resultat else { break }
            if !trouve {
                // l'argent est encaissé : on le garde au journal même sans commande (supprimée entre-temps…)
                JournalTechnique.partage.noter("Comptoir", "Paiement carte \(Commande.euros(montant)) réf. \(reference) reçu \(recu) : commande \(id) introuvable")
                Notifieur.partage.signaler(.erreur, titre: "Paiement carte sans commande",
                                           texte: "\(Commande.euros(montant)) · réf. \(reference) : commande introuvable, voir le journal")
            }
            // toujours confirmé : l'iPad arrête de le renvoyer (déjà payé, ou noté au journal)
            c.canal.envoyer(.paiementEnregistre(id: id))
            actualiser()
        case .alerteVue(let boitier, _):
            alerteVue?(boitier)
        case .chercherClient(let texte):
            connectes[i].canal.envoyer(.clients(texte: texte, chercherClients(texte)))
        case .jeton(let sorte, let valeur, let production):
            let c = connectes[i]
            APNs.partage.enregistrer(sorte: sorte, valeur: valeur, production: production,
                                     nom: c.nom, appareil: c.appareil, piste: c.stand ? ServeurPiste.pisteStand : c.piste)
            actualiser()
        case .commande(var k):
            if k.par.isEmpty { k.par = connectes[i].nom.isEmpty ? "iPhone" : connectes[i].nom }
            enregistrerCommande?(k)
            Notifieur.partage.signaler(.commande, titre: "Commande · \(k.par)",
                                       texte: "\(k.client) · \(Commande.euros(k.prix)) · \(k.statut.rawValue)")
            actualiser()
        }
    }

    // MARK: - Messages

    /// Message écrit sur le Mac. `pour` vide : toutes les pistes.
    func envoyerDuStand(_ texte: String, pour: String) {
        let t = texte.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        ajouter(MessagePiste(qui: "Stand", piste: "", texte: t, heure: Date().timeIntervalSince1970, pour: pour))
    }

    /// Concours rangé : messages oubliés (le fichier du jour est parti avec le concours). Concours rouvert : relus.
    func relireMessages() {
        messages = Stockage.lire([MessagePiste].self, nom: fichierMessages) ?? []
    }

    private func ajouter(_ m: MessagePiste) {
        // nouvelle journée : on repart d'un fichier neuf (l'ancien reste sur le Mac)
        if let d = messages.last, ServeurPiste.jour(Date(timeIntervalSince1970: d.heure)) != ServeurPiste.jour() { messages = [] }
        messages.append(m)
        if messages.count > 2000 { messages.removeFirst(messages.count - 2000) }
        Stockage.ecrire(messages, nom: fichierMessages)
        // iPhone pas connecté (app fermée, iPhone verrouillé) : bulle par le service d'Apple
        let presents = Set(connectes.map(\.appareil))
        APNs.partage.bulle(titre: m.incident ? "Incident · \(m.qui)" : m.qui + (m.pour.isEmpty ? " · à tous" : ""),
                           texte: m.texte,
                           pour: { p in !presents.contains(p.appareil) && p.nom != m.qui && m.pourPersonne(p.nom) },
                           urgent: m.incident)
        if m.qui != "Stand" {
            let conv = ServeurPiste.conversation(de: m)
            if !surMessages() || NSApp.isActive == false {
                nonLus[conv, default: 0] += 1
                notifier(m)
            } else {
                // déjà sur l'onglet Messages : pas de bulle, mais le son quand même
                Notifieur.partage.jouer(Preferences.partagees.reglage(m.incident ? .incident : .message).son)
            }
        }
        actualiser()
    }

    /// Conversation d'un message, vue du Mac : « » pour toutes les pistes, sinon la personne.
    static func conversation(de m: MessagePiste) -> String {
        if m.pour.isEmpty { return "" }
        return m.qui == "Stand" ? m.pour : m.qui
    }

    func messages(de conv: String) -> [MessagePiste] {
        messages.filter { ServeurPiste.conversation(de: $0) == conv }
    }

    func lu(_ conv: String) { nonLus[conv] = nil }

    /// Personnes à qui écrire en privé : connectées maintenant ou déjà vues aujourd'hui.
    var conversations: [String] {
        var l = connectes.map(\.nom).filter { !$0.isEmpty }
        for m in messages where m.qui != "Stand" && !l.contains(m.qui) { l.append(m.qui) }
        return Array(Set(l)).sorted()
    }

    /// Thème changé sur le Mac : tous les iPhone le prennent.
    func themeChange() {
        for c in connectes { c.canal.envoyer(.theme(ChoixTheme.courant.code)) }
    }

    // MARK: - Notifications du Mac

    private var notificationsPossibles: Bool { Bundle.main.bundleIdentifier != nil }

    private func demanderNotifications() {
        guard notificationsPossibles else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    private func notifier(_ m: MessagePiste) {
        // affichage et son selon Réglages › Son et notifications
        Notifieur.partage.signaler(m.incident ? .incident : .message,
                                   titre: m.incident ? "Incident · \(m.qui)" : m.qui + (m.piste.isEmpty ? "" : " · \(m.piste)"),
                                   texte: m.texte, id: m.id, infos: ["message": m.id, "qui": m.qui, "pour": m.pour])
    }

    // MARK: - Envoi aux iPhone (toutes les 2 s, seulement ce qui a changé)

    /// Numéro du dernier résumé du moteur envoyé (performances, 30/11) : la minuterie ne recalcule rien s'il n'a pas
    /// changé. Un message, une connexion, une commande recalculent toujours.
    private var numeroEnvoye = -1
    private var envoyeLe = Date.distantPast

    func actualiser(minuterie: Bool = false) {
        let r = resume()
        if minuterie {
            // rien de neuf depuis le dernier envoi : au plus un tour toutes les 30 s (heures « il y a x min », pause)
            // appli Comptoir branchée : toutes les 5 s, pour qu'un pack pris sur le Mac y arrive vite
            let attente: TimeInterval = connectes.contains(where: \.comptoir) ? 5 : 30
            guard r.numero != numeroEnvoye || Date().timeIntervalSince(envoyeLe) >= attente else { return }
        }
        numeroEnvoye = r.numero
        envoyeLe = Date()
        let reg = reglages()
        let accueil = fabriquerAccueil(r, reg)
        let commandes = connectes.isEmpty ? [] : commandesDuConcours()
        let aEncaisser = connectes.contains(where: \.comptoir) ? commandesAEncaisser() : []
        let admin = connectes.contains(where: \.comptoir) ? adminAEncaisser() : []
        let attente = connectes.contains(where: \.comptoir) ? attenteAdmin() : 0
        let comptoir = connectes.contains(where: \.comptoir)
        let stand = connectes.contains(where: \.stand) || comptoir ? fabriquerStand(r, reg) : nil
        let tableau = comptoir ? TableauComptoir.fabriquer(ventes: ventesDuConcours(), stand: stand, objectif: objectifDuConcours()) : nil
        alertePause(r)
        let vente = serveurVente()
        for i in connectes.indices {
            let c = connectes[i]
            if c.comptoir {
                // l'appli Comptoir : le serveur de vente seulement (renvoyé dès qu'il change dans les réglages)
                if c.dernierServeurVente != [vente.adresse, vente.jeton] {
                    c.canal.envoyer(.serveurVente(adresse: vente.adresse, jeton: vente.jeton))
                    connectes[i].dernierServeurVente = [vente.adresse, vente.jeton]
                }
                // packs du concours pas encore payés, les plus récents d'abord
                let packs = aEncaisser.filter { !$0.payee }.sorted { $0.creeeLe > $1.creeeLe }.prefix(200).map(PackAEncaisser.init)
                    + admin
                if c.derniersPacks != Array(packs) {
                    c.canal.envoyer(.packsAEncaisser(liste: Array(packs)))
                    connectes[i].derniersPacks = Array(packs)
                }
                if c.derniereAttenteAdmin != attente {
                    c.canal.envoyer(.attenteAdmin(nombre: attente))
                    connectes[i].derniereAttenteAdmin = attente
                }
                if let tableau, c.dernierTableau != tableau {
                    c.canal.envoyer(.tableauComptoir(tableau))
                    connectes[i].dernierTableau = tableau
                }
                continue
            }
            if c.dernierAccueil != accueil {
                c.canal.envoyer(.accueil(accueil))
                connectes[i].dernierAccueil = accueil
            }
            if c.stand, let stand {
                if c.dernierStand != stand {
                    c.canal.envoyer(.stand(stand))
                    connectes[i].dernierStand = stand
                }
            } else if !c.piste.isEmpty {
                let d = fabriquerDirect(piste: c.piste, r, reg)
                if c.dernierDirect != d {
                    c.canal.envoyer(.direct(d))
                    connectes[i].dernierDirect = d
                }
            }
            let ks = Array(commandes.prefix(200))
            if c.dernieresCommandes != ks {
                c.canal.envoyer(.commandes(ks))
                connectes[i].dernieresCommandes = ks
            }
            // un iPhone du stand voit aussi les messages écrits « au stand »
            let ms = Array(messages.filter { $0.pourPersonne(c.nom) || (c.stand && $0.pour == ServeurPiste.pisteStand) }.suffix(100))
            if c.derniersMessages != ms {
                c.canal.envoyer(.messages(ms))
                connectes[i].derniersMessages = ms
            }
        }
        // écrans verrouillés : chaque piste suivie, iPhone connecté ou non
        let apns = APNs.partage
        guard apns.pret else { return }
        let presents = Set(connectes.map(\.appareil))
        for piste in Set(apns.iphones.filter { !$0.activite.isEmpty }.map(\.piste)) where !piste.isEmpty {
            let d = fabriquerDirect(piste: piste, r, reg)
            apns.ecranVerrouille(piste: piste, etat: EcranVerrouille(d))
            // CHANGE TON CODE : bulle urgente sur les iPhone de la piste qui ne sont pas devant l'app
            if let a = d.alerte, alertesPoussees[piste] != a {
                alertesPoussees[piste] = a
                apns.bulle(titre: "CHANGE TON CODE", texte: "Boîtier \(a.boitier) : mets \(a.attendu) (encore \(a.ancien))",
                           pour: { $0.piste == piste && !presents.contains($0.appareil) && $0.activite.isEmpty }, urgent: true)
            } else if d.alerte == nil {
                alertesPoussees[piste] = nil
            }
        }
    }

    private var alertesPoussees: [String: AlerteCodePiste] = [:]

    /// Piste du chrono qui correspond à une piste des réglages.
    /// Le chrono de cette piste répond-il ? (plusieurs chronos : seulement le sien)
    static func chronoOK(source: String?, piste: String, reglages: ReglagesConcours, resume r: ResumeMoteur) -> Bool {
        guard let ch = r.chrono else { return false }
        if ch.liens.count > 1, let p = reglages.pistes.first(where: { $0.nom == piste }), let c = reglages.chronoDe(p),
           let e = ch.liens.first(where: { $0.id == c.id.uuidString }) {
            return e.ok == true
        }
        return ch.ok == true
    }

    static func source(pour piste: String, reglages: ReglagesConcours, sources: [String]) -> String? {
        guard let i = reglages.pistes.firstIndex(where: { $0.nom == piste }) else { return nil }
        let p = reglages.pistes[i]
        if p.chrono == ReglagesConcours.Piste.aucun { return nil }
        // plusieurs chronos : la piste ne cherche que dans le sien (Horse & Comp : une seule piste, au nom du chrono)
        var candidates = sources
        var memeChrono = reglages.pistes
        if let c = reglages.chronoDe(p) {
            let lien = reglages.lien(c)
            if c.genre == .horseComp { return lien.cle("") }
            if !p.sourceChrono.isEmpty { return lien.cle(p.sourceChrono) }
            if lien.prefixer { candidates = sources.filter { $0.hasPrefix(c.nom + ConfigLienChrono.separateur) } }
            memeChrono = reglages.pistes.filter { reglages.chronoDe($0)?.id == c.id }
        } else if !p.sourceChrono.isEmpty {
            return p.sourceChrono
        }
        let brut = { (s: String) in ConfigLienChrono.brut(s) }
        if let s = candidates.first(where: { brut($0).caseInsensitiveCompare(piste) == .orderedSame }) { return s }
        let chiffres = piste.filter(\.isNumber)
        if !chiffres.isEmpty, let s = candidates.first(where: { brut($0).filter(\.isNumber) == chiffres }) { return s }
        let triees = candidates.sorted()
        let j = memeChrono.firstIndex(where: { $0.id == p.id }) ?? i
        if memeChrono.count == 1 { return triees.first }
        return triees.indices.contains(j) ? triees[j] : nil
    }

    private func fabriquerAccueil(_ r: ResumeMoteur, _ reg: ReglagesConcours) -> AccueilPiste {
        let sources = Array(r.suivis.keys)
        var noms = reg.pistes.map(\.photographe).filter { !$0.isEmpty }
        for p in personnes where !noms.contains(p) { noms.append(p) }
        let pistes = reg.pistes.map { p -> AccueilPiste.Piste in
            var info: [String] = []
            if let s = ServeurPiste.source(pour: p.nom, reglages: reg, sources: sources), let suivi = r.suivis[s] {
                if !suivi.carriere.isEmpty { info.append(suivi.carriere) }
                if !suivi.epreuve.isEmpty { info.append("#\(CodePassage.deuxChiffres(suivi.epreuve)) en piste") }
            }
            let la = connectes.filter { $0.piste == p.nom && !$0.nom.isEmpty }.map(\.nom)
            if !la.isEmpty { info.append(la.joined(separator: ", ") + (la.count > 1 ? " y sont" : " y est")) }
            else if !p.photographe.isEmpty { info.append("prévue pour \(p.photographe)") }
            // photographe attendu sur cette piste d'après la photo de synchro de son boîtier
            for s in r.boitiersSynchro where s.piste == p.nom && !s.photographe.isEmpty && la.isEmpty && p.photographe.isEmpty {
                info.append("prévue pour \(s.photographe)")
                break
            }
            if info.isEmpty { info.append("Pas d'épreuve en cours") }
            return .init(nom: p.nom, info: info.joined(separator: " · "))
        }
        return AccueilPiste(concours: reg.nomConcours.isEmpty ? "Concours" : reg.nomConcours,
                            lieu: concours()?.nom.capitalized ?? "", photographes: noms, pistes: pistes,
                            heureMac: (Date().timeIntervalSince1970 / 60).rounded(.down) * 60)
    }

    private func fabriquerDirect(piste: String, _ r: ResumeMoteur, _ reg: ReglagesConcours) -> DirectPiste {
        var d = DirectPiste(piste: piste)
        let source = ServeurPiste.source(pour: piste, reglages: reg, sources: Array(r.suivis.keys))
        d.chronoOK = ServeurPiste.chronoOK(source: source, piste: piste, reglages: reg, resume: r)
        // boîtiers de la piste : choisis à la photo de synchro, sinon appris sur les photos au bon code
        var boitiers = Set(r.boitierPiste.filter { source != nil && $0.value == source }.map(\.key))
        for s in r.boitiersSynchro {
            if s.piste == piste { boitiers.insert(s.boitier) } else if !s.piste.isEmpty { boitiers.remove(s.boitier) }
        }
        for (b, p) in r.pistesManuelles {          // piste choisie à la main : elle l'emporte (06/12)
            if p == piste { boitiers.insert(b) } else { boitiers.remove(b) }
        }
        if let source, let s = r.suivis[source] {
            d.carriere = s.carriere
            d.epreuve = s.epreuve
            d.nomEpreuve = s.nomEpreuve
            d.partis = s.partis
            d.engages = s.engages
            d.finEstimee = s.finEstimee.map { ($0 / 60).rounded() * 60 }     // à la minute : pas d'envoi toutes les 2 s
            if let p = s.enPiste { d.enPiste = CouplePiste(code: p.code.texte, cavalier: p.cavalier, cheval: p.cheval) }
            if let p = s.precedent {
                let n = r.compteParCode[p.code.texte] ?? 0
                d.precedent = CouplePiste(code: p.code.texte, cavalier: p.cavalier, cheval: p.cheval, photos: n)
                if n == 0, p.code.special == nil, s.enPiste != nil { d.info = "\(p.code.texte) : aucune photo reçue sur le Mac" }
            }
            if let e = s.suivant {
                d.suivant = CouplePiste(code: CodePassage(epreuve: s.epreuve, dossard: e.dossard).texte,
                                        cavalier: e.cavalier, cheval: e.cheval)
            }
        }
        d.mesPhotos = r.boitiers.filter { boitiers.contains($0.nom) }.reduce(0) { $0 + $1.photos }
        d.alerte = r.alertesCode.first { boitiers.contains($0.boitier) }
        // photos mal arrivées : celles des boîtiers de la piste (retrouvés par le début du nom), ou de boîtier inconnu
        d.aRenvoyer = r.aRenvoyer.filter { f in
            let b = f.boitier.isEmpty ? (r.prefixeBoitier[Moteur.prefixe(f.origine)] ?? "") : f.boitier
            return b.isEmpty || b == "*" || boitiers.contains(b) || boitiers.isEmpty
        }.map { PhotoARenvoyer(nom: $0.origine, boitier: $0.boitier, heure: $0.recue.timeIntervalSince1970,
                               detail: $0.erreur.isEmpty ? "mal transférée" : $0.erreur.lowercased()) }
        d.bienArrivees = r.bienArrivees.map(\.origine)
        return d
    }

    // MARK: - Mode « Stand » (HUGO 30/11/2026)

    /// Boîtiers d'une piste : choisis à la photo de synchro, sinon appris sur les photos au bon code.
    private func boitiers(piste: String, source: String?, _ r: ResumeMoteur) -> Set<String> {
        var b = Set(r.boitierPiste.filter { source != nil && $0.value == source }.map(\.key))
        for s in r.boitiersSynchro {
            if s.piste == piste { b.insert(s.boitier) } else if !s.piste.isEmpty { b.remove(s.boitier) }
        }
        for (x, p) in r.pistesManuelles {
            if p == piste { b.insert(x) } else { b.remove(x) }
        }
        return b
    }

    /// Bulle sur les iPhone du stand (app fermée) quand les envois sont en pause depuis plus de X minutes.
    /// Une seule fois par pause. L'app ouverte le montre dans ses alertes.
    private func alertePause(_ r: ResumeMoteur) {
        guard let depuis = r.pauseDepuis else { pauseSignalee = nil; return }
        let minutes = Int(Date().timeIntervalSince(depuis) / 60)
        guard minutes >= ServeurPiste.minutesPause, pauseSignalee != depuis else { return }
        pauseSignalee = depuis
        let presents = Set(connectes.filter(\.stand).map(\.appareil))
        APNs.partage.bulle(titre: "Envois en pause depuis \(minutes) min",
                           texte: "Rien ne part (serveur, Lightroom, galerie). Reprendre sur le Mac.",
                           pour: { $0.piste == ServeurPiste.pisteStand && !presents.contains($0.appareil) }, urgent: true)
    }

    /// L'état du stand maintenant (comme le mode Stand des iPhone), pour la boîte noire.
    func standMaintenant() -> StandPiste { fabriquerStand(resume(), reglages()) }

    private func fabriquerStand(_ r: ResumeMoteur, _ reg: ReglagesConcours) -> StandPiste {
        let maintenant = Date()
        let tChrono = r.heureChrono > 0 ? r.heureChrono : maintenant.timeIntervalSince1970
        // l'heure du chrono vue en heure du Mac (les iPhone affichent l'heure du Mac)
        let versMac = { (t: Double) in t - r.ecartChrono }
        var st = StandPiste(concours: reg.nomConcours.isEmpty ? "Concours" : reg.nomConcours)

        // voyants (comme le bandeau de l'Accueil du Mac)
        if let ch = r.chrono { st.voyants.append(.init(nom: "Chrono", ok: ch.ok, detail: ch.erreur)) }
        let nas = reg.dossierServeurLocal
        st.voyants.append(.init(nom: "NAS", ok: nas.isEmpty ? false : nasPresent(),
                                detail: nas.isEmpty ? "pas réglé" : (r.copiesNASEnAttente > 0 ? "\(r.copiesNASEnAttente) copies en attente sur le Mac" : "")))
        st.voyants.append(.init(nom: "Lightroom", ok: r.alerteLightroom.isEmpty, detail: r.alerteLightroom))
        if let g = r.galerie { st.voyants.append(.init(nom: "Galerie", ok: g.ok, detail: g.message)) }
        if let g = r.galerieEnLigne { st.voyants.append(.init(nom: "En ligne", ok: g.ok, detail: g.message)) }
        let photographes = connectes.filter { !$0.stand && !$0.piste.isEmpty }
        st.voyants.append(.init(nom: "\(photographes.count) iPhone", ok: photographes.isEmpty ? nil : true))

        st.photos = r.boitiers.reduce(0) { $0 + $1.photos }
        st.aValider = r.aValider
        st.pauseDepuis = r.pauseDepuis?.timeIntervalSince1970

        // épreuves (finies à la fin)
        st.epreuves = r.epreuves.map { e in
            StandPiste.Epreuve(numero: CodePassage.deuxChiffres(e.numero), nom: e.nom, piste: e.piste, heure: e.heure,
                               engages: e.engages, partis: e.partis, statut: e.statut.rawValue,
                               finEstimee: e.finEstimee.map { (versMac($0) / 60).rounded() * 60 }, photos: e.photos,
                               sansPhoto: e.sansPhoto(maintenant: tChrono).map {
                                   CouplePiste(code: $0.code(epreuve: e.numero), cavalier: $0.cavalier, cheval: $0.cheval, photos: 0)
                               })
        }
        .sorted { ($0.statut == "terminee" ? 1 : 0, $0.numero) < ($1.statut == "terminee" ? 1 : 0, $1.numero) }

        // équipe : une ligne par piste des réglages
        let sources = Array(r.suivis.keys)
        for p in reg.pistes {
            let source = ServeurPiste.source(pour: p.nom, reglages: reg, sources: sources)
            let bs = boitiers(piste: p.nom, source: source, r)
            let lesBoitiers = r.boitiers.filter { bs.contains($0.nom) }
            let derniere = lesBoitiers.compactMap(\.derniere).max()
            let la = connectes.filter { !$0.stand && $0.piste == p.nom && !$0.nom.isEmpty }.map(\.nom)
            let nom = la.isEmpty ? (p.photographe.isEmpty ? "personne" : p.photographe) : la.joined(separator: ", ")
            let enCours = source.flatMap { r.suivis[$0] }.map { $0.enPiste != nil } ?? false
            var etat = la.isEmpty ? "absent" : "ok"
            if r.alertesCode.contains(where: { bs.contains($0.boitier) }) { etat = "code" }
            else if enCours, !la.isEmpty,
                    maintenant.timeIntervalSince(derniere ?? .distantPast) > Double(ServeurPiste.minutesSilence * 60) { etat = "silencieux" }
            st.equipe.append(.init(nom: nom, piste: p.nom, boitiers: lesBoitiers.map(\.nomAffiche).joined(separator: ", "),
                                   photos: lesBoitiers.reduce(0) { $0 + $1.photos },
                                   derniere: derniere?.timeIntervalSince1970, etat: etat))
        }

        // alertes, les plus graves d'abord
        if let d = r.pauseDepuis {
            let m = Int(maintenant.timeIntervalSince(d) / 60)
            st.alertes.append(.init(id: "pause", texte: "Envois en pause depuis \(m) min : rien ne part. Reprendre sur le Mac.",
                                    grave: m >= ServeurPiste.minutesPause))
        }
        for a in r.alertesCode {
            let qui = st.equipe.first { $0.boitiers.contains(a.boitier) }
            st.alertes.append(.init(id: "code" + a.boitier,
                                    texte: "\(qui.map { "\($0.piste) · \($0.nom)" } ?? "Boîtier \(a.boitier)") : photos encore en \(a.ancien), il faut \(a.attendu) (CHANGE TON CODE envoyé)",
                                    grave: true))
        }
        if !r.alerteLightroom.isEmpty { st.alertes.append(.init(id: "lr", texte: "Lightroom : " + r.alerteLightroom, grave: false)) }
        for v in st.voyants where v.ok == false && v.nom != "Lightroom" {
            st.alertes.append(.init(id: "v" + v.nom, texte: v.nom + (v.detail.isEmpty ? " ne répond pas" : " : " + v.detail), grave: true))
        }
        for m in st.equipe where m.etat == "silencieux" {
            let depuis = m.derniere.map { Int((maintenant.timeIntervalSince1970 - $0) / 60) }
            st.alertes.append(.init(id: "s" + m.piste, texte: "\(m.piste) · \(m.nom) : rien depuis \(depuis.map { "\($0) min" } ?? "le début") pendant l'épreuve", grave: false))
        }
        for a in r.alertes { st.alertes.append(.init(id: "m" + a, texte: a, grave: false)) }
        if r.aValider > 0 { st.alertes.append(.init(id: "valider", texte: "\(r.aValider) photo\(r.aValider > 1 ? "s" : "") à valider sur le Mac", grave: false)) }

        st.aRenvoyer = r.aRenvoyer.prefix(30).map {
            PhotoARenvoyer(nom: $0.origine, boitier: $0.boitier, heure: $0.recue.timeIntervalSince1970,
                           detail: $0.erreur.isEmpty ? "mal transférée" : $0.erreur.lowercased())
        }
        st.remises = r.remises.copiees.sorted { $0.key < $1.key }.map { "Remise \($0.key) : \($0.value) photo\($0.value > 1 ? "s" : "") dans Google Drive" }
        return st
    }
}
