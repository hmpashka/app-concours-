import Foundation
import Network
import TriPhotoCommun
import UIKit
import UserNotifications

/// Le lien avec le Mac Groom Pix : cherche le Mac sur le wifi (Bonjour), s'y connecte, se reconnecte tout seul.
/// Garde le nom et la piste choisis (ils restent d'un jour à l'autre).
@MainActor
final class Liaison: ObservableObject {
    @Published private(set) var connecte = false
    @Published private(set) var macs: [String] = []          // noms des Mac Groom Pix trouvés
    @Published private(set) var macChoisi = ""
    @Published private(set) var accueil: AccueilPiste?
    @Published private(set) var direct: DirectPiste?
    @Published private(set) var messages: [MessagePiste] = []
    @Published private(set) var clients: [ClientTrouve] = []      // réponse du Mac à la dernière recherche
    @Published private(set) var rechercheFaite = ""
    @Published private(set) var commandes: [Commande] = []        // commandes du concours en cours
    @Published private(set) var theme: String = UserDefaults.standard.string(forKey: "theme") ?? "bleuOr"
    @Published private(set) var etat = "Recherche du Mac Groom Pix sur le wifi…"
    /// Récap du stand reçu du Mac (mode « Stand »).
    @Published private(set) var stand: StandPiste?
    /// Version du Mac (langage du lien, app). nil : Mac trop ancien pour la donner, ou pas encore reçue.
    @Published private(set) var versionMac: (lien: Int, app: String)?
    /// Phrase à montrer si le Mac et cette app ne parlent pas la même version (analyse du 30/11/2026).
    var avertissementVersion: String? {
        guard connecte else { return nil }
        // Un Mac qui ne donne pas sa version parle la version 1 (avant le 30/11/2026).
        return LienPiste.avertissement(iPhone: LienPiste.version, mac: versionMac?.lien ?? (accueil == nil ? LienPiste.version : 1))
    }
    /// Version de cette app iPhone (« 1.0 (5) »).
    static var versionApp: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(v) (\(b))"
    }

    /// Qui utilise l'app (HUGO 30/11/2026) : « » pas encore choisi, « photographe » (l'app de toujours) ou « stand ».
    /// Gardé d'un jour à l'autre.
    @Published var role: String {
        didSet {
            UserDefaults.standard.set(role, forKey: "role")
            if role == "stand" { stand = nil }
            direBonjour()
        }
    }
    var estStand: Bool { role == "stand" }

    @Published var nom: String { didSet { UserDefaults.standard.set(nom, forKey: "nom"); direBonjour() } }
    @Published var piste: String {
        didSet {
            UserDefaults.standard.set(piste, forKey: "piste")
            direct = nil
            direBonjour()
            SuiviEcran.partage.pisteChangee(nom: nom, piste: piste)
        }
    }
    /// Écran gardé allumé pendant le concours (les alertes s'affichent tout de suite). Réglable dans le menu.
    @Published var ecranAllume: Bool {
        didSet {
            UserDefaults.standard.set(ecranAllume, forKey: "ecranAllume")
            UIApplication.shared.isIdleTimerDisabled = ecranAllume
        }
    }
    /// Heure du dernier message lu (pour la pastille du bouton Messages).
    @Published var luJusqua: Double { didSet { UserDefaults.standard.set(luJusqua, forKey: "luJusqua") } }

    private var chercheur: NWBrowser?
    private var resultats: [String: NWEndpoint] = [:]
    private var canal: Canal<VersPiste, DepuisPiste>?
    private var relance: Timer?
    private var surveillanceReseau: NWPathMonitor?
    private var wifiOK: Bool?
    private var chercheurDepuis: Date?
    private var canalDepuis: Date?
    /// Connexions ratées de suite depuis la dernière recherche Bonjour.
    private var echecs = 0
    /// Messages et incidents écrits sans réseau : envoyés dès que le Mac est retrouvé.
    @Published private(set) var enAttente: [DepuisPiste] = []

    init() {
        nom = UserDefaults.standard.string(forKey: "nom") ?? ""
        // une app déjà réglée avant le choix Photographe / Stand reste en photographe
        role = UserDefaults.standard.string(forKey: "role") ?? (UserDefaults.standard.string(forKey: "piste")?.isEmpty == false ? "photographe" : "")
        piste = UserDefaults.standard.string(forKey: "piste") ?? ""
        luJusqua = UserDefaults.standard.double(forKey: "luJusqua")
        ecranAllume = UserDefaults.standard.object(forKey: "ecranAllume") as? Bool ?? true
        macChoisi = UserDefaults.standard.string(forKey: "mac") ?? ""
        Liaison.courante = self
    }

    var nonLus: Int { messages.filter { $0.qui != nom && $0.heure > luJusqua }.count }

    // MARK: - Chercher le Mac

    func demarrer() {
        NotifsPiste.partage.demander()
        if surveillanceReseau == nil {
            // wifi coupé puis revenu, autre wifi : on repart de zéro (sinon il fallait quitter et rouvrir l'app)
            let m = NWPathMonitor(requiredInterfaceType: .wifi)
            m.pathUpdateHandler = { [weak self] chemin in
                let ok = chemin.status == .satisfied
                Task { @MainActor in self?.wifiChange(ok) }
            }
            m.start(queue: .main)
            surveillanceReseau = m
        }
        if relance == nil {
            let t = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.surveiller() }
            }
            RunLoop.main.add(t, forMode: .common)          // continue même pendant qu'on fait défiler une liste
            relance = t
        }
        ouvrirChercheur()
    }

    /// Lance la recherche Bonjour du Mac (une seule à la fois).
    private func ouvrirChercheur() {
        guard chercheur == nil else { return }
        let p = NWParameters.tcp
        p.includePeerToPeer = false
        let b = NWBrowser(for: .bonjour(type: LienPiste.service, domain: nil), using: p)
        b.browseResultsChangedHandler = { [weak self, weak b] resultats, _ in
            var d: [String: NWEndpoint] = [:]
            for r in resultats {
                if case .service(let nom, _, _, _) = r.endpoint { d[nom] = r.endpoint }
            }
            Task { @MainActor in
                guard let self, let b, self.chercheur === b else { return }
                self.trouves(d)
            }
        }
        b.stateUpdateHandler = { [weak self, weak b] e in
            Task { @MainActor in
                guard let self, let b, self.chercheur === b else { return }
                switch e {
                case .failed, .waiting:
                    // recherche bloquée (accès au réseau local, wifi qui revient…) : on la refait dans 2 s
                    self.fermerChercheur()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                        guard let self, self.relance != nil else { return }
                        self.ouvrirChercheur()
                    }
                default: break
                }
            }
        }
        b.start(queue: .main)
        chercheur = b
        chercheurDepuis = Date()
    }

    private func fermerChercheur() {
        chercheur?.cancel()
        chercheur = nil
        resultats = [:]
        macs = []
    }

    /// Toutes les 3 s tant que l'app est ouverte : se reconnecte toute seule, sans jamais rester bloquée.
    private func surveiller() {
        if chercheur == nil { ouvrirChercheur() }
        // connexion qui ne s'établit pas (Mac parti, adresse périmée) : on abandonne au bout de 8 s pour réessayer
        if let c = canal, !connecte, let d = canalDepuis, Date().timeIntervalSince(d) > 8 {
            canal = nil
            c.fermer()
            echecs += 1
            etat = "Le Mac ne répond pas, nouvel essai…"
        }
        // pas connecté depuis un moment : la recherche Bonjour d'iOS se fige parfois (retour de veille,
        // wifi changé) → on la refait à neuf, comme si on avait quitté et rouvert l'app
        if !connecte, canal == nil, let d = chercheurDepuis,
           (resultats.isEmpty && Date().timeIntervalSince(d) > 12) || echecs >= 2 {
            echecs = 0
            fermerChercheur()
            ouvrirChercheur()
        }
        connecterSiBesoin()
    }

    private func wifiChange(_ ok: Bool) {
        defer { wifiOK = ok }
        guard relance != nil, let avant = wifiOK, avant != ok else { return }
        if ok {
            // wifi revenu : nouvelle recherche et nouvelle connexion tout de suite
            canal?.fermer()
            canal = nil
            connecte = false
            fermerChercheur()
            ouvrirChercheur()
        } else {
            etat = "Pas de wifi : rejoins le wifi du stand"
        }
    }

    /// L'app passe en arrière-plan : on coupe (iOS le ferait de toute façon), on reprend au retour.
    func arreter() {
        fermerChercheur()
        relance?.invalidate()
        relance = nil
        surveillanceReseau?.cancel()
        surveillanceReseau = nil
        wifiOK = nil
        canal?.fermer()
        canal = nil
        connecte = false
        echecs = 0
    }

    private func trouves(_ d: [String: NWEndpoint]) {
        resultats = d
        macs = d.keys.sorted()
        connecterSiBesoin()
    }

    /// Choisir un autre Mac (deux stands sur le même wifi).
    func choisirMac(_ m: String) {
        macChoisi = m
        UserDefaults.standard.set(m, forKey: "mac")
        canal?.fermer()
        canal = nil
        connecte = false
        connecterSiBesoin()
    }

    private func connecterSiBesoin() {
        guard canal == nil else { return }
        let nomMac = resultats[macChoisi] != nil ? macChoisi : (macs.count == 1 ? macs[0] : "")
        guard let point = resultats[nomMac] else {
            etat = macs.count > 1 ? "Plusieurs Mac Groom Pix : choisis le tien" : "Recherche du Mac Groom Pix sur le wifi…"
            return
        }
        etat = "Connexion à \(nomMac)…"
        let c = Canal<VersPiste, DepuisPiste>(NWConnection(to: point, using: Canal<VersPiste, DepuisPiste>.parametres))
        canal = c
        canalDepuis = Date()
        c.recu = { [weak self] m in self?.recevoir(m) }
        c.etat = { [weak self] pret in
            guard let self, self.canal === c else { return }
            if pret {
                self.echecs = 0
                self.connecte = true
                self.etat = "Groom Pix connecté"
                self.direBonjour()
                self.enAttente.forEach { c.envoyer($0) }
                self.enAttente = []
            } else {
                if !self.connecte { self.echecs += 1 }
                self.connecte = false
                self.canal = nil
                self.etat = "Connexion perdue, nouvel essai…"
            }
        }
        c.demarrer()
    }

    // MARK: - Échanges

    private func recevoir(_ m: VersPiste) {
        switch m {
        case .accueil(let a): accueil = a
        case .direct(let d):
            if d.piste == piste {
                direct = d
                SuiviEcran.partage.mettreAJour(d)
            }
        case .messages(let l):
            NotifsPiste.partage.nouveaux(l, avant: messages, moi: nom)
            messages = l
        case .clients(let texte, let l): rechercheFaite = texte; clients = l
        case .commandes(let l):
            NotifsPiste.partage.packsPayes(l, avant: commandes, moi: nom, stand: estStand)
            commandes = l
        case .theme(let t):
            if t != theme { UserDefaults.standard.set(t, forKey: "theme"); theme = t }
        case .stand(let st):
            guard estStand else { return }
            NotifsPiste.partage.alertes(st.alertes, avant: stand?.alertes)
            stand = st
        case .mac(let version, let app):
            versionMac = (version, app)
        case .serveurVente, .packsAEncaisser, .paiementEnregistre, .tableauComptoir, .attenteAdmin:
            break                                   // pour l'appli Comptoir seulement
        }
    }

    /// Nom donné au Mac par un iPhone du stand (pour les messages) : le prénom s'il est connu.
    var nomStand: String { nom.isEmpty ? "Stand iPhone" : nom }

    private func direBonjour() {
        canal?.envoyer(.role(stand: estStand))
        canal?.envoyer(.bonjour(nom: estStand ? nomStand : nom, piste: estStand ? "" : piste,
                                appareil: UIDevice.current.name, version: LienPiste.version))
        // les jetons du service d'Apple, redonnés à chaque connexion (le Mac a pu redémarrer)
        for (sorte, valeur) in jetons { canal?.envoyer(.jeton(sorte: sorte, valeur: valeur, production: Liaison.production)) }
    }

    /// Jetons du service d'Apple (bulles, écran verrouillé) à donner au Mac.
    private var jetons: [String: String] = [:]
    /// Serveur d'Apple à utiliser pour cet iPhone, deviné tout seul :
    /// app installée depuis le Mac (Xcode) → serveur d'essai ; app reçue par TestFlight ou l'App Store → serveur normal.
    /// Une app TestFlight / App Store n'a pas de fichier « embedded.mobileprovision » ; une app du Mac en a un
    /// qui dit « aps-environment = development ».
    static let production: Bool = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let donnees = try? Data(contentsOf: url) else { return true }
        let texte = String(decoding: donnees, as: UTF8.self)
        guard let r = texte.range(of: "<key>aps-environment</key>") else { return false }
        return texte[r.upperBound...].prefix(80).contains("production")
    }()

    func envoyerJeton(_ sorte: String, _ valeur: String) {
        if sorte == "fin" { jetons["activite"] = nil } else { jetons[sorte] = valeur }
        if connecte, let canal { canal.envoyer(.jeton(sorte: sorte, valeur: valeur, production: Liaison.production)) }
    }

    /// Liaison de l'app, pour le délégué (jeton des notifications) et l'écran verrouillé.
    static weak var courante: Liaison?

    func envoyer(message texte: String, pour: String = "") {
        let t = texte.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        envoyerOuGarder(.message(texte: t, pour: pour))
    }

    /// Cherche un client dans les listings gardés sur le Mac (nom, prénom ou cheval).
    func chercher(client texte: String) {
        let t = texte.trimmingCharacters(in: .whitespaces)
        guard t.count >= 2 else { clients = []; rechercheFaite = t; return }
        if connecte, let canal { canal.envoyer(.chercherClient(texte: t)) }
    }

    /// La commande part au Mac (gardée ici tant qu'il n'est pas joint).
    func enregistrer(_ k: Commande) {
        if let i = commandes.firstIndex(where: { $0.id == k.id }) { commandes[i] = k } else { commandes.insert(k, at: 0) }
        envoyerOuGarder(.commande(k))
    }

    func incident(_ heure: Date) {
        envoyerOuGarder(.incident(heure: heure.timeIntervalSince1970, note: ""))
    }

    private func envoyerOuGarder(_ m: DepuisPiste) {
        if connecte, let canal { canal.envoyer(m) } else { enAttente.append(m) }
    }

    /// En attente d'envoi (pas de réseau).
    var nombreEnAttente: Int { enAttente.count }

    func alerteVue(_ a: AlerteCodePiste) {
        canal?.envoyer(.alerteVue(boitier: a.boitier, attendu: a.attendu))
    }
}

