import Foundation
import SwiftUI
import TriPhotoCommun
import TriPhotoMoteur

/// Groom Pix → HM Pro (HUGO 03/12/2026) : commandes, signe de vie du stand, clôture finale. Voir TriPhotoMoteur/HMPro.swift.
///
/// Réglages propres à ce Mac (pas au concours) : adresse et nom du stand dans les préférences du Mac, jeton et clé dans
/// le trousseau. Jamais bloquant : si HM Pro ne répond pas, tout attend dans la file et Groom Pix continue.
@MainActor
final class SuiviHMPro: ObservableObject {
    static let partage = SuiviHMPro()

    @Published var adresse: String = UserDefaults.standard.string(forKey: "hmpro.adresse") ?? ClientHMPro.adresseParDefaut {
        didSet { UserDefaults.standard.set(adresse, forKey: "hmpro.adresse"); file.reprendre() }
    }
    /// « Remorque 1 » : vide → le nom de la remorque (UDM) ou du Mac.
    @Published var nomStand: String = UserDefaults.standard.string(forKey: "hmpro.stand") ?? "" {
        didSet { UserDefaults.standard.set(nomStand, forKey: "hmpro.stand") }
    }
    @Published var jeton: String = Trousseau.lire("hm-pro-jeton") {
        didSet { Trousseau.ecrire("hm-pro-jeton", jeton); file.reprendre() }
    }
    @Published var cle: String = Trousseau.lire("hm-pro-cle") {
        didSet { Trousseau.ecrire("hm-pro-cle", cle); file.reprendre() }
    }

    /// Dernier état en clair (Réglages) et nombre de messages en attente.
    @Published private(set) var etat = ""
    @Published private(set) var ok: Bool?
    @Published private(set) var enAttente = 0
    /// Réponse de HM Pro à la dernière clôture, par concours : « remerciements préparés »…
    @Published private(set) var bilanCloture: [String: String] = [:]

    let file = FileHMPro(fichier: Stockage.dossier.appendingPathComponent("hm-pro-file-attente.json"))
    private var minuterie: Timer?
    private var enCours = false
    private var dernierSigne = Date.distantPast

    /// Tout est rempli (adresse, jeton, clé) : on envoie. Sinon rien n'est mis en file (rien ne s'accumule).
    var regle: Bool { (try? client()) != nil }

    func client() throws -> ClientHMPro { try ClientHMPro(adresse: adresse, jeton: jeton, cle: cle) }

    var stand: String {
        let s = nomStand.trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? (Etat.courant?.nomRemorque ?? "Mac") : s
    }

