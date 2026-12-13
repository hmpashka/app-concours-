import Foundation
import TriPhotoCommun
import TriPhotoMoteur

/// Écrit la boîte noire dans iCloud, depuis n'importe quel fil (journal technique, minuterie) :
/// « Tri-photo Listings/Boîte noire/<concours>/<remorque>/ » :
/// - concours.json : nom, premier et dernier signe de vie ;
/// - evenements-<jour>.jsonl : une ligne par événement (le journal technique, en entier) ;
/// - instantanes-<jour>.jsonl : l'état du stand toutes les 5 min, quand il a changé (photos, épreuves, équipe) ;
/// - ventes-admin.json : les commandes de l'admin du stand lues pendant ce concours.
/// Quelques Ko par journée. Rien n'est jamais effacé.
final class EcrivainBoiteNoire: @unchecked Sendable {
    private let file = DispatchQueue(label: "groompix.boite-noire", qos: .utility)
    private var dossier: URL?
    private var remorque = ""
    private var dernierInstantane: InstantaneNoir?
    private var concoursNoir: ConcoursNoir?
    private let jour: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f }()

    static func dossier(racine: URL, concours: String, remorque: String) -> URL {
        racine.appendingPathComponent(NomDossier.nettoyer(concours.isEmpty ? "sans-concours" : concours), isDirectory: true)
            .appendingPathComponent(NomDossier.nettoyer(remorque.isEmpty ? "Stand" : remorque), isDirectory: true)
    }

    private static let encodeur: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }()

    /// Concours et remorque en cours (au démarrage du tri, au changement de réseau).
    func regler(racine: URL, concours: String, nom: String, remorque: String) {
        file.async {
            let d = Self.dossier(racine: racine, concours: concours, remorque: remorque)
            if d != self.dossier { self.dernierInstantane = nil }
            self.dossier = d
            self.remorque = remorque
            let u = d.appendingPathComponent("concours.json")
            let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
            var c = (try? Data(contentsOf: u)).flatMap { try? dec.decode(ConcoursNoir.self, from: $0) }
                ?? ConcoursNoir(concours: concours, nom: nom, remorque: remorque, debut: Date(), fin: Date())
            if !nom.isEmpty { c.nom = nom }
            self.concoursNoir = c
            self.ecrireConcours()
        }
    }

    var debutConcours: Date? { file.sync { concoursNoir?.debut } }

    private func ecrireConcours() {
        guard let d = dossier, var c = concoursNoir else { return }
        c.fin = Date()
        concoursNoir = c
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        try? Self.encodeur.encode(c).write(to: d.appendingPathComponent("concours.json"), options: .atomic)
    }

    private func ajouter<T: Encodable>(_ v: T, fichier: String) {
        guard let d = dossier, var data = try? Self.encodeur.encode(v) else { return }
        data.append(0x0A)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        let u = d.appendingPathComponent(fichier)
        if let h = try? FileHandle(forWritingTo: u) {
            defer { try? h.close() }
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: data)
        } else {
            try? data.write(to: u)
        }
    }

    func evenement(_ date: Date, _ sujet: String, _ texte: String) {
        file.async {
            self.ajouter(EvenementNoir(date: date, remorque: self.remorque, sujet: sujet, texte: texte),
                         fichier: "evenements-\(self.jour.string(from: date)).jsonl")
        }
    }

    /// Gardé seulement s'il a changé depuis le dernier (sinon : seul « dernier signe de vie » avance).
    func instantane(_ s: StandPiste) {
        file.async {
            let i = InstantaneNoir.depuis(s, remorque: self.remorque)
            if !i.memeQue(self.dernierInstantane) {
                self.dernierInstantane = i
                self.ajouter(i, fichier: "instantanes-\(self.jour.string(from: i.date)).jsonl")
            }
            self.ecrireConcours()
        }
    }

    /// Les commandes de l'admin lues pendant ce concours : celles déjà gardées sont mises à jour, aucune n'est perdue.
    func ventesAdmin(_ v: [VenteNoire]) {
        file.async {
            guard let d = self.dossier else { return }
            Self.fusionner(v, dans: d)
        }
    }

    private static func fusionner(_ v: [VenteNoire], dans d: URL) {
        let u = d.appendingPathComponent("ventes-admin.json")
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        var toutes = Dictionary(((try? Data(contentsOf: u)).flatMap { try? dec.decode([VenteNoire].self, from: $0) } ?? [])
            .map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let avant = toutes
        for x in v { toutes[x.id] = x }
        guard toutes != avant else { return }
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        try? encodeur.encode(toutes.values.sorted { $0.date < $1.date }).write(to: u, options: .atomic)
    }

    /// concours.json d'un concours repris : créé, ou élargi aux dates trouvées (le nom d'un listing l'emporte).
    private static func elargir(_ d: URL, concours: String, nom: String, remorque: String, dates: [Date], listing: Bool) {
        guard let mini = dates.min(), let maxi = dates.max() else { return }
        let u = d.appendingPathComponent("concours.json")
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        var c = (try? Data(contentsOf: u)).flatMap { try? dec.decode(ConcoursNoir.self, from: $0) }
            ?? ConcoursNoir(concours: concours, nom: nom, remorque: remorque, debut: mini, fin: maxi)
        c.debut = min(c.debut, mini)
        c.fin = max(c.fin, maxi)
        if c.nom.isEmpty || listing { c.nom = nom }
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        try? encodeur.encode(c).write(to: u, options: .atomic)
    }

    /// Reprise de l'historique (HUGO 02/12/2026) : les commandes de l'admin rangées par concours (fusionnées, jamais
    /// perdues), et les anciens journaux techniques réécrits dans « evenements-import-<jour>.jsonl ».
    /// Refaire la reprise ne double rien.
    func reprendre(racine: URL, remorque: String, ventes: [VenteNoire],
                   journaux: [(cible: HistoriqueNoir.Cible, jour: Date, evenements: [EvenementNoir])],
                   fini: @escaping @Sendable () -> Void) {
        file.async {
            for (concours, vs) in Dictionary(grouping: ventes, by: \.concours) {
                let d = Self.dossier(racine: racine, concours: concours, remorque: remorque)
                Self.fusionner(vs, dans: d)
                Self.elargir(d, concours: concours, nom: vs[0].nomConcours, remorque: remorque, dates: vs.map(\.date),
                             listing: !concours.hasPrefix("week-end-"))
            }
            for j in journaux where !j.evenements.isEmpty {
                let d = Self.dossier(racine: racine, concours: j.cible.concours, remorque: remorque)
                let lignes = j.evenements.compactMap { try? Self.encodeur.encode($0) }
                var data = Data()
                for l in lignes { data.append(l); data.append(0x0A) }
                try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
                try? data.write(to: d.appendingPathComponent("evenements-import-\(self.jour.string(from: j.jour)).jsonl"), options: .atomic)
                Self.elargir(d, concours: j.cible.concours, nom: j.cible.nom, remorque: remorque,
                             dates: j.evenements.map(\.date), listing: j.cible.listing)
            }
            fini()
        }
    }
}

