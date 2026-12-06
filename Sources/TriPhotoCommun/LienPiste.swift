import Foundation

/// Ce que le Mac (Tri-photo) et les iPhone (app Piste) se disent sur le wifi du concours.
/// Une ligne de JSON par message. Le Mac envoie seulement quand quelque chose a changé : quelques Ko par minute.
public enum LienPiste {
    /// Nom du service Bonjour : les iPhone trouvent le Mac tout seuls, sans adresse à taper.
    public static let service = "_triphoto._tcp"
    /// Version du langage entre le Mac et les iPhone. À augmenter dès qu'un message est ajouté ou changé :
    /// le Mac et l'iPhone se la donnent en se connectant, et chacun prévient si l'autre est plus ancien.
    /// 1 : jusqu'au 29/11/2026 ; 2 : mode « Stand » (30/11/2026) et version du Mac envoyée à l'iPhone ;
    /// 3 : appli Comptoir (02/12/2026), qui demande au Mac l'adresse et le jeton du serveur de vente ;
    /// 4 : l'appli Comptoir encaisse les packs de Groom Pix par carte, sans serveur de vente (02/12/2026) ;
    /// 5 : tableau de bord de l'appli Comptoir (02/12/2026). Le 03/12/2026, l'appli Comptoir a reçu les commandes de
    /// l'admin du stand (CB ou espèces) SANS changer de version : ces messages ne concernent pas l'app Piste, et une
    /// version 6 aurait affiché « mets à jour » sur tous les iPhone des photographes.
    public static let version = 5

    /// Phrase à montrer quand le Mac et l'iPhone ne parlent pas la même version (nil : tout va bien).
    public static func avertissement(iPhone: Int, mac: Int) -> String? {
        if iPhone < mac { return "App iPhone plus ancienne que Groom Pix sur le Mac : mets-la à jour (TestFlight ou Xcode)." }
        if iPhone > mac { return "Groom Pix sur le Mac est plus ancien que l'app iPhone : mets le Mac à jour." }
        return nil
    }
}

// MARK: - iPhone → Mac

public enum DepuisPiste: Codable, Sendable, Equatable {
    /// Premier message, puis à chaque changement de nom ou de piste. `piste` vide : pas encore choisie.
    case bonjour(nom: String, piste: String, appareil: String, version: Int)
    /// Message écrit sur l'iPhone. `pour` vide : le stand et toutes les pistes.
    case message(texte: String, pour: String)
    /// Bouton INCIDENT : marque ce moment (chute, refus…). Heure de l'iPhone.
    case incident(heure: Double, note: String)
    /// « C'est changé » touché sur l'alerte de code.
    case alerteVue(boitier: String, attendu: String)
    /// Commandes : chercher un client (nom, prénom ou cheval) dans les listings gardés sur le Mac.
    case chercherClient(texte: String)
    /// Commandes : une commande prise ou modifiée sur l'iPhone.
    case commande(Commande)
    /// Jeton du service d'Apple (APNs) : le Mac prévient cet iPhone même app fermée.
    /// `sorte` : « notifications » (bulles), « activite » (écran verrouillé en cours), « demarrage » (lancer l'écran verrouillé).
    /// `production` : faux pour une app installée depuis le Mac (serveur d'essai d'Apple), vrai pour TestFlight / App Store.
    case jeton(sorte: String, valeur: String, production: Bool)
    /// Qui utilise l'app (HUGO 30/11/2026) : photographe sur une piste (l'app de toujours) ou stand (le récap).
    case role(stand: Bool)
    /// Appli Comptoir (iPad ou iPhone + lecteur Zettle, HUGO 02/12/2026) : demande l'adresse et le jeton du serveur
    /// de vente réglés dans Groom Pix, pour n'avoir rien à régler sur l'iPad. Pas un photographe : rien d'autre ne lui est envoyé.
    case comptoir(appareil: String)
    /// Appli Comptoir : le lecteur Zettle a accepté le paiement de ce pack (renvoyé tant que le Mac n'a pas répondu
    /// `paiementEnregistre`). `recu` : numéro du reçu Zettle ; `carte` : carte masquée.
    case paiementComptoir(id: String, montant: Double, reference: String, recu: String, carte: String)
    /// Appli Comptoir : commande de l'admin payée EN ESPÈCES (aucun lien avec Zettle, HUGO 03/12/2026). Renvoyé tant
    /// que le Mac n'a pas répondu `paiementEnregistre`.
    case especesComptoir(id: String, montant: Double)
}