    func demarrer() {
        enAttente = file.nombre
        minuterie?.invalidate()
        // un tour toutes les 5 s : vide la file quand c'est permis, signe de vie toutes les 60 s
        minuterie = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.tour() }
        }
    }

    // MARK: - Ce qui part

    /// Commande créée, modifiée ou supprimée (Mac ou iPhone) : mise en file, partira dès que possible.
    func commande(_ k: Commande, supprimee: Bool = false) {
        guard regle, let e = Etat.courant else { return }
        let listing = e.archives.listing(k.concours)
        let c = MessagesHMPro.commande(k, stand: stand, listing: listing, supprimee: supprimee,
                                       majLe: supprimee ? Date() : nil)
        guard let m = try? MessageHMPro(route: "commande", cle: "commande-\(k.id)", concoursCle: k.concours, contenu: c) else { return }
        file.ajouter(m)
        enAttente = file.nombre
        Task { await tour() }
    }

    /// Toutes les commandes du concours en cours, à nouveau (après le premier réglage, ou pour être sûr).
    /// HM Pro ne crée jamais de doublon (même identifiant) et garde la version la plus récente.
    func renvoyer(concours: String) -> Int {
        guard let e = Etat.courant else { return 0 }
        e.archives.relire()
        let l = e.archives.commandes(concours: concours)
        for k in l.sorted(by: { $0.creeeLe < $1.creeeLe }) { commande(k) }
        return l.count
    }

    /// Clôture finale : partira après les commandes déjà en file (l'ordre est gardé).
    func cloturer(cle: String, nom: String, debut: String, fin: String, nomGalerie: String) {
        guard regle else { return }
        let c = MessagesHMPro.cloture(stand: stand, cle: cle, nom: nom, debut: debut, fin: fin, nomGalerie: nomGalerie)
        guard let m = try? MessageHMPro(route: "cloture", cle: "cloture-\(cle)", concoursCle: cle, contenu: c) else { return }
        bilanCloture[cle] = nil
        file.ajouter(m)
        enAttente = file.nombre
        Task { await tour() }
    }

    /// « Commandes envoyées à HM Pro : 42 ✓ · remerciements préparés » ou « 3 en attente de réseau ».
    func ligneCloture(concours: String) -> (ok: Bool, texte: String) {
        guard regle else { return (true, "HM Pro n'est pas réglé (Réglages › 13. HM Pro) : rien n'est envoyé.") }
        let attente = file.enAttente(concours: concours)
        let total = Etat.courant?.archives.commandes(concours: concours).count ?? 0
        let parties = max(0, total - file.enAttente(concours: concours, route: "commande"))
        if attente > 0 {
            return (false, "\(parties) commande\(parties > 1 ? "s" : "") envoyée\(parties > 1 ? "s" : "") · \(attente) en attente de réseau"
                + (ok == false && !etat.isEmpty ? " (\(etat))" : ""))
        }
        var t = "Commandes envoyées à HM Pro : \(parties) ✓"
        if let b = bilanCloture[concours] { t += " · " + b }
        return (true, t)
    }

    // MARK: - Tour

    func tour() async {
        guard !enCours else { return }
        guard let c = try? client() else {
            enAttente = file.nombre
            return
        }
        enCours = true
        defer { enCours = false; enAttente = file.nombre }
        // la file d'abord, dans l'ordre
        while let m = file.prochain() {
            do {
                let r = try await c.envoyer(m.route, contenu: m.dictionnaire)
                file.retirer(m)
                if m.route == "cloture" { noterCloture(m.concoursCle, r) }
                ok = true
                etat = "✓ HM Pro joint à \(Date().formatted(date: .omitted, time: .shortened))"
            } catch let e as ErreurHMPro where e.definitif {
                // contenu refusé pour de bon : on le note et on passe au suivant (il ne bloque pas la file)
                file.retirer(m)
                JournalTechnique.partage.noter("HM Pro", "Message « \(m.route) » refusé : \(e.localizedDescription)")
            } catch {
                file.echec()
                if ok != false { JournalTechnique.partage.noter("HM Pro", "Pas d'envoi : \(error.localizedDescription)") }
                ok = false
                etat = error.localizedDescription
                break
            }
        }
        // signe de vie toutes les 60 s (pas mis en file : un vieux signe de vie ne sert à rien)
        if Date().timeIntervalSince(dernierSigne) >= 60, let e = Etat.courant {
            dernierSigne = Date()
            let s = MessagesHMPro.stand(stand: stand, concoursCle: e.concours == nil ? "" : e.idConcours,
                                        nomConcours: e.concours == nil ? "" : e.nomConcoursHMPro, version: VersionApp.texte,
                                        photosRecues: e.moteur.resume.recues, enAttente: e.moteur.resume.enFile)
            do {
                _ = try await c.envoyer("stand", contenu: s)
                if ok != true { file.reprendre() }      // le réseau est revenu : la file repart tout de suite
                ok = true
                etat = "✓ HM Pro joint à \(Date().formatted(date: .omitted, time: .shortened))"
            } catch {
                ok = false
                etat = error.localizedDescription
            }
        }
    }

    private func noterCloture(_ cle: String, _ r: [String: Any]) {
        let clients = (r["clients"] as? Int) ?? 0
        if let e = r["erreur"] as? String, !e.isEmpty {
            bilanCloture[cle] = "remerciements à vérifier dans HM Pro (\(e))"
        } else if r["deja_lance"] as? Bool == true {
            bilanCloture[cle] = "remerciements déjà lancés"
        } else if r["brouillon"] as? Bool == true {
            bilanCloture[cle] = "remerciements préparés (\(clients) client\(clients > 1 ? "s" : ""))"
        } else {
            bilanCloture[cle] = "clôture reçue"
        }
        JournalTechnique.partage.noter("HM Pro", "Clôture \(cle) : \(bilanCloture[cle] ?? "")")
    }

    /// Bouton « Tester » : un signe de vie, ✓ ou l'erreur en clair.
    func tester() async -> (ok: Bool, texte: String) {
        do {
            let c = try client()
            let e = Etat.courant
            _ = try await c.envoyer("stand", contenu: MessagesHMPro.stand(
                stand: stand, concoursCle: "", nomConcours: "", version: VersionApp.texte,
                photosRecues: e?.moteur.resume.recues ?? 0, enAttente: e?.moteur.resume.enFile ?? 0))
            ok = true
            etat = "✓ HM Pro joint à \(Date().formatted(date: .omitted, time: .shortened))"
            file.reprendre()
            Task { await tour() }
            return (true, "HM Pro a bien reçu le signe de vie du stand « \(stand) ».")
        } catch {
            return (false, error.localizedDescription)
        }
    }
}