/// La boîte noire vue depuis l'écran : tous les concours de toutes les remorques, relus depuis iCloud.
@MainActor
final class BoiteNoire: ObservableObject {
    @Published private(set) var concours: [ConcoursNoir] = []
    @Published private(set) var ventesAdmin: [VenteNoire] = []
    /// État de la lecture de l'admin du stand (« Lu à 14:05 · 41 commandes », « injoignable… »).
    @Published private(set) var etatAdmin = ""
    @Published private(set) var champsAdmin: [String] = []
    /// État de la reprise de l'historique.
    @Published private(set) var etatReprise = ""
    /// Objectif de chaque concours en packs (« <concours>/objectif.json », commun aux remorques).
    @Published private(set) var objectifs: [String: Int] = [:]
    /// Objectif de chiffre d'affaires du week-end, en euros (HUGO 03/12/2026) ; caché par le code des chiffres.
    @Published private(set) var objectifsCA: [String: Double] = [:]

    private struct ObjectifNoir: Codable { var concours: String; var packs: Int; var euros: Double? }
    let ecrivain = EcrivainBoiteNoire()
    private(set) var racine: URL
    private var suivi: Task<Void, Never>?

    init(racine: URL) { self.racine = racine }

    /// Noms d'un même point de vente (« Mac mini REMORQUE 1 » → « GROSSE BERTHA ») : le Mac range sous son propre
    /// nom quand son UDM n'est pas reconnu. Fichier commun « alias-remorques.json » à la racine de la boîte noire.
    private(set) var alias: [String: String] = [:]
    /// Nom affiché → noms réels des dossiers (pour relire événements et instantanés de tous les noms).
    private var nomsReels: [String: Set<String>] = [:]
    private var aliasNotes: Set<String> = []
    private var fichierAlias: URL { racine.appendingPathComponent("alias-remorques.json") }