// MARK: - Mac → iPhone

public enum VersPiste: Codable, Sendable, Equatable {
    /// Le concours, les photographes connus et les pistes à choisir (écrans « Qui es-tu ? » et « Sur quelle piste ? »).
    case accueil(AccueilPiste)
    /// L'écran Direct de la piste choisie.
    case direct(DirectPiste)
    /// Les messages que cet iPhone doit voir (les 100 derniers).
    case messages([MessagePiste])
    /// Réponse à une recherche de client.
    case clients(texte: String, [ClientTrouve])
    /// Les commandes du concours en cours (les 200 dernières).
    case commandes([Commande])
    /// Thème choisi sur le Mac (« bleuOr » ou « graphite ») : l'iPhone prend le même.
    case theme(String)
    /// Le récap du stand (mode « Stand », HUGO 30/11/2026), envoyé seulement aux iPhone du stand.
    case stand(StandPiste)
    /// Version du Mac (envoyée après chaque « bonjour ») : `version` = LienPiste.version du Mac,
    /// `app` = version de l'app Mac (« 2026.11.30 · 42b201f »). Un iPhone plus ancien ignore ce message.
    case mac(version: Int, app: String)
    /// Réponse à `.comptoir` : le serveur de vente réglé dans Groom Pix (adresse vide : pas encore réglé).
    case serveurVente(adresse: String, jeton: String)
    /// Pour l'appli Comptoir : les packs du concours pas encore payés (envoyés dès que la liste change).
    case packsAEncaisser(liste: [PackAEncaisser])
    /// Réponse à `.paiementComptoir` : le paiement est écrit dans la commande (l'iPad arrête de le renvoyer).
    case paiementEnregistre(id: String)
    /// Pour l'appli Comptoir : son tableau de bord (chiffres du jour, stand en direct, tout le concours), dès qu'il change.
    case tableauComptoir(TableauComptoir)
    /// Pour l'appli Comptoir : paiements de commandes de l'admin encaissés mais pas encore écrits dans l'admin
    /// (le Mac réessaie tout seul). 0 : tout est noté.
    case attenteAdmin(nombre: Int)
}

/// Un pack à encaisser au comptoir, tel que l'appli Comptoir l'affiche (projet à part : forme gardée par VersionLienTests).
public struct PackAEncaisser: Codable, Sendable, Equatable {
    public var id: String
    public var client: String
    /// « QUARTZ, ULYSSE »
    public var chevaux: String
    public var prix: Double
    /// Qui l'a prise (« Mac », « Léa »).
    public var par: String
    /// « 14:05 »
    public var heure: String
    /// Vrai : commande de l'admin du stand (« admin-<numéro> »), payable en CB ou en espèces. nil : pack Groom Pix.
    public var serveur: Bool?

    public init(id: String, client: String, chevaux: String, prix: Double, par: String, heure: String, serveur: Bool? = nil) {
        self.serveur = serveur
        self.id = id
        self.client = client
        self.chevaux = chevaux
        self.prix = prix
        self.par = par
        self.heure = heure
    }

    public init(_ k: Commande) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        self.init(id: k.id, client: k.client, chevaux: k.chevaux.joined(separator: ", "), prix: k.prix,
                  par: k.par, heure: f.string(from: k.creeeLe))
    }

    /// Préfixe des identifiants des commandes de l'admin.
    public static let prefixeAdmin = "admin-"

    public init(_ c: LecteurAdminStand.CommandeAdmin) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        let jour = c.date.map { Calendar.current.isDateInToday($0) ? f.string(from: $0) : $0.formatted(.dateTime.day().month().hour().minute()) } ?? ""
        self.init(id: Self.prefixeAdmin + c.numero, client: c.client.isEmpty ? c.mail : c.client,
                  chevaux: "Commande n° \(c.numero)", prix: c.montant, par: "serveur", heure: jour, serveur: true)
    }
}

