import Foundation

// « Historique des codes » (retours HUGO après le concours du 29/11/2026 : « les changements de code, on se perd un
// peu ») : chaque changement, d'où qu'il vienne (chrono, photo de code, fenêtre _00, Revue, Lightroom), avec le
// nombre de photos et ce qui a vraiment été refait pour chacune (copie du serveur, original). Un fichier par jour,
// à côté du journal.

/// Un changement de code, pour une ou plusieurs photos.
public struct ChangementCode: Codable, Sendable, Identifiable, Hashable {
    public var id: String
    public var heure: Date
    /// Code(s) d'avant (« #07_34 », « _00 », « sans code »), le plus fréquent d'abord.
    public var avant: String
    public var apres: String
    /// « chrono », « photo de code », « HUGO », « Lightroom »…
    public var par: String
    public var ids: [Int64]
    /// Code d'avant de chaque photo (pour annuler).
    public var avantParPhoto: [String: String] = [:]
    /// Photos traitées sans souci (copie du serveur refaite et original mis à jour, ou partie normalement au tri).
    public var reussies: [Int64] = []
    /// Photos où quelque chose n'a pas pu être refait → raison.
    public var problemes: [String: String] = [:]

    public var enAttente: Int { max(0, ids.count - reussies.count - problemes.count) }
    public var toutBon: Bool { enAttente == 0 && problemes.isEmpty }
}

/// Le fichier du jour. Toujours utilisé sur la file du moteur.
final class HistoriqueCodes {
    private(set) var liste: [ChangementCode] = []
    private let fichier: URL

    init(dossier: URL, jour: String) {
        fichier = dossier.appendingPathComponent("historique-codes-\(jour).json")
        if let d = try? Data(contentsOf: fichier),
           let l = try? Self.decodeur.decode([ChangementCode].self, from: d) { liste = l }
    }

    private static let decodeur: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()
    private static let encodeur: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }()

    private func enregistrer() {
        if let d = try? Self.encodeur.encode(liste) { try? d.write(to: fichier, options: .atomic) }
    }

    /// Note un changement demandé. Deux demandes du même code, par le même, à moins d'une minute : une seule ligne.
    func noter(ids: [Int64], avant: [String], apres: String, par: String, maintenant: Date = Date()) {
        guard !ids.isEmpty else { return }
        var comptes: [String: Int] = [:]
        for a in avant { comptes[a.isEmpty ? "sans code" : a, default: 0] += 1 }
        let avantTexte = comptes.sorted { $0.value > $1.value }.map(\.key).prefix(2).joined(separator: ", ")
        if let i = liste.indices.last, liste[i].apres == apres, liste[i].par == par, maintenant.timeIntervalSince(liste[i].heure) < 60 {
            for (id, a) in zip(ids, avant) where !liste[i].ids.contains(id) { liste[i].ids.append(id); liste[i].avantParPhoto[String(id)] = a }
            if !liste[i].avant.contains(avantTexte) { liste[i].avant += ", " + avantTexte }
        } else {
            var c = ChangementCode(id: UUID().uuidString, heure: maintenant, avant: avantTexte, apres: apres, par: par, ids: ids)
            for (id, a) in zip(ids, avant) { c.avantParPhoto[String(id)] = a }
            liste.append(c)
        }
        if liste.count > 500 { liste.removeFirst(liste.count - 500) }
        enregistrer()
    }

    /// Résultat pour une photo : `probleme` vide = tout a été refait.
    func resultat(id: Int64, apres: String, probleme: String) {
        guard let i = liste.lastIndex(where: { $0.apres == apres && $0.ids.contains(id) }) else { return }
        liste[i].reussies.removeAll { $0 == id }
        liste[i].problemes[String(id)] = nil
        if probleme.isEmpty { liste[i].reussies.append(id) } else { liste[i].problemes[String(id)] = probleme }
        enregistrer()
    }

    /// Le dernier changement (pour ⌘Z depuis l'historique).
    var dernier: ChangementCode? { liste.last }
}