    func noterAlias(_ mac: String, _ udm: String) {
        let cle = mac + "→" + udm
        guard !aliasNotes.contains(cle) else { return }
        aliasNotes.insert(cle)
        // hors du dessin de l'écran (appelé depuis nomRemorque)
        Task { @MainActor in
            var a = (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: self.fichierAlias))) ?? [:]
            guard a[mac] != udm else { return }
            a[mac] = udm
            try? FileManager.default.createDirectory(at: self.racine, withIntermediateDirectories: true)
            if let d = try? JSONEncoder().encode(a) { try? d.write(to: self.fichierAlias, options: .atomic) }
            self.relire()
        }
    }

    /// Nom du point de vente pour un nom de remorque (suit les alias, sans boucle).
    func pointDeVente(_ r: String) -> String {
        var n = r, vus: Set<String> = []
        while let a = alias[n], !vus.contains(a) { vus.insert(n); n = a }
        return n
    }

    func changerRacine(_ r: URL) {
        racine = r
        relire()
    }

    private func lireJSON<T: Decodable>(_ type: T.Type, _ u: URL) -> T? {
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return (try? Data(contentsOf: u)).flatMap { try? dec.decode(T.self, from: $0) }
    }

    /// Relit la liste des concours et toutes les commandes de l'admin (petits fichiers).
    func relire() {
        let fm = FileManager.default
        var cs: [ConcoursNoir] = []
        var vs: [VenteNoire] = []
        var obj: [String: Int] = [:]
        var objCA: [String: Double] = [:]
        if let e = fm.enumerator(at: racine, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for case let u as URL in e {
                switch u.lastPathComponent {
                case "concours.json": if let c = lireJSON(ConcoursNoir.self, u) { cs.append(c) }
                case "ventes-admin.json": vs += lireJSON([VenteNoire].self, u) ?? []
                case "objectif.json": if let o = lireJSON(ObjectifNoir.self, u) { obj[o.concours] = o.packs; objCA[o.concours] = o.euros ?? 0 }
                default: break
                }
            }
        }
        // fichiers encore dans le nuage : on les demande, ils seront là à la prochaine relecture
        if let e = fm.enumerator(at: racine, includingPropertiesForKeys: nil, options: []) {
            for case let u as URL in e where u.lastPathComponent.hasSuffix(".icloud") {
                let vrai = u.deletingLastPathComponent().appendingPathComponent(String(u.lastPathComponent.dropFirst().dropLast(7)))
                try? fm.startDownloadingUbiquitousItem(at: vrai)
            }
        }
        alias = (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: fichierAlias))) ?? [:]
        // Deviné aussi : deux noms qui ont lu les MÊMES commandes de l'admin (même n°, même minute, au moins 3)
        // sont le même point de vente. On garde le nom d'un UDM connu, sinon le premier dans l'ordre.
        let udms = Set(StandsUniFi.partages.udms.map(\.nom))
        var parCommande: [String: Set<String>] = [:]
        for v in vs where v.source == .admin && !v.numeroAdmin.isEmpty && !v.remorque.isEmpty {
            parCommande[v.numeroAdmin + "|" + String(Int(v.date.timeIntervalSince1970 / 60)), default: []].insert(v.remorque)
        }
        var paires: [[String]: Int] = [:]
        for noms in parCommande.values where noms.count == 2 { paires[noms.sorted(), default: 0] += 1 }
        for (p, n) in paires where n >= 3 {
            let a = pointDeVente(p[0]), b = pointDeVente(p[1])
            guard a != b else { continue }
            let garde = udms.contains(b) && !udms.contains(a) ? b : a
            alias[garde == a ? b : a] = garde
        }
        // même point de vente sous deux noms : un seul concours, une seule remorque
        var reels: [String: Set<String>] = [:]
        var parId: [String: ConcoursNoir] = [:]
        for var c in cs {
            let p = pointDeVente(c.remorque)
            reels[p, default: [p]].insert(c.remorque)
            c.remorque = p
            if var a = parId[c.id] {
                a.debut = min(a.debut, c.debut); a.fin = max(a.fin, c.fin)
                parId[c.id] = a
            } else { parId[c.id] = c }
        }
        vs = vs.map { v in
            var v = v
            let p = pointDeVente(v.remorque)
            if p != v.remorque { reels[p, default: [p]].insert(v.remorque); v.remorque = p }
            return v
        }
        nomsReels = reels
        cs = Array(parId.values)
        concours = cs.sorted { $0.debut > $1.debut }
        objectifs = obj
        objectifsCA = objCA
        // une commande reprise de l'historique (rangée par week-end) puis lue pendant son concours : on garde la
        // version rangée dans le vrai concours
        var parIdV: [String: VenteNoire] = [:]
        for v in vs {
            if let a = parIdV[v.id], !a.concours.hasPrefix("week-end-"), v.concours.hasPrefix("week-end-") { continue }
            parIdV[v.id] = v
        }
        ventesAdmin = Self.sansDoubles(Array(parIdV.values))
    }

    /// La même commande de l'admin lue sous deux noms de remorque (HUGO 07/12/2026 : tout compté en double au
    /// concours du 06/12, « BERTHA » et « Mac mini REMORQUE 1 ») : le Mac prenait le nom de l'UDM, ou son propre nom
    /// quand l'UDM n'était pas reconnu. Même n° admin + même heure de création (à la minute) =
    /// même commande : on n'en garde qu'une (celle rangée dans le vrai concours, puis la payée).
    static func sansDoubles(_ vs: [VenteNoire]) -> [VenteNoire] {
        var gardees: [String: VenteNoire] = [:]
        var autres: [VenteNoire] = []
        for v in vs {
            guard v.source == .admin, !v.numeroAdmin.isEmpty else { autres.append(v); continue }
            let cle = v.numeroAdmin + "|" + String(Int(v.date.timeIntervalSince1970 / 60))
            if let a = gardees[cle] {
                let semaineV = v.concours.hasPrefix("week-end-"), semaineA = a.concours.hasPrefix("week-end-")
                let mieux = (semaineA && !semaineV)
                    || (semaineA == semaineV && ((v.paye && !a.paye) || (v.paye == a.paye && v.remorque < a.remorque && !v.remorque.isEmpty)))
                if mieux { gardees[cle] = v }
            } else {
                gardees[cle] = v
            }
        }
        return autres + Array(gardees.values)
    }

    /// Fixe l'objectif d'un concours (0 : pas d'objectif). Écrit tout de suite, l'iPad le reçoit au tour suivant.
    func fixerObjectif(concours c: String, packs: Int) {
        guard !c.isEmpty else { return }
        objectifs[c] = max(0, packs)
        ecrireObjectif(c)
    }

    /// Fixe l'objectif de chiffre d'affaires du week-end (0 : pas d'objectif).
    func fixerObjectifCA(concours c: String, euros: Double) {
        guard !c.isEmpty else { return }
        objectifsCA[c] = max(0, euros)
        ecrireObjectif(c)
    }

    private func ecrireObjectif(_ c: String) {
        let d = racine.appendingPathComponent(NomDossier.nettoyer(c), isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        let o = ObjectifNoir(concours: c, packs: objectifs[c] ?? 0, euros: (objectifsCA[c] ?? 0) > 0 ? objectifsCA[c] : nil)
        try? JSONEncoder().encode(o).write(to: d.appendingPathComponent("objectif.json"), options: .atomic)
    }

    /// Objectif de CA proposé : le chiffre du dernier concours du même nom.
    func objectifCAPropose(concours c: String, nom: String, ventes: [VenteNoire]) -> Double? {
        let n = Commandes.normaliser(nom)
        guard !n.isEmpty else { return nil }
        guard let avant = concours.filter({ $0.concours != c && Commandes.normaliser($0.nom) == n }).max(by: { $0.debut < $1.debut }) else { return nil }
        let total = StatsNoires.chiffres(ventes.filter { $0.concours == avant.concours }).total
        return total > 0 ? total.rounded() : nil
    }

    /// Objectif proposé : les packs vendus au dernier concours du même nom (l'an dernier en général).
    func objectifPropose(concours c: String, nom: String, ventes: [VenteNoire]) -> Int? {
        let n = Commandes.normaliser(nom)
        guard !n.isEmpty else { return nil }
        let memes = concours.filter { $0.concours != c && Commandes.normaliser($0.nom) == n }.sorted { $0.debut > $1.debut }
        guard let avant = memes.first else { return nil }
        let packs = TableauComptoir.Anneaux.de(ventes.filter { $0.concours == avant.concours }, objectif: 0).packs
        return packs > 0 ? packs : nil
    }

    /// Reprise de tout l'historique : commandes de l'admin du stand (si réglé et joignable) et anciens journaux
    /// techniques de ce Mac. Renvoie le texte à afficher.
    @discardableResult
    func reprendreHistorique(_ etat: Etat) async -> String {
        etatReprise = "Reprise en cours…"
        let remorque = etat.nomRemorque
        let listings = etat.archives.listings
        var ventes: [VenteNoire] = []
        var avertissement = ""
        if let client = ClientAdminStand(adresse: etat.reglages.adresseAdminStand, identifiant: etat.reglages.identifiantAdminStand,
                                         motDePasse: etat.motDePasseAdminStand) {
            etatReprise = "Lecture de tout l'historique de l'admin…"
            do {
                let (t, s, p) = try await client.toutLire()
                ventes = HistoriqueNoir.ventes(parStatut: s, parPaiement: p, tout: t, listings: listings, remorque: remorque)
                champsAdmin = LecteurAdminStand.champs(Array(t.prefix(20)))
                if t.isEmpty {
                    avertissement = "L'admin a répondu mais son export est vide (le compte « \(etat.reglages.identifiantAdminStand) » a-t-il le droit d'exporter les commandes ?). "
                } else if ventes.isEmpty {
                    avertissement = "\(t.count) lignes lues dans l'admin mais aucune commande reconnue. Colonnes vues : \(champsAdmin.joined(separator: ", ")). "
                } else {
                    avertissement = "\(t.count) lignes lues dans l'admin. "
                }
            } catch {
                avertissement = "Admin : \(error.localizedDescription). "
            }
        } else {
            avertissement = "Admin du stand pas réglé (Réglages 9) : seuls les journaux sont repris. "
        }
        // anciens journaux techniques de ce Mac : seulement les jours de concours (listing ou ventes ce jour-là)
        let joursVentes = Set(ventes.map { Calendar.current.startOfDay(for: $0.date) })
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        var journaux: [(cible: HistoriqueNoir.Cible, jour: Date, evenements: [EvenementNoir])] = []
        for u in JournalTechnique.partage.fichiers() {
            let nom = u.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "journal-technique-", with: "")
            guard let jour = f.date(from: nom), let texte = try? String(contentsOf: u, encoding: .utf8) else { continue }
            let c = HistoriqueNoir.cible(jour, listings: listings)
            guard c.listing || joursVentes.contains(jour) else { continue }
            journaux.append((c, jour, HistoriqueNoir.evenements(journal: texte, jour: jour, remorque: remorque)))
        }
        let racine = self.racine
        await withCheckedContinuation { (suite: CheckedContinuation<Void, Never>) in
            ecrivain.reprendre(racine: racine, remorque: remorque, ventes: ventes, journaux: journaux) { suite.resume() }
        }
        relire()
        let n = Set(ventes.map(\.concours)).union(journaux.map { $0.cible.concours }).count
        etatReprise = avertissement + "Repris : \(ventes.count) commande\(ventes.count > 1 ? "s" : "") de l'admin et \(journaux.count) journée\(journaux.count > 1 ? "s" : "") de journal, rangées dans \(n) concours (remorque « \(remorque) »)."
        JournalTechnique.partage.noter("Boîte noire", etatReprise)
        return etatReprise
    }

    private func lignes<T: Decodable>(_ type: T.Type, prefixe: String, concours c: String, remorques: [String]) -> [T] {
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        var r: [T] = []
        let tous = Set(remorques.flatMap { nomsReels[$0].map(Array.init) ?? [$0] })
        for rem in tous {
            let d = EcrivainBoiteNoire.dossier(racine: racine, concours: c, remorque: rem)
            let fichiers = ((try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.lastPathComponent.hasPrefix(prefixe) && $0.pathExtension == "jsonl" }
            for f in fichiers {
                guard let t = try? String(contentsOf: f, encoding: .utf8) else { continue }
                for l in t.split(separator: "\n") {
                    if let x = try? dec.decode(T.self, from: Data(l.utf8)) { r.append(x) }
                }
            }
        }
        return r
    }

    func evenements(concours c: String, remorques: [String]) -> [EvenementNoir] {
        lignes(EvenementNoir.self, prefixe: "evenements-", concours: c, remorques: remorques).sorted { $0.date > $1.date }
    }

    func instantanes(concours c: String, remorques: [String]) -> [InstantaneNoir] {
        lignes(InstantaneNoir.self, prefixe: "instantanes-", concours: c, remorques: remorques).sorted { $0.date < $1.date }
    }

    // MARK: - Admin du stand

    /// Lit l'admin toutes les 5 minutes pendant le concours (LAN du stand seulement, lecture seule).
    func suivreAdmin(_ etat: Etat) {
        suivi?.cancel()
        suivi = Task { [weak self, weak etat] in
            while !Task.isCancelled {
                guard let self, let etat else { return }
                await self.lireAdmin(etat)
                try? await Task.sleep(nanoseconds: 300 * 1_000_000_000)
            }
        }
    }

    /// Un tour de lecture ; renvoie le texte affiché (aussi pour le bouton « Tester » des réglages).
    @discardableResult
    func lireAdmin(_ etat: Etat) async -> String {
        guard let client = ClientAdminStand(adresse: etat.reglages.adresseAdminStand, identifiant: etat.reglages.identifiantAdminStand,
                                            motDePasse: etat.motDePasseAdminStand) else {
            etatAdmin = etat.reglages.adresseAdminStand.isEmpty ? "" : "Mot de passe du compte à saisir"
            return etatAdmin
        }
        let concours = etat.idConcours
        let nom = etat.reglages.nomConcours
        let remorque = etat.nomRemorque
        let depuis = ecrivain.debutConcours.map { Calendar.current.startOfDay(for: $0) } ?? Calendar.current.startOfDay(for: Date())
        do {
            let (t, s, p) = try await client.toutLire()
            let v = LecteurAdminStand.ventes(parStatut: s, parPaiement: p, tout: t, depuis: depuis, concours: concours,
                                             nomConcours: nom, remorque: remorque)
            champsAdmin = LecteurAdminStand.champs(Array(t.prefix(20)))
            ecrivain.ventesAdmin(v)
            let f = DateFormatter(); f.dateFormat = "HH:mm"
            etatAdmin = "Lu à \(f.string(from: Date())) · \(v.count) commande\(v.count > 1 ? "s" : "") depuis le début du concours"
            JournalTechnique.partage.suivre("Admin du stand", "")
            relire()
        } catch {
            etatAdmin = error.localizedDescription
            JournalTechnique.partage.suivre("Admin du stand", error.localizedDescription)
        }
        return etatAdmin
    }
}