/// Le récap du stand sur l'iPhone : épreuves, équipe, alertes. Rien à régler, rien à trier : quelques Ko, envoyés
/// seulement quand quelque chose a changé.
public struct StandPiste: Codable, Sendable, Equatable {
    public struct Voyant: Codable, Sendable, Equatable, Identifiable {
        public var id: String { nom }
        public var nom: String
        /// vrai : vert, faux : rouge, nil : gris (pas réglé, rien à dire).
        public var ok: Bool?
        public var detail: String
        public init(nom: String, ok: Bool?, detail: String = "") { self.nom = nom; self.ok = ok; self.detail = detail }
    }

    public struct Epreuve: Codable, Sendable, Equatable, Identifiable {
        public var id: String { numero }
        public var numero: String            // « 07 »
        public var nom: String
        public var piste: String
        public var heure: String
        public var engages: Int
        public var partis: Int
        /// « aVenir », « enCours », « terminee »
        public var statut: String
        public var finEstimee: Double?
        public var photos: Int
        /// Couples passés sans photo (code, cavalier, cheval ; `photos` = heure de passage n'est pas transmise).
        public var sansPhoto: [CouplePiste]
        public init(numero: String, nom: String, piste: String, heure: String, engages: Int, partis: Int, statut: String,
                    finEstimee: Double?, photos: Int, sansPhoto: [CouplePiste]) {
            self.numero = numero; self.nom = nom; self.piste = piste; self.heure = heure; self.engages = engages
            self.partis = partis; self.statut = statut; self.finEstimee = finEstimee; self.photos = photos; self.sansPhoto = sansPhoto
        }
    }

    /// Une piste de l'équipe : qui y est, ses boîtiers, sa dernière photo.
    public struct Membre: Codable, Sendable, Equatable, Identifiable {
        public var id: String { piste + "|" + nom }
        public var nom: String
        public var piste: String
        public var boitiers: String           // « R5-A, R6-B »
        public var photos: Int
        public var derniere: Double?
        /// « ok », « code » (CHANGE TON CODE en cours), « silencieux » (rien depuis un moment pendant une épreuve),
        /// « absent » (personne de connecté sur cette piste)
        public var etat: String
        public init(nom: String, piste: String, boitiers: String, photos: Int, derniere: Double?, etat: String) {
            self.nom = nom; self.piste = piste; self.boitiers = boitiers; self.photos = photos; self.derniere = derniere; self.etat = etat
        }
    }

    public struct Alerte: Codable, Sendable, Equatable, Identifiable {
        public var id: String
        public var texte: String
        /// vrai : rouge (à régler tout de suite), faux : orange.
        public var grave: Bool
        public init(id: String, texte: String, grave: Bool) { self.id = id; self.texte = texte; self.grave = grave }
    }

    public var concours: String
    public var voyants: [Voyant]
    public var photos: Int
    public var aValider: Int
    public var epreuves: [Epreuve]
    public var equipe: [Membre]
    public var alertes: [Alerte]
    public var aRenvoyer: [PhotoARenvoyer]
    /// « Remise 07 : 12 photos dans Google Drive »
    public var remises: [String]
    /// En pause depuis (heure du Mac), nil : pas en pause.
    public var pauseDepuis: Double?

    public init(concours: String = "", voyants: [Voyant] = [], photos: Int = 0, aValider: Int = 0, epreuves: [Epreuve] = [],
                equipe: [Membre] = [], alertes: [Alerte] = [], aRenvoyer: [PhotoARenvoyer] = [], remises: [String] = [],
                pauseDepuis: Double? = nil) {
        self.concours = concours; self.voyants = voyants; self.photos = photos; self.aValider = aValider
        self.epreuves = epreuves; self.equipe = equipe; self.alertes = alertes; self.aRenvoyer = aRenvoyer
        self.remises = remises; self.pauseDepuis = pauseDepuis
    }

    public var sansPhoto: Int { epreuves.reduce(0) { $0 + $1.sansPhoto.count } }
}

