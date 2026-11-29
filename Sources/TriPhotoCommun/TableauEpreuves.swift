import Foundation

// Accueil « Toutes les épreuves » (retours HUGO après le concours du 29/11/2026) : une ligne par épreuve, avec la
// barre d'avancement d'après le chrono, l'heure de fin estimée, un bâton par couple (photos parties, dans l'ordre
// de passage) et les numéros passés sans photo.

/// Un couple dans une épreuve, pour les bâtons de l'accueil.
public struct CoupleTableau: Sendable, Hashable, Identifiable {
    public var dossard: String
    public var cavalier: String
    public var cheval: String
    public var photos: Int
    /// Entrée en piste (heure du chrono), nil : pas encore passé.
    public var passeA: Double?
    /// Fin du tour (heure du chrono), si le chrono la donne.
    public var finA: Double?

    public var id: String { dossard }
    public var passe: Bool { passeA != nil }
    /// « #07_35 »
    public func code(epreuve: String) -> String { CodePassage(epreuve: epreuve, dossard: dossard).texte }
}

/// Une épreuve sur l'accueil.
public struct LigneEpreuve: Sendable, Identifiable, Hashable {
    public enum Statut: String, Sendable { case aVenir, enCours, terminee }

    public var numero: String
    public var nom: String
    public var piste: String
    public var heure: String
    public var engages: Int
    public var couples: [CoupleTableau]
    public var statut: Statut
    public var finEstimee: Double?
    public var secondesParCouple: Double?
    /// Photos parties pour cette épreuve (tous les codes de l'épreuve, _00 et _99 compris).
    public var photos: Int

    public var id: String { CodePassage.cle(numero) }
    public var partis: Int { couples.filter(\.passe).count }

    /// Couples passés depuis au moins 2 minutes sans aucune photo (le temps que les photos arrivent).
    public func sansPhoto(maintenant: Double) -> [CoupleTableau] {
        couples.filter { c in
            guard let debut = c.passeA, c.photos == 0 else { return false }
            return (c.finA ?? debut) + 120 < maintenant
        }
    }

    /// Couples passés avec beaucoup moins de photos que les autres (moins de la moitié de la médiane).
    public var peuDePhotos: [CoupleTableau] {
        let l = couples.filter { $0.passe && $0.photos > 0 }.map(\.photos).sorted()
        guard l.count >= 4 else { return [] }
        let mediane = l[l.count / 2]
        return couples.filter { $0.passe && $0.photos > 0 && Double($0.photos) < Double(mediane) / 2 }
    }

    public var medianePhotos: Int {
        let l = couples.filter { $0.passe && $0.photos > 0 }.map(\.photos).sorted()
        return l.isEmpty ? 0 : l[l.count / 2]
    }
}

public enum TableauEpreuves {
    /// - `compteParCode` : photos parties par code aujourd'hui (« #07_35 » → 12).
    /// - `jour` : « AAAA-MM-JJ » ; si le fichier FFE donne des dates, seules les épreuves de ce jour sont gardées,
    ///   plus celles qui ont des passages ou des photos aujourd'hui.
    /// - `suivis` : ce qui se passe sur chaque piste (épreuve en cours, fin estimée).
    public static func calculer(concours: Concours?, passages: [Passage], compteParCode: [String: Int],
                                suivis: [SuiviPiste], jour: String, maintenant: Double) -> [LigneEpreuve] {
        // passages par épreuve (le dernier passage d'un dossard compte : un couple qui repasse garde sa place)
        var parEpreuve: [String: [String: Passage]] = [:]
        for p in passages {
            let e = CodePassage.cle(p.epreuve), d = CodePassage.cle(p.dossard)
            if let deja = parEpreuve[e]?[d], deja.debut <= p.debut { continue }   // garde la 1re entrée en piste
            parEpreuve[e, default: [:]][d] = p
        }
        // photos par épreuve et par dossard
        var photosEpreuve: [String: Int] = [:]
        var photosCouple: [String: [String: Int]] = [:]
        for (texte, n) in compteParCode {
            guard let c = CodePassage.lire(texte) else { continue }
            let e = CodePassage.cle(c.epreuve)
            photosEpreuve[e, default: 0] += n
            if c.special == nil { photosCouple[e, default: [:]][CodePassage.cle(c.dossard), default: 0] += n }
        }
        var epreuves = concours?.epreuves ?? []
        // épreuves vues au chrono mais absentes du fichier FFE
        for e in parEpreuve.keys where !epreuves.contains(where: { $0.cle == e }) {
            epreuves.append(Epreuve(numero: e, nom: ""))
        }
        let avecDates = epreuves.contains { !$0.date.isEmpty }
        var lignes: [LigneEpreuve] = []
        for ep in epreuves {
            let e = ep.cle
            let passes = parEpreuve[e] ?? [:]
            let aujourdHui = !avecDates || ep.date.isEmpty || ep.date == jour
            guard aujourdHui || !passes.isEmpty || (photosEpreuve[e] ?? 0) > 0 else { continue }
            // dans l'ordre de passage, puis ceux qui ne sont pas encore passés dans l'ordre du fichier
            var couples: [CoupleTableau] = passes.values.sorted { $0.debut < $1.debut }.map { p in
                let g = ep.engage(dossard: p.dossard)
                return CoupleTableau(dossard: CodePassage.cle(p.dossard),
                                     cavalier: p.cavalier.isEmpty ? (g?.cavalier ?? "") : p.cavalier,
                                     cheval: p.cheval.isEmpty ? (g?.cheval ?? "") : p.cheval,
                                     photos: photosCouple[e]?[CodePassage.cle(p.dossard)] ?? 0,
                                     passeA: p.debut, finA: p.fin)
            }
            for g in ep.engages where passes[CodePassage.cle(g.dossard)] == nil {
                let d = CodePassage.cle(g.dossard)
                couples.append(CoupleTableau(dossard: d, cavalier: g.cavalier, cheval: g.cheval,
                                             photos: photosCouple[e]?[d] ?? 0, passeA: nil, finA: nil))
            }
            // sans chrono : un couple qui a des photos est passé (heure inconnue)
            if passes.isEmpty {
                for i in couples.indices where couples[i].photos > 0 { couples[i].passeA = 0 }
            }
            let engages = max(ep.nombreAnnonce ?? 0, ep.engages.count, couples.count)
            let suivi = suivis.first { CodePassage.cle($0.epreuve) == e && $0.enPiste != nil }
            let dernier = passes.values.map { $0.fin ?? $0.debut }.max() ?? 0
            let partis = couples.filter(\.passe).count
            let statut: LigneEpreuve.Statut
            if suivi != nil && partis < engages && maintenant - dernier < 1800 {
                statut = .enCours
            } else if partis > 0 && (partis >= engages || maintenant - dernier > 1800 || suivi == nil) {
                statut = .terminee
            } else if partis > 0 {
                statut = .enCours
            } else {
                statut = .aVenir
            }
            lignes.append(LigneEpreuve(numero: ep.numero, nom: ep.nom, piste: ep.piste.isEmpty ? (suivi?.carriere ?? "") : ep.piste,
                                       heure: ep.heure, engages: engages, couples: couples, statut: statut,
                                       finEstimee: statut == .enCours ? suivi?.finEstimee : nil,
                                       secondesParCouple: suivi?.secondesParCouple,
                                       photos: photosEpreuve[e] ?? 0))
        }
        return lignes
    }
}
