import Combine
import Foundation
import TriPhotoCommun

// MARK: - Étape 4 : galerie en ligne, engagés terrain, clôture

/// Où en est la clôture : ce qui reste à faire avant de pouvoir fermer la journée.
public struct EtatCloture: Sendable {
    public var enReception = 0           // photos pas encore traitées (réception, attente du chrono)
    public var aValider = 0              // photos mises de côté, à valider
    public var dansTampon = 0
    public var enErreur = 0
    public var galerie: EtatGalerieEnLigne?
    public var photosDuConcours = 0
    public init() {}
}

extension Moteur {
    /// Les photos à mettre en ligne : celles qui ont une copie sur le serveur local, depuis le début du concours.
    func photosEnLigne(journal j: Journal, config g: ConfigGalerieEnLigne) -> [PhotoEnLigne] {
        j.fichesEnLigne(depuis: g.depuis).compactMap { f in
            guard !f.a(Moteur.aDecider) else { return nil }        // en attente de décision : jamais en ligne
            let nom = URL(fileURLWithPath: f.copie).lastPathComponent
            guard !nom.isEmpty else { return nil }
            let photographe = boitiersSynchro[f.boitier]?.photographe ?? ""
            let auteur = photographe.isEmpty ? g.auteurParDefaut : photographe
            return PhotoEnLigne(nom: nom, signature: "\(f.copie)|\(f.codeRetenu)|\(auteur)", original: f.chemin,
                                copie: boite?.lisible(f.copie) ?? f.copie, copyright: f.codeRetenu, auteur: auteur)
        }
    }

    /// Envoyer tout de suite à la galerie en ligne (sans attendre la nuit).
    public func envoyerGalerieMaintenant() {
        file.async { [weak self] in
            guard let self else { return }
            if let j = self.journal, let g = self.config?.galerieEnLigne, let e = self.enLigne {
                self.dernierEnLigne = Date()
                e.synchroniser(self.photosEnLigne(journal: j, config: g))
            }
            self.enLigne?.envoyerMaintenant()
        }
    }

    /// Essai de connexion à la galerie en ligne, avec ces réglages (sans attendre le démarrage de la journée).
    public func testerGalerieEnLigne(_ g: ConfigGalerieEnLigne, fini: @escaping @Sendable (Bool, String) -> Void) {
        let e = GalerieEnLigne(config: g)
        e.tester { ok, message in
            _ = e          // gardée le temps de l'essai
            fini(ok, message)
        }
    }

    /// Nouveaux réglages de la galerie en ligne pendant la journée (mot de passe, nuit…).
    public func reglerGalerieEnLigne(_ g: ConfigGalerieEnLigne) {
        file.async { [weak self] in
            guard let self else { return }
            self.config?.galerieEnLigne = g
            if let e = self.enLigne { e.regler(g) } else { self.enLigne = GalerieEnLigne(config: g) }
            self.dernierEnLigne = .distantPast
        }
    }

    // MARK: Engagés terrain

    func chargerTerrain() {
        terrain = config?.fichierTerrain.map { Moteur.engagesTerrain(fichier: $0) } ?? []
        appliquerTerrain()
    }

    func sauverTerrain() {
        guard let u = config?.fichierTerrain else { return }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        if let d = try? enc.encode(terrain) { try? d.write(to: u, options: .atomic) }
    }

    /// Les engagés terrain rejoignent le concours du moteur : leurs photos portent cavalier et cheval en mots-clés.
    func appliquerTerrain() {
        guard var concours = config?.concours else { return }
        for i in concours.epreuves.indices { concours.epreuves[i].engages.removeAll { $0.terrain } }
        for t in terrain {
            guard let i = concours.epreuves.firstIndex(where: { $0.cle == CodePassage.cle(t.epreuve) }),
                  concours.epreuves[i].engage(dossard: t.dossard) == nil else { continue }
            concours.epreuves[i].engages.append(Engage(dossard: t.dossard, cavalier: t.cavalier, cheval: t.cheval, terrain: true))
        }
        config?.concours = concours
    }

    /// Un couple passé en piste (chrono) qui n'est pas dans le fichier FFE : ajouté aux engagés terrain.
    func detecterTerrain() {
        guard let ch = chrono, let concours = config?.concours else { return }
        var ajout = false
        for p in ch.passages {
            let code = p.code
            guard code.special == nil, !p.dossard.isEmpty, let ep = concours.epreuve(numero: p.epreuve),
                  ep.engage(dossard: p.dossard) == nil,
                  !terrain.contains(where: { CodePassage.cle($0.epreuve) == ep.cle && CodePassage.cle($0.dossard) == CodePassage.cle(p.dossard) })
            else { continue }
            let (nom, prenom) = EngageTerrain.couper(p.cavalier)
            terrain.append(EngageTerrain(epreuve: ep.numero, dossard: p.dossard, nom: nom, prenom: prenom,
                                         cheval: p.cheval, source: .chrono))
            ajout = true
        }
        if ajout {
            sauverTerrain()
            appliquerTerrain()
        }
    }

    /// Ajoute (ou corrige, même identifiant) un couple engagé sur le terrain.
    public func enregistrerEngageTerrain(_ e: EngageTerrain) {
        file.async { [weak self] in
            guard let self else { return }
            if let i = self.terrain.firstIndex(where: { $0.id == e.id }) { self.terrain[i] = e } else { self.terrain.append(e) }
            self.sauverTerrain()
            self.appliquerTerrain()
        }
    }

    public func retirerEngageTerrain(id: UUID) {
        file.async { [weak self] in
            guard let self else { return }
            self.terrain.removeAll { $0.id == id }
            self.sauverTerrain()
            self.appliquerTerrain()
        }
    }

    /// Les engagés terrain, lus dans le fichier du concours (même quand le tri ne tourne pas).
    public static func engagesTerrain(fichier: URL) -> [EngageTerrain] {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return (try? Data(contentsOf: fichier)).flatMap { try? dec.decode([EngageTerrain].self, from: $0) } ?? []
    }

    // MARK: Clôture

    /// Clôture : les photos du tampon partent à Lightroom tout de suite, sans attendre la fin du lot.
    public func viderTampon() { file.async { [weak self] in self?.forcerTampon = true } }

    /// Ce qui reste avant de clôturer.
    public func etatCloture(depuis: Date) -> EtatCloture {
        file.sync {
            var e = EtatCloture()
            guard let j = journal else { return e }
            e.enReception = vuesEnAttente.count + enAttenteChrono.count + enCours.count
            e.aValider = j.fiches(etat: .aValider, limite: 5000).count
            e.dansTampon = j.fiches(etat: .tampon, limite: 5000).count
            e.enErreur = j.fiches(etat: .erreur, limite: 5000).count
            e.galerie = enLigne?.etat
            e.photosDuConcours = j.fichesEnLigne(depuis: depuis).count
            return e
        }
    }

    /// Photos du concours (copie sur le serveur local), pour les statistiques de fin de concours.
    public func photosDuConcours(depuis: Date) -> [FichePhoto] {
        file.sync { journal?.statistiques(depuis: depuis) ?? [] }
    }
}