public struct AccueilPiste: Codable, Sendable, Equatable {
    public struct Piste: Codable, Sendable, Equatable, Identifiable {
        public var id: String { nom }
        public var nom: String
        /// « Carrière herbe · #12 en piste », « Léa y est déjà »…
        public var info: String
        public init(nom: String, info: String) { self.nom = nom; self.info = info }
    }
    public var concours: String
    public var lieu: String
    public var photographes: [String]
    public var pistes: [Piste]
    public var heureMac: Double
    public init(concours: String, lieu: String, photographes: [String], pistes: [Piste], heureMac: Double) {
        self.concours = concours
        self.lieu = lieu
        self.photographes = photographes
        self.pistes = pistes
        self.heureMac = heureMac
    }
}

/// Un couple, tel qu'affiché sur l'iPhone.
public struct CouplePiste: Codable, Sendable, Equatable {
    public var code: String
    public var cavalier: String
    public var cheval: String
    /// Photos reçues sur le Mac pour ce code (précédent).
    public var photos: Int?
    public init(code: String, cavalier: String, cheval: String, photos: Int? = nil) {
        self.code = code
        self.cavalier = cavalier
        self.cheval = cheval
        self.photos = photos
    }
}

/// L'alerte plein écran « CHANGE TON CODE ».
public struct AlerteCodePiste: Codable, Sendable, Equatable, Hashable {
    public var boitier: String
    /// Code que portent encore les photos (« #11_41 »).
    public var ancien: String
    /// Code à mettre (« #12_01 »).
    public var attendu: String
    /// Photos déjà prises avec l'ancien code depuis le début de l'épreuve.
    public var photos: Int
    public init(boitier: String, ancien: String, attendu: String, photos: Int) {
        self.boitier = boitier
        self.ancien = ancien
        self.attendu = attendu
        self.photos = photos
    }
}

public struct PhotoARenvoyer: Codable, Sendable, Equatable, Identifiable {
    public var id: String { nom + boitier }
    /// Nom d'origine, celui du boîtier (« IMG_8812.JPG »).
    public var nom: String
    public var boitier: String
    public var heure: Double
    /// « arrivée incomplète », « illisible »…
    public var detail: String
    public init(nom: String, boitier: String, heure: Double, detail: String) {
        self.nom = nom
        self.boitier = boitier
        self.heure = heure
        self.detail = detail
    }
}

public struct DirectPiste: Codable, Sendable, Equatable {
    public var piste: String
    public var carriere: String
    public var chronoOK: Bool
    public var epreuve: String           // « 12 »
    public var nomEpreuve: String        // « Amateur 3 Préparatoire »
    public var partis: Int
    public var engages: Int
    public var finEstimee: Double?
    public var enPiste: CouplePiste?
    public var precedent: CouplePiste?
    public var suivant: CouplePiste?
    public var aRenvoyer: [PhotoARenvoyer]
    /// Noms des photos renvoyées et bien arrivées dans les 10 dernières minutes.
    public var bienArrivees: [String]
    public var mesPhotos: Int
    public var alerte: AlerteCodePiste?
    /// Petite info en bas (« #12_02 : aucune photo reçue »).
    public var info: String

    public init(piste: String, carriere: String = "", chronoOK: Bool = false, epreuve: String = "", nomEpreuve: String = "",
                partis: Int = 0, engages: Int = 0, finEstimee: Double? = nil, enPiste: CouplePiste? = nil,
                precedent: CouplePiste? = nil, suivant: CouplePiste? = nil, aRenvoyer: [PhotoARenvoyer] = [],
                bienArrivees: [String] = [], mesPhotos: Int = 0, alerte: AlerteCodePiste? = nil, info: String = "") {
        self.piste = piste
        self.carriere = carriere
        self.chronoOK = chronoOK
        self.epreuve = epreuve
        self.nomEpreuve = nomEpreuve
        self.partis = partis
        self.engages = engages
        self.finEstimee = finEstimee
        self.enPiste = enPiste
        self.precedent = precedent
        self.suivant = suivant
        self.aRenvoyer = aRenvoyer
        self.bienArrivees = bienArrivees
        self.mesPhotos = mesPhotos
        self.alerte = alerte
        self.info = info
    }
}

