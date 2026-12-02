import Foundation

/// Journal technique du concours (analyse de l'architecture, HUGO 30/11/2026).
///
/// Le journal des photos (journal.sqlite) dit où en est chaque photo, mais pas ce que l'app a vécu : NAS perdu à
/// 14 h 03, chrono injoignable, Lightroom qui ne retrouve pas une photo, iPhone trop ancien… Ce journal le note,
/// en texte simple, un fichier par jour (« journal-technique-2026-11-30.txt ») à côté du journal des photos.
/// Seuls les CHANGEMENTS sont notés (pas une ligne par seconde) : quelques Ko par journée.
/// Menu Aide › « Journal technique du concours… » pour l'ouvrir ou l'envoyer après le week-end.
public final class JournalTechnique: @unchecked Sendable {
    public static let partage = JournalTechnique()

    private let file = DispatchQueue(label: "tri-photo.journal-technique", qos: .utility)
    private var dossier: URL?
    private var derniers: [String: String] = [:]
    private let heure: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f }()
    private let jour: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f }()

    /// Dossier où écrire (celui du journal des photos). Avant : rien n'est écrit.
    public func regler(dossier d: URL) { file.async { self.dossier = d } }

    /// Fichier du jour (nil : dossier pas encore réglé).
    public func fichier(_ date: Date = Date()) -> URL? {
        file.sync { dossier?.appendingPathComponent("journal-technique-\(jour.string(from: date)).txt") }
    }

    /// Tous les fichiers du journal technique, les plus récents d'abord.
    public func fichiers() -> [URL] {
        guard let d = file.sync(execute: { dossier }),
              let l = try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil) else { return [] }
        return l.filter { $0.lastPathComponent.hasPrefix("journal-technique-") }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// Chaque ligne notée est aussi donnée ici (boîte noire de Groom Pix, gardée dans iCloud). Appelé hors du fil principal.
    public var ecouteur: (@Sendable (Date, String, String) -> Void)?

    /// Note une ligne : « 14:03:12 · NAS · absent ».
    public func noter(_ sujet: String, _ texte: String) {
        let maintenant = Date()
        file.async {
            self.ecouteur?(maintenant, sujet, texte)
            guard let d = self.dossier else { return }
            let ligne = "\(self.heure.string(from: maintenant)) · \(sujet) · \(texte.replacingOccurrences(of: "\n", with: " "))\n"
            let u = d.appendingPathComponent("journal-technique-\(self.jour.string(from: maintenant)).txt")
            guard let data = ligne.data(using: .utf8) else { return }
            if let h = try? FileHandle(forWritingTo: u) {
                defer { try? h.close() }
                _ = try? h.seekToEnd()
                try? h.write(contentsOf: data)
            } else {
                try? data.write(to: u)
            }
        }
    }

    /// Note seulement si la valeur a changé depuis la dernière fois pour ce sujet (« vide » = revenu à la normale).
    public func suivre(_ sujet: String, _ valeur: String, normal: String = "OK") {
        file.async {
            guard self.derniers[sujet] != valeur else { return }
            let premiere = self.derniers[sujet] == nil
            self.derniers[sujet] = valeur
            if premiere && valeur.isEmpty { return }       // au démarrage, rien à dire si tout va bien
            self.noter(sujet, valeur.isEmpty ? normal : valeur)
        }
    }
}