extension Etat {
    /// Nom du concours pour HM Pro : celui du listing gardé, sinon celui des réglages ou du fichier FFE.
    var nomConcoursHMPro: String {
        if let l = archives.listing(idConcours), !l.nom.isEmpty { return l.nom }
        return reglages.nomConcours.isEmpty ? (concours?.nom.capitalized ?? "") : reglages.nomConcours
    }

    /// Nom de la galerie en ligne du concours en cours : gardé avec le listing ; vide → le dossier de la galerie
    /// (« AUTOCODE_LAMOTTE INDOOR ») si la galerie est réglée.
    var nomGalerieHMPro: String {
        if let n = archives.listing(idConcours)?.nomGalerie, !n.isEmpty { return n }
        if let n = UserDefaults.standard.string(forKey: "hmpro.galerie.\(idConcours)"), !n.isEmpty { return n }
        return galerieReglee ? dossierConcoursGalerie : ""
    }

    /// Garde le nom de la galerie avec le listing (et sur ce Mac, au cas où le concours n'a pas encore de listing).
    /// Vrai s'il a changé.
    @discardableResult
    func garderNomGalerie(_ nom: String) -> Bool {
        let t = nom.trimmingCharacters(in: .whitespaces)
        guard t != nomGalerieHMPro else { return false }
        UserDefaults.standard.set(t, forKey: "hmpro.galerie.\(idConcours)")
        archives.changerNomGalerie(idConcours, t)
        return true
    }

    /// Clôture finale : envoyée à HM Pro, en dernier.
    func cloturerHMPro() {
        let l = archives.listing(idConcours)
        let f = DateFormatter()
        f.dateFormat = "dd/MM/yyyy"
        SuiviHMPro.partage.cloturer(cle: idConcours, nom: nomConcoursHMPro,
                                    debut: l?.debut.isEmpty == false ? l!.debut : f.string(from: debutConcours),
                                    fin: l?.fin.isEmpty == false ? l!.fin : f.string(from: finConcours),
                                    nomGalerie: nomGalerieHMPro)
    }
}

// MARK: - Écrans

/// Réglages › 13. HM Pro.
struct CarteHMPro: View {
    @ObservedObject var hm = SuiviHMPro.partage
    @EnvironmentObject var etat: Etat
    @State private var test: (ok: Bool, texte: String)?
    @State private var testEnCours = false
    @State private var renvoi = ""