public struct MessagePiste: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var qui: String            // « Tom », « Stand »
    public var piste: String          // piste de l'auteur (vide pour le stand)
    public var texte: String
    public var heure: Double
    /// Vide : tout le monde. Sinon le nom du destinataire.
    public var pour: String
    /// Vrai : bouton INCIDENT (le Mac propose « Voir les photos de ce moment »).
    public var incident: Bool

    public init(id: String = UUID().uuidString, qui: String, piste: String, texte: String, heure: Double,
                pour: String = "", incident: Bool = false) {
        self.id = id
        self.qui = qui
        self.piste = piste
        self.texte = texte
        self.heure = heure
        self.pour = pour
        self.incident = incident
    }

    /// Ce message est-il pour cette personne ?
    public func pourPersonne(_ nom: String) -> Bool {
        pour.isEmpty || pour == nom || qui == nom
    }
}

// MARK: - Une ligne de JSON par message

/// Découpe le flux reçu en messages (une ligne de JSON chacun).
public struct Trames {
    private var tampon = Data()
    public init() {}

    public static func encoder<T: Encodable>(_ v: T) -> Data? {
        guard var d = try? JSONEncoder().encode(v) else { return nil }
        d.append(0x0A)
        return d
    }

    /// Ajoute ce qui vient d'arriver ; rend les messages complets. Une ligne illisible est ignorée.
    public mutating func recevoir<T: Decodable>(_ d: Data, comme: T.Type) -> [T] {
        tampon.append(d)
        var sortie: [T] = []
        while let i = tampon.firstIndex(of: 0x0A) {
            let ligne = tampon[tampon.startIndex..<i]
            tampon.removeSubrange(tampon.startIndex...i)
            if let v = try? JSONDecoder().decode(T.self, from: ligne) { sortie.append(v) }
        }
        if tampon.count > 1_000_000 { tampon.removeAll() }    // jamais de ligne aussi longue : flux abîmé
        return sortie
    }
}

// MARK: - Écran verrouillé de l'iPhone (Live Activity)

/// Ce que montre le bloc Groom Pix sur l'écran verrouillé et dans la Dynamic Island.
/// Envoyé par le Mac au service d'Apple : court (Apple refuse plus de 4 Ko).
public struct EcranVerrouille: Codable, Sendable, Hashable {
    public var piste: String
    public var epreuve: String          // « 12 »
    public var nomEpreuve: String
    public var partis: Int
    public var engages: Int
    public var finEstimee: Double?
    public var code: String             // code du couple en piste, « #12_45 »
    public var cavalier: String
    public var cheval: String
    public var suivant: String          // « Cavalier · Cheval »
    /// Code à mettre quand l'alerte « CHANGE TON CODE » est levée.
    public var alerte: String?
    public var aRenvoyer: Int
    public var chronoOK: Bool

    public init(piste: String, epreuve: String = "", nomEpreuve: String = "", partis: Int = 0, engages: Int = 0,
                finEstimee: Double? = nil, code: String = "", cavalier: String = "", cheval: String = "",
                suivant: String = "", alerte: String? = nil, aRenvoyer: Int = 0, chronoOK: Bool = false) {
        self.piste = piste
        self.epreuve = epreuve
        self.nomEpreuve = nomEpreuve
        self.partis = partis
        self.engages = engages
        self.finEstimee = finEstimee
        self.code = code
        self.cavalier = cavalier
        self.cheval = cheval
        self.suivant = suivant
        self.alerte = alerte
        self.aRenvoyer = aRenvoyer
        self.chronoOK = chronoOK
    }

    public init(_ d: DirectPiste) {
        self.init(piste: d.piste, epreuve: d.epreuve, nomEpreuve: String(d.nomEpreuve.prefix(60)),
                  partis: d.partis, engages: d.engages, finEstimee: d.finEstimee,
                  code: d.enPiste?.code ?? "", cavalier: String((d.enPiste?.cavalier ?? "").prefix(50)),
                  cheval: String((d.enPiste?.cheval ?? "").prefix(50)),
                  suivant: d.suivant.map { String("\($0.cavalier) · \($0.cheval)".prefix(80)) } ?? "",
                  alerte: d.alerte?.attendu, aRenvoyer: d.aRenvoyer.count, chronoOK: d.chronoOK)
    }