// MARK: - Branchement dans l'état de l'app

extension Etat {
    nonisolated static func dossierBoiteNoire(_ r: ReglagesConcours) -> URL {
        dossierListings(r).appendingPathComponent("Boîte noire", isDirectory: true)
    }

    /// La remorque où ce Mac est branché : le nom de l'UDM reconnu (« Remorque A »), sinon le nom du Mac.
    var nomRemorque: String {
        let d = UserDefaults.standard
        if let u = StandsUniFi.partages.udmIci?.nom, !u.isEmpty {
            if d.string(forKey: "derniereRemorque") != u { d.set(u, forKey: "derniereRemorque") }
            // le nom de ce Mac et celui de son UDM = le même point de vente (HUGO 07/12/2026)
            if let mac = Host.current().localizedName, !mac.isEmpty, mac != u { boiteNoire.noterAlias(mac, u) }
            let t = Date().timeIntervalSince1970
            if t - d.double(forKey: "derniereRemorqueVue") > 600 { d.set(t, forKey: "derniereRemorqueVue") }
            return u
        }
        // UDM pas (encore) reconnu : on garde la remorque (l'UDM) vue dans les 3 derniers jours (un week-end de
        // concours), pour ne pas ranger les mêmes commandes sous deux noms (« tout compté en double » du 06/12/2026,
        // nom du Mac au lieu de celui de l'UDM Pro le 13/12/2026).
        if let u = d.string(forKey: "derniereRemorque"), !u.isEmpty,
           Date().timeIntervalSince1970 - d.double(forKey: "derniereRemorqueVue") < 72 * 3600 { return u }
        return Host.current().localizedName ?? "Mac"
    }

