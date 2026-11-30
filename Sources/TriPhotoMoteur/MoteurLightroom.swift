import Combine
import Foundation
import TriPhotoCommun

// Le moteur, partie Lightroom : suivi du dossier de travail (suppressions, codes changés) et alerte quand des
// photos ne sont jamais retrouvées. Découpé de Moteur.swift le 30/11/2026 (rien n'a changé dans le code).
extension Moteur {
    // MARK: - Suivi du dossier de travail de Lightroom

    /// Ce que le suivi a vu : appliqué sur `file`.
    func appliquer(_ constat: SuiviLightroom.Constat) {
        guard let c = config, let j = journal else { return }
        for (nom, url) in constat.vues {
            guard var f = j.ficheEnvoyee(nom: nom), f.chemin != url.path else { continue }
            f.chemin = url.path               // rangée par Lightroom dans son dossier de travail
            j.mettreAJour(f)
        }
        for (nom, url) in constat.modifiees {
            guard let f = j.ficheEnvoyee(nom: nom), let infos = TraitementPhoto.infos(url),
                  let nouveau = CodePassage.lire(infos.copyright), nouveau != CodePassage.lire(f.codeRetenu) else { continue }
            // code changé dans Lightroom : copie refaite dans le bon dossier, mots-clés mis à jour
            let id = f.id
            let travail = c.travailLightroom
            historique?.noter(ids: [id], avant: [CodePassage.lire(f.codeRetenu)?.texte ?? ""], apres: nouveau.texte, par: "Lightroom")
            ouvriers.addOperation { [weak self] in self?.recoder(id: id, code: nouveau, qui: "Lightroom", config: c, travail: travail) }
        }
        if constat.disparues.count > 20 {
            message = "\(constat.disparues.count) photos ont disparu d'un coup du dossier de travail de Lightroom : rien n'a été retiré du serveur (disque débranché, dossier renommé ?)."
            return
        }
        var retirees = 0
        for nom in constat.disparues {
            guard var f = j.ficheEnvoyee(nom: nom) else { continue }
            if !f.copie.isEmpty, boite?.retirer(f.copie) == true {
                galerie?.copieFaite(dans: URL(fileURLWithPath: f.copie).deletingLastPathComponent(), nouveau: false)
            }
            f.etat = .retiree
            f.noter("Lightroom", "supprimée dans Lightroom : copie retirée du serveur")
            j.mettreAJour(f)
            retirees += 1
        }
        if retirees > 0 { message = "\(retirees) photo\(retirees > 1 ? "s" : "") supprimée\(retirees > 1 ? "s" : "") dans Lightroom : copie retirée du serveur local." }
    }
}

// MARK: - Lightroom retrouve-t-il les photos ? (essai du 29/11)

extension Moteur {
    /// Une photo partie vers Lightroom depuis plus de 10 minutes doit avoir été vue dans le dossier de travail.
    /// Sinon (dossier de travail mal réglé, Lightroom qui renomme les fichiers à l'importation…), les suppressions
    /// et les changements de code ne retrouvent pas l'original : on le dit tout de suite sur l'Accueil.
    func verifierLightroom(config c: ConfigMoteur, journal j: Journal, maintenant: Date) {
        let importe = c.importLightroom.standardizedFileURL.path + "/"
        let perdues = j.fiches(etat: .envoyee, majDepuis: debutJournee, limite: 5000)
            .filter { $0.chemin.hasPrefix(importe) && maintenant.timeIntervalSince($0.maj) > 600 }
        guard !perdues.isEmpty else { alerteLightroom = ""; return }
        let n = perdues.count
        if let travail = c.travailLightroom {
            alerteLightroom = "Lightroom : \(n) photo\(n > 1 ? "s" : "") partie\(n > 1 ? "s" : "") depuis plus de 10 min "
                + "jamais retrouvée\(n > 1 ? "s" : "") dans le dossier de travail (\(travail.lastPathComponent)). "
                + "Vérifie ce réglage et que l'importation de Lightroom ne renomme pas les fichiers : sinon les suppressions "
                + "et changements de code ne suivent pas l'original."
        } else {
            alerteLightroom = "Dossier de travail Lightroom pas réglé : les suppressions et changements de code ne peuvent pas suivre l'original (\(n) photo\(n > 1 ? "s" : "") concernée\(n > 1 ? "s" : ""))."
        }
    }
}