    var body: some View {
        Carte(titre: SectionReglages.hmPro.rawValue,
              sousTitre: "Groom Pix remonte à HM Pro les commandes de pack (Mac et iPhone), un signe de vie du stand chaque minute et la clôture finale. HM Pro prépare les remerciements ; rien ne part sans toi. Tout est chiffré.") {
            Ligne("Adresse") {
                TextField(ClientHMPro.adresseParDefaut, text: $hm.adresse).textFieldStyle(.roundedBorder)
            }
            Ligne("Jeton") {
                SecureField("GROOMPIX_JETON (gardé dans le trousseau)", text: Binding(
                    get: { hm.jeton }, set: { hm.jeton = $0.trimmingCharacters(in: .whitespacesAndNewlines) }))
                    .textFieldStyle(.roundedBorder)
            }
            Ligne("Clé de chiffrement") {
                SecureField("GROOMPIX_CLE, base64 (gardée dans le trousseau)", text: Binding(
                    get: { hm.cle }, set: { hm.cle = $0.trimmingCharacters(in: .whitespacesAndNewlines) }))
                    .textFieldStyle(.roundedBorder)
            }
            Ligne("Nom du stand") {
                TextField("Remorque 1 (vide : \(etat.nomRemorque))", text: $hm.nomStand).textFieldStyle(.roundedBorder)
            }
            HStack {
                Button(testEnCours ? "Essai en cours…" : "Tester") {
                    testEnCours = true
                    Task {
                        test = await hm.tester()
                        testEnCours = false
                    }
                }
                .buttonStyle(BoutonStyle()).disabled(testEnCours)
                if let t = test {
                    Text(t.ok ? "✓ " + t.texte : t.texte).font(.system(size: 11))
                        .foregroundStyle(t.ok ? Theme.ok : Theme.erreur).fixedSize(horizontal: false, vertical: true)
                } else if !hm.etat.isEmpty {
                    Text(hm.etat).font(.system(size: 11)).foregroundStyle(hm.ok == false ? Theme.erreur : Theme.texteDiscret)
                }
            }
            if hm.regle {
                HStack {
                    Button("Renvoyer les commandes de ce concours") {
                        let n = hm.renvoyer(concours: etat.idConcours)
                        renvoi = n == 0 ? "Aucune commande pour ce concours." : "\(n) commande\(n > 1 ? "s" : "") remise\(n > 1 ? "s" : "") en file."
                    }
                    .buttonStyle(BoutonStyle())
                    Text(renvoi.isEmpty ? (hm.enAttente == 0 ? "Rien en attente." : "\(hm.enAttente) en attente de réseau.") : renvoi)
                        .font(.system(size: 11)).foregroundStyle(Theme.texteDiscret)
                }
            }
            Text("Sans internet, tout attend sur ce Mac et part dans l'ordre au retour du réseau. Si HM Pro ne répond pas, Groom Pix continue normalement.")
                .font(.system(size: 11)).foregroundStyle(Theme.texteTresDiscret).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Champ « Nom de la galerie en ligne » du concours (gardé avec le listing, pré-rempli si connu).
struct ChampNomGalerie: View {
    @EnvironmentObject var etat: Etat
    /// Appelé quand le nom a changé (la clôture déjà envoyée est renvoyée avec le bon nom).
    var surChangement: () -> Void = {}
    @State private var texte = ""

    var body: some View {
        TextField("Nom de la galerie (mis au bout de l'adresse des galeries dans HM Pro)", text: $texte)
            .textFieldStyle(.roundedBorder)
            .onAppear { texte = etat.nomGalerieHMPro }
            .onSubmit { garder() }
            .onDisappear { garder() }
    }

    private func garder() {
        if etat.garderNomGalerie(texte) { surChangement() }
    }
}

/// Clôture finale : nom de la galerie et ligne d'état HM Pro.
struct CarteClotureHMPro: View {
    @ObservedObject var hm = SuiviHMPro.partage
    @EnvironmentObject var etat: Etat
    /// La clôture est déjà partie (ou en file) : un nom de galerie changé la renvoie.
    var dejaEnvoyee: Bool

    var body: some View {
        Carte(titre: "HM Pro · remerciements") {
            Ligne("Nom de la galerie en ligne") {
                ChampNomGalerie(surChangement: { if dejaEnvoyee { etat.cloturerHMPro() } })
            }
            Text("Appuie sur Entrée après l'avoir changé.").font(.system(size: 11)).foregroundStyle(Theme.texteTresDiscret)
            let l = hm.ligneCloture(concours: etat.idConcours)
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: l.ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(l.ok ? Theme.ok : Theme.attention).font(.system(size: 15))
                Text(l.texte).font(.system(size: 12)).foregroundStyle(Theme.texteDiscret).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