    /// Toutes les ventes de la boîte noire : packs Groom Pix (iCloud) + commandes de l'admin, rattachées au listing.
    var ventesNoires: [VenteNoire] {
        let packs = archives.commandes.map(VenteNoire.depuis).map { v -> VenteNoire in
            var v = v; v.remorque = boiteNoire.pointDeVente(v.remorque); return v
        }
        return StatsNoires.rattacher(packs + boiteNoire.ventesAdmin, listings: archives.listings)
    }

    /// Au démarrage : journal technique → boîte noire, état du stand toutes les 5 min, lecture de l'admin.
    func demarrerBoiteNoire() {
        let e = boiteNoire.ecrivain
        JournalTechnique.partage.ecouteur = { d, s, t in e.evenement(d, s, t) }
        reglerBoiteNoire()
        boiteNoire.relire()
        boiteNoire.suivreAdmin(self)
        minuterieBoiteNoire?.invalidate()
        minuterieBoiteNoire = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { _ in
            Task { @MainActor in Etat.courant?.instantaneBoiteNoire() }
        }
    }

    /// Concours ou remorque changés.
    func reglerBoiteNoire() {
        boiteNoire.ecrivain.regler(racine: Etat.dossierBoiteNoire(reglages), concours: idConcours,
                                   nom: reglages.nomConcours.isEmpty ? (concours?.nom.capitalized ?? "") : reglages.nomConcours,
                                   remorque: nomRemorque)
    }

    func instantaneBoiteNoire() {
        guard moteur.actif else { return }
        reglerBoiteNoire()
        boiteNoire.ecrivain.instantane(serveur.standMaintenant())
    }
}