    /// Avancement de l'épreuve, de 0 à 1.
    public var avancement: Double { engages > 0 ? min(max(Double(partis) / Double(engages), 0), 1) : 0 }
}

/// Le tableau de bord de l'appli Comptoir (iPad, HUGO 02/12/2026, maquette validée) : les chiffres du jour,
/// le stand en direct (épreuves, tri, équipe, alertes) et les chiffres de tout le concours. Lecture seule.
/// Forme simple (lue à la main par l'appli Comptoir, projet à part ; gardée par VersionLienTests).
public struct TableauComptoir: Codable, Sendable, Equatable {
    public struct Chiffres: Codable, Sendable, Equatable {
        public var packs: Int
        public var chevaux: Int
        public var total: Double
        public var payeCarte: Double
        public var packsCarte: Int
        public var payeEspeces: Double
        public var reste: Double
        public var packsReste: Int
        public var panierMoyen: Double
        public init(packs: Int = 0, chevaux: Int = 0, total: Double = 0, payeCarte: Double = 0, packsCarte: Int = 0,
                    payeEspeces: Double = 0, reste: Double = 0, packsReste: Int = 0, panierMoyen: Double = 0) {
            self.packs = packs; self.chevaux = chevaux; self.total = total; self.payeCarte = payeCarte
            self.packsCarte = packsCarte; self.payeEspeces = payeEspeces; self.reste = reste
            self.packsReste = packsReste; self.panierMoyen = panierMoyen
        }

        /// Chiffres d'une liste de ventes (annulées et ORGA à part).
        public static func de(_ v: [VenteNoire]) -> Chiffres {
            let ok = v.filter { !$0.annulee && $0.paiement != .orga }
            let c = StatsNoires.chiffres(v)
            return Chiffres(packs: ok.count, chevaux: ok.reduce(0) { $0 + max(1, $1.chevaux.count) }, total: c.total,
                            payeCarte: c.payeCB, packsCarte: ok.filter { $0.paye && $0.paiement == .cb }.count,
                            payeEspeces: c.payeES, reste: c.reste, packsReste: c.nbReste, panierMoyen: c.panierMoyen)
        }
    }
    public struct Epreuve: Codable, Sendable, Equatable {
        public var numero: String
        public var nom: String
        public var piste: String
        public var engages: Int
        public var partis: Int
        /// « aVenir », « enCours »
        public var statut: String
        /// « 17:25 » (fin estimée) ou « 17:45 » (départ), vide si inconnu.
        public var heure: String
        public init(numero: String, nom: String, piste: String, engages: Int, partis: Int, statut: String, heure: String) {
            self.numero = numero; self.nom = nom; self.piste = piste; self.engages = engages; self.partis = partis
            self.statut = statut; self.heure = heure
        }
    }
    public struct Membre: Codable, Sendable, Equatable {
        public var nom: String
        public var piste: String
        public var boitiers: String
        public var photos: Int
        /// « ok », « code », « silencieux », « absent »
        public var etat: String
        public init(nom: String, piste: String, boitiers: String, photos: Int, etat: String) {
            self.nom = nom; self.piste = piste; self.boitiers = boitiers; self.photos = photos; self.etat = etat
        }
    }
    public struct Alerte: Codable, Sendable, Equatable {
        public var texte: String
        public var grave: Bool
        public init(texte: String, grave: Bool) { self.texte = texte; self.grave = grave }
    }

    /// L'encart du stand (HUGO 02/12/2026) : quatre anneaux en NOMBRES (jamais d'euros) et l'objectif du concours.
    public struct Anneaux: Codable, Sendable, Equatable {
        /// Packs vendus (hors annulés et ORGA), payés par carte, payés en espèces, pris par l'organisateur.
        public var packs: Int
        public var cb: Int
        public var es: Int
        public var orga: Int
        /// Objectif du concours en packs (0 : pas fixé, les anneaux se remplissent sur le plus grand nombre).
        public var objectif: Int
        public init(packs: Int = 0, cb: Int = 0, es: Int = 0, orga: Int = 0, objectif: Int = 0) {
            self.packs = packs; self.cb = cb; self.es = es; self.orga = orga; self.objectif = objectif
        }