/// Bulles et sons sur l'iPhone quand un message arrive pendant que l'app est ouverte (même devant).
/// App fermée ou en veille : rien ne peut arriver sans le service d'Apple par internet (prévu après le 29/11).
final class NotifsPiste: NSObject, UNUserNotificationCenterDelegate {
    static let partage = NotifsPiste()
    private var demande = false
    /// Heure du dernier message déjà signalé, gardée même quand l'app est fermée :
    /// à la réouverture, le Mac renvoie tout l'historique, mais rien n'est signalé deux fois.
    private var dernierVu: Double {
        get { UserDefaults.standard.object(forKey: "dernierMessageVu") as? Double ?? Date().timeIntervalSince1970 }
        set { UserDefaults.standard.set(newValue, forKey: "dernierMessageVu") }
    }

    func demander() {
        guard !demande else { return }
        demande = true
        let c = UNUserNotificationCenter.current()
        c.delegate = self
        c.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    /// Nouveaux messages pour moi (ou pour tout le monde), écrits par quelqu'un d'autre.
    func nouveaux(_ l: [MessagePiste], avant: [MessagePiste], moi: String) {
        let depuis = dernierVu
        dernierVu = max(depuis, l.map(\.heure).max() ?? depuis)
        let connus = Set(avant.map(\.id))
        for m in l where m.heure > depuis && !connus.contains(m.id) && m.qui != moi && (m.pour.isEmpty || m.pour == moi) {
            let n = UNMutableNotificationContent()
            n.title = m.incident ? "Incident · \(m.qui)" : (m.qui == "Stand" ? "Stand" : m.qui) + (m.pour.isEmpty ? " · à tous" : "")
            n.body = m.texte
            n.sound = m.incident ? .defaultCritical : .default
            n.threadIdentifier = "messages"
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: m.id, content: n, trigger: nil))
        }
    }

    /// Mode « Stand » : une bulle pour chaque alerte rouge qui vient d'apparaître (pause trop longue, CHANGE TON CODE,
    /// NAS ou chrono qui ne répond plus). Rien au premier récap reçu (ce qui était déjà là n'est pas nouveau).
    func alertes(_ l: [StandPiste.Alerte], avant: [StandPiste.Alerte]?) {
        guard let avant else { return }
        let dejaGraves = Set(avant.filter(\.grave).map(\.id))
        for a in l where a.grave && !dejaGraves.contains(a.id) {
            let n = UNMutableNotificationContent()
            n.title = "Stand · alerte"
            n.body = a.texte
            n.sound = .default
            n.threadIdentifier = "alertes"
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "alerte-" + a.id + "-\(Int(Date().timeIntervalSince1970))", content: n, trigger: nil))
        }
    }

    /// Pack payé au comptoir (serveur de vente : carte Zettle ou espèces) : bulle pour qui l'a pris, et pour le mode
    /// « Stand ». Rien au premier envoi de la liste (ce qui était déjà payé n'est pas nouveau).
    func packsPayes(_ l: [Commande], avant: [Commande], moi: String, stand: Bool) {
        guard !avant.isEmpty else { return }
        let dejaPayes = Set(avant.filter(\.payee).map(\.id))
        let connus = Set(avant.map(\.id))
        for k in l where k.payee && !dejaPayes.contains(k.id) && connus.contains(k.id) && (stand || k.par == moi) {
            let n = UNMutableNotificationContent()
            n.title = "Pack payé ✓"
            n.body = "\(k.client) · \(k.chevaux.joined(separator: ", ")) · \(Commande.euros(k.prix))"
            n.sound = .default
            n.threadIdentifier = "commandes"
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "paye-" + k.id, content: n, trigger: nil))
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler fin: @escaping (UNNotificationPresentationOptions) -> Void) {
        fin([.banner, .sound, .list])
    }
}