        /// Ventes de tout le concours → anneaux.
        public static func de(_ v: [VenteNoire], objectif: Int) -> Anneaux {
            let vivantes = v.filter { !$0.annulee }
            let ok = vivantes.filter { $0.paiement != .orga }
            return Anneaux(packs: ok.count, cb: ok.filter { $0.paye && $0.paiement == .cb }.count,
                           es: ok.filter { $0.paye && $0.paiement == .es }.count,
                           orga: vivantes.filter { $0.paiement == .orga }.count, objectif: max(0, objectif))
        }

        /// Part de l'objectif atteinte (0…1+) ; sans objectif : nil.
        public var avancement: Double? { objectif > 0 ? Double(packs) / Double(objectif) : nil }
    }

    public var concours: String
    /// « du 30 novembre au 2 décembre »
    public var periode: String
    public var jour: Chiffres
    public var toutConcours: Chiffres
    public var photos: Int
    public var aTrier: Int
    public var sansPhoto: Int
    public var epreuves: [Epreuve]
    public var equipe: [Membre]
    public var alertes: [Alerte]
    /// Absent chez un Mac d'avant le 02/12 au soir (l'iPad garde alors l'ancien tableau).
    public var anneaux: Anneaux?

    public init(concours: String, periode: String, jour: Chiffres, toutConcours: Chiffres, photos: Int, aTrier: Int,
                sansPhoto: Int, epreuves: [Epreuve], equipe: [Membre], alertes: [Alerte], anneaux: Anneaux? = nil) {
        self.concours = concours; self.periode = periode; self.jour = jour; self.toutConcours = toutConcours
        self.photos = photos; self.aTrier = aTrier; self.sansPhoto = sansPhoto; self.epreuves = epreuves
        self.equipe = equipe; self.alertes = alertes; self.anneaux = anneaux
    }

    /// Fait depuis les ventes du concours (packs + admin) et l'état du stand. Épreuves : en cours puis à venir (6 au plus).
    public static func fabriquer(ventes: [VenteNoire], stand: StandPiste?, objectif: Int = 0, maintenant: Date = Date(),
                                 calendrier: Calendar = .current) -> TableauComptoir {
        let duJour = ventes.filter { calendrier.isDate($0.date, inSameDayAs: maintenant) }
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "d MMMM"
        var periode = ""
        if let a = ventes.map(\.date).min() {
            periode = calendrier.isDate(a, inSameDayAs: maintenant) ? "aujourd'hui" : "du \(f.string(from: a)) au \(f.string(from: maintenant))"
        }
        let h = DateFormatter()
        h.dateFormat = "HH:mm"
        let eps = (stand?.epreuves ?? []).filter { $0.statut != "terminee" }
            .sorted { ($0.statut == "enCours" ? 0 : 1, $0.heure) < ($1.statut == "enCours" ? 0 : 1, $1.heure) }
            .prefix(6)
            .map { e in
                Epreuve(numero: e.numero, nom: e.nom, piste: e.piste, engages: e.engages, partis: e.partis, statut: e.statut,
                        heure: e.statut == "enCours" ? (e.finEstimee.map { h.string(from: Date(timeIntervalSince1970: $0)) } ?? "") : e.heure)
            }
        return TableauComptoir(concours: stand?.concours ?? (ventes.first?.nomConcours ?? ""), periode: periode,
                               jour: .de(duJour), toutConcours: .de(ventes),
                               photos: stand?.photos ?? 0, aTrier: stand?.aValider ?? 0, sansPhoto: stand?.sansPhoto ?? 0,
                               epreuves: Array(eps),
                               equipe: (stand?.equipe ?? []).map { Membre(nom: $0.nom, piste: $0.piste, boitiers: $0.boitiers, photos: $0.photos, etat: $0.etat) },
                               alertes: (stand?.alertes ?? []).prefix(5).map { Alerte(texte: $0.texte, grave: $0.grave) },
                               anneaux: .de(ventes, objectif: objectif))
    }
}
