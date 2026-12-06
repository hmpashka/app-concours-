import AppKit
import SwiftUI
import TriPhotoCommun
import TriPhotoMoteur
import UniformTypeIdentifiers

enum SectionReglages: String, CaseIterable, Identifiable {
    case concours = "1. Concours"
    case dossiers = "2. Dossiers"
    case copies = "3. Copies (.cube)"
    case lightroom = "4. Lightroom, tampon"
    case nas = "5. NAS du stand"
    case envois = "6. Galerie en ligne, réseau"
    case cloture = "7. Clôture"
    case memoire = "8. Mémoire, remises des prix"
    case commandes = "9. Commandes de pack photo"
    case apparence = "10. Apparence, son et notifications"
    case protection = "11. Licence et antivol"
    case iphone = "12. Notifications iPhone"
    case hmPro = "13. HM Pro"
    case raccourcis = "Raccourcis clavier"
    case modeles = "Modèles de concours"
    var id: String { rawValue }

    static let debut: [SectionReglages] = [.concours, .dossiers, .copies, .lightroom, .nas, .envois, .cloture, .memoire, .commandes, .apparence, .protection, .iphone, .hmPro]
    static let preferences: [SectionReglages] = [.raccourcis, .modeles]
}

/// Écran Réglages (maquette 4a) : sections à gauche, réglages au centre, « Prêt à démarrer ? » à droite.
struct ReglagesView: View {
    @EnvironmentObject var etat: Etat
    @State private var testStand: (ok: Bool, texte: String)?
    @State private var testStandEnCours = false
    @State private var testVente: (ok: Bool, texte: String)?
    @State private var testVenteEnCours = false
    @State private var testAdminEnCours = false
    @State private var section: SectionReglages = .concours
    @State private var montrerEpreuves = false
    @State private var testGalerie = ""
    @State private var testGalerieOK: Bool?
    @State private var testEnCours = false
    @State private var testFTPEnCours = false
    @State private var envoiDossier = ""
    @State private var envoiDossierOK: Bool?
    @State private var envoiDossierEnCours = false

    var body: some View {
        HStack(spacing: 0) {
            if etat.voirGauche {
                panneauSections
                    .frame(width: 220)
                    .background(Theme.panneau)
                    .repere("reglages.sections")
                Divider().overlay(Theme.bordure)
            }
            centre
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if etat.voirDroit {
                Divider().overlay(Theme.bordure)
                PretADemarrer()
                    .frame(width: 280)
                    .background(Theme.panneau)
                    .repere("reglages.pret")
            }
        }
        .sheet(isPresented: $montrerEpreuves) { EpreuvesView(concours: etat.concours) }
        .sheet(isPresented: $etat.montrerCapture) {
            if let i = etat.reglages.chronos.firstIndex(where: { $0.id.uuidString == etat.captureChoisie }) {
                CaptureView(capture: etat.capture(pour: etat.captureChoisie), chrono: $etat.reglages.chronos[i])
                    .environmentObject(etat)
            }
        }
    }

    // MARK: - Panneau de gauche

    private var panneauSections: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Début de concours").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.texteTresDiscret)
                .padding(.bottom, 4)
            ForEach(SectionReglages.debut) { s in boutonSection(s, etat: etatSection(s)) }
            Text("Préférences de l'app").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.texteTresDiscret)
                .padding(.top, 16).padding(.bottom, 4)
            ForEach(SectionReglages.preferences) { s in boutonSection(s, etat: nil) }
            Spacer()
        }
        .padding(14)
    }

    private func etatSection(_ s: SectionReglages) -> Bool? {
        let v = etat.verifications
        func ok(_ ids: [String]) -> Bool { v.filter { ids.contains($0.id) }.allSatisfy(\.ok) }
        switch s {
        case .concours: return etat.concours != nil
        case .dossiers: return ok(["Dossier de réception", "Import Lightroom", "Travail Lightroom"])
        case .nas: return ok(["Serveur local"])
        case .copies: return ok(["Fichier .cube"])
        case .lightroom: return ok(["Dossier tampon"])
        default: return nil
        }
    }

    private func boutonSection(_ s: SectionReglages, etat ok: Bool?) -> some View {
        Button { section = s } label: {
            HStack {
                Text(s.rawValue).font(.system(size: 13))
                    .foregroundStyle(section == s ? Theme.texte : Theme.texteSection)
                Spacer()
                if let ok {
                    Text(ok ? "OK" : "À faire").font(.system(size: 12, weight: ok ? .regular : .semibold))
                        .foregroundStyle(ok ? Theme.ok : Theme.attention)
                }
            }
            .padding(8)
            .contentShape(Rectangle())
            .background(section == s ? Theme.selection : Color.clear, in: RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(BoutonPlat())
    }

    /// Le tri tourne avec d'anciens réglages (HUGO 06/12/2026) : un clic et il repart avec les nouveaux.
    private var bandeauAppliquer: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Réglages modifiés pendant le tri").font(.system(size: 13, weight: .semibold))
                Text("Ils ne comptent qu'une fois appliqués. Le tri repart aussitôt, sans rien perdre.")
                    .font(.system(size: 11)).foregroundStyle(Theme.texteDiscret)
            }
            Spacer()
            Button("Annuler les modifications") {
                if let r = etat.reglagesEnCours { etat.reglages = r; etat.moteur.reglerCorrection(r.corrigerAvecChrono) }
            }
                .buttonStyle(BoutonStyle())
            Button("Appliquer les modifications") { etat.appliquerModifications() }
                .buttonStyle(BoutonStyle(principal: true))
        }
        .padding(10)
        .background(Theme.carte, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.accent))
    }

    // MARK: - Centre

    @ViewBuilder
    private var centre: some View {
        switch section {
        case .raccourcis:
            ScrollView { RaccourcisView(raccourcis: etat.raccourcis).padding(24) }
        case .modeles:
            ScrollView { ModelesView().padding(24) }
        default:
            ScrollViewReader { lecteur in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if etat.modificationsEnAttente { bandeauAppliquer }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Réglages du concours").font(.system(size: 18, weight: .semibold))
                            Text("Gardés d'un jour à l'autre pour un concours sur plusieurs jours.")
                                .font(.system(size: 12)).foregroundStyle(Theme.texteDiscret)
                        }
                        carteConcours.id(SectionReglages.concours)
                        carteDossiers.id(SectionReglages.dossiers)
                        carteCopies.id(SectionReglages.copies)
                        carteLightroom.id(SectionReglages.lightroom)
                        carteNAS.id(SectionReglages.nas)
                        carteEnvois.id(SectionReglages.envois)
                        carteCloture.id(SectionReglages.cloture)
                        carteMemoire.id(SectionReglages.memoire)
                        carteCommandes.id(SectionReglages.commandes)
                        CarteApparence().id(SectionReglages.apparence)
                        CarteLicence().id(SectionReglages.protection)
                        CarteNotificationsIphone().id(SectionReglages.iphone)
                        CarteHMPro().id(SectionReglages.hmPro)
                    }
                    .padding(24)
                    .frame(maxWidth: 820, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: section) { s in lecteur.scrollTo(s, anchor: .top) }   // sans animation : le clic suivant tombe juste
                .onAppear { lecteur.scrollTo(section, anchor: .top) }
            }
        }
    }

    private var carteConcours: some View {
        Carte(titre: SectionReglages.concours.rawValue) {
            Group {
            Ligne("Nom du concours") {
                TextField("ex. Haras de la Vallée", text: $etat.reglages.nomConcours).textFieldStyle(.roundedBorder)
            }
            Ligne("Durée") {
                Stepper("\(etat.reglages.nombreJours) jour\(etat.reglages.nombreJours > 1 ? "s" : "")",
                        value: $etat.reglages.nombreJours, in: 1...10)
            }
            // L'objectif se fixe à l'ouverture du concours (HUGO 02/12/2026), plus dans la Boîte noire.
            Ligne("Objectif de ventes") {
                ChampObjectif(boite: etat.boiteNoire, concours: etat.idConcours, nom: etat.reglages.nomConcours,
                              ventes: { etat.ventesNoires })
            }
            // HM Pro (HUGO 03/12/2026) : le lien des photos du mail de remerciement = adresse des galeries + ce nom.
            Ligne("Nom de la galerie en ligne") { ChampNomGalerie().id(etat.idConcours) }
            Divider().overlay(Theme.bordure)
            // Plusieurs concours le même jour (HUGO 02/12/2026) : un fichier par concours, XML FFE ou Excel.
            Group {
            Text("Les fichiers du concours").font(.system(size: 13, weight: .semibold))
            Text("Un fichier par concours du jour (Hunter, Club, Amateur…) : XML du SIF ou de FFE Compet, ou ton Excel fait à la main quand il n'y a pas de XML. Le 1er garde ses numéros d'épreuve, le 2e prend +100, le 3e +200… (l'Amateur passe en premier tout seul). HM Timing envoie les vrais numéros : l'app retrouve la bonne épreuve d'après le dossard et le cheval.")
                .font(.system(size: 11)).foregroundStyle(Theme.texteTresDiscret)
            ForEach(Array(etat.fichiersConcours.enumerated()), id: \.element.id) { i, f in
                HStack(alignment: .center, spacing: 10) {
                    Text(f.concours.format.rawValue)
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Theme.accent.opacity(0.18)))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(f.nomFichier) · \(ReunionConcours.genre(f.concours))").font(.system(size: 13))
                        Text("\(f.concours.epreuves.count) épreuves · \(f.concours.nombreEngages) engagés\(f.dates.isEmpty ? "" : " · " + f.dates) · \(f.numeros)")
                            .font(.system(size: 12)).foregroundStyle(Theme.texteDiscret)
                    }
                    Spacer()
                    if i > 0 && etat.fichiersConcours.count > 1 {
                        Button("Mettre en premier") { etat.mettreEnPremier(f.chemin) }
                            .buttonStyle(BoutonStyle()).disabled(etat.moteur.actif)
                            .help("Ce fichier garde ses numéros d'épreuve, les autres sont renumérotés (seulement avant de démarrer la journée).")
                    }
                    Button("Retirer") { etat.retirerFichierFFE(f.chemin) }.buttonStyle(BoutonStyle())
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).stroke(Theme.bordure))
            }
            if !etat.reglages.fichiersFFE.isEmpty && etat.fichiersConcours.count < etat.reglages.fichiersFFE.count {
                Text("Un fichier du concours n'est plus lisible (déplacé ?) : retire-le puis ajoute-le de nouveau.")
                    .font(.system(size: 12)).foregroundStyle(Theme.erreur)
            }
            HStack {
                if let c = etat.concours {
                    Text("Total : \(c.epreuves.count) épreuves · \(c.nombreEngages) engagés")
                        .font(.system(size: 12)).foregroundStyle(Theme.texteDiscret)
                } else {
                    Text("Aucun fichier chargé (reconnu tout seul : SIF, FFE Compet ou Excel).")
                        .font(.system(size: 13)).foregroundStyle(Theme.texteDiscret)
                }
                Spacer()
                if etat.concours != nil {
                    Button("Recharger") { etat.rechargerFFE() }.buttonStyle(BoutonStyle())
                    Button("Voir les épreuves") { montrerEpreuves = true }.buttonStyle(BoutonStyle())
                }
                Button("Ajouter un fichier… (XML ou Excel)") { etat.choisirFichierFFE() }.buttonStyle(BoutonStyle(principal: true))
            }
            if etat.moteur.actif && etat.fichiersConcours.count > 1 {
                Text("Un fichier ajouté ou rechargé pendant le tri compte à partir du prochain « Démarrer la journée ».")
                    .font(.system(size: 11)).foregroundStyle(Theme.texteTresDiscret)
            }
            }
            if let e = etat.erreurFFE {
                Text(e).font(.system(size: 12)).foregroundStyle(Theme.erreur)
            }
            }
            Divider().overlay(Theme.bordure)
            ConcoursRangesView()
            Divider().overlay(Theme.bordure)
            // ① Les chronos du concours (maquette « Pistes et chronos » validée par HUGO le 25/11/2026)
            Text("Les chronos du concours").font(.system(size: 13, weight: .semibold))
            Text("Un chrono = un ordinateur HM Timing (une ou plusieurs pistes), ou une page d'incrustation Horse & Comp (une piste). Ajoute-en autant qu'il y en a sur le terrain.")
                .font(.system(size: 11)).foregroundStyle(Theme.texteTresDiscret)
            ForEach($etat.reglages.chronos) { $c in
                LigneChrono(chrono: $c, moteur: etat.moteur)
            }
            HStack {
                Button("＋ Ajouter un HM Timing") {
                    etat.reglages.chronos.append(.init(genre: .hmTiming, nom: etat.reglages.nomLibre(.hmTiming)))
                }
                .buttonStyle(BoutonStyle())
                Button("＋ Ajouter un Horse & Comp") {
                    etat.reglages.chronos.append(.init(genre: .horseComp, nom: etat.reglages.nomLibre(.horseComp)))
                }
                .buttonStyle(BoutonStyle())
            }
            Ligne("Corriger les codes avec le chrono") {
                Picker("", selection: $etat.reglages.corrigerAvecChrono) {
                    Text("Oui : propositions d'après le chrono").tag(true)
                    Text("Non : info seule (accueil et iPhone)").tag(false)
                }
                .labelsHidden()
                .fixedSize()
                .onChange(of: etat.reglages.corrigerAvecChrono) { v in etat.moteur.reglerCorrection(v) }
                .help("« Info seule » : le chrono s'affiche sur l'accueil et les iPhone, mais l'app ne change aucun code ; les photos partent avec le code du photographe.")
            }
            Ligne("Fin de tour tolérée") {
                Stepper("\(etat.reglages.finDeTourSecondes) s après l'arrivée", value: $etat.reglages.finDeTourSecondes, in: 0...60, step: 5)
            }
            Ligne("Latence au changement") {
                Stepper("\(etat.reglages.latenceSecondes) s", value: $etat.reglages.latenceSecondes, in: 0...30)
            }
            Ligne("Attente du chrono") {
                Stepper("\(etat.reglages.attenteChronoMinutes) min au plus, puis la photo part avec son code",
                        value: $etat.reglages.attenteChronoMinutes, in: 1...15)
            }
            Ligne("Photos en _00") {
                Stepper("attendent \(etat.reglages.attente00Minutes) min une photo de code", value: $etat.reglages.attente00Minutes, in: 0...10)
            }
            Ligne("Rush automatique") {
                Stepper(etat.reglages.rushAutoPhotos == 0 ? "jamais tout seul (bouton « Rush » seulement)"
                        : "dès \(etat.reglages.rushAutoPhotos) photos à valider, tout part avec le code du photographe",
                        value: $etat.reglages.rushAutoPhotos, in: 0...200, step: 10)
                    .help("Les propositions du chrono restent dans « À valider › À reprendre au calme ».")
            }
            Ligne("Photos traitées en même temps") {
                Stepper(etat.reglages.photosEnMemeTemps == 0
                        ? "automatique : jusqu'à \(RegleRegulateur.plafond(reglage: 0)) sur ce Mac pendant une rafale"
                        : "jusqu'à \(etat.reglages.photosEnMemeTemps) pendant une rafale",
                        value: $etat.reglages.photosEnMemeTemps, in: 0...16)
                    .help("Pendant une rafale, toutes ces files travaillent ensemble, en priorité basse : Lightroom passe toujours avant. Au calme, l'app en garde moins pour laisser le Mac léger. Pris en compte au prochain démarrage du tri.")
            }
            ChoixChemin(titre: "Passages pour le mode entraînement (facultatif)",
                        aide: "Fichier JSON des passages d'un ancien concours : remplace les HM Timing pour s'entraîner.",
                        chemin: $etat.reglages.fichierPassagesEntrainement, fichier: true, types: [.json])
            Text("Aucune correction n'est appliquée seule : chaque proposition du chrono va dans « À valider ».")
                .font(.system(size: 11)).foregroundStyle(Theme.texteTresDiscret)

            // ② Les pistes : chacune choisit son chrono, et sa piste dans ce chrono
            Divider().overlay(Theme.bordure)
            Text("Les pistes").font(.system(size: 13, weight: .semibold))
            Text("Pour chaque piste, choisis son chrono. Si un HM Timing chronomètre plusieurs pistes, choisis aussi laquelle.")
                .font(.system(size: 11)).foregroundStyle(Theme.texteTresDiscret)
            HStack {
                Text("Piste").frame(minWidth: 90, maxWidth: 160, alignment: .leading)
                Text("Photographe").frame(minWidth: 90, maxWidth: 150, alignment: .leading)
                Text("Chrono").frame(minWidth: 140, maxWidth: 210, alignment: .leading)
                Text("Piste dans ce chrono").frame(minWidth: 130, maxWidth: 190, alignment: .leading)
                Spacer()
            }
            .font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.texteDiscret)
            ForEach($etat.reglages.pistes) { $piste in
                HStack {
                    TextField("Piste", text: $piste.nom).textFieldStyle(.roundedBorder).frame(minWidth: 90, maxWidth: 160)
                    TextField("Photographe", text: $piste.photographe).textFieldStyle(.roundedBorder).frame(minWidth: 90, maxWidth: 150)
                    Picker("", selection: $piste.chrono) {
                        Text(etat.reglages.chronos.count == 1 ? etat.reglages.chronos[0].nom : "Trouvé tout seul").tag("")
                        ForEach(etat.reglages.chronos) { c in Text("\(c.genre == .horseComp ? "H&C" : "HM") · \(c.nom)").tag(c.id.uuidString) }
                        Text("Aucun chrono").tag(ReglagesConcours.Piste.aucun)
                    }
                    .labelsHidden().frame(minWidth: 140, maxWidth: 210)
                    .onChange(of: piste.chrono) { _ in piste.sourceChrono = "" }
                    pisteDansChrono($piste).frame(minWidth: 130, maxWidth: 190, alignment: .leading)
                    Spacer()
                    Button("Retirer") { etat.reglages.pistes.removeAll { $0.id == piste.id } }
                        .buttonStyle(BoutonStyle()).fixedSize()
                        .disabled(etat.reglages.pistes.count <= 1)
                }
            }
            Text("Les iPhone de l'app Piste voient ces pistes. Si un chrono tombe, seules ses pistes passent « sans vérification » ; les autres continuent.")
                .font(.system(size: 11)).foregroundStyle(Theme.texteTresDiscret)
            Button("＋ Ajouter une piste") {
                etat.reglages.pistes.append(.init(nom: "Piste \(etat.reglages.pistes.count + 1)", photographe: ""))
            }
            .buttonStyle(BoutonStyle())
        }
    }

    /// « Piste dans ce chrono » : les pistes vues dans le HM Timing choisi ; une seule pour Horse & Comp.
    @ViewBuilder
    private func pisteDansChrono(_ piste: Binding<ReglagesConcours.Piste>) -> some View {
        let p = piste.wrappedValue
        if p.chrono == ReglagesConcours.Piste.aucun {
            Text("photos gardées avec leur code").font(.system(size: 12)).foregroundStyle(Theme.texteTresDiscret)
        } else if let c = etat.reglages.chronoDe(p), c.genre == .horseComp {
            Text("une seule piste").font(.system(size: 12)).foregroundStyle(Theme.texteTresDiscret)
        } else {
            Picker("", selection: piste.sourceChrono) {
                Text("Trouvée toute seule").tag("")
                ForEach(etat.sourcesChrono(etat.reglages.chronoDe(p), plus: p.sourceChrono), id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden()
        }
    }

    private var carteDossiers: some View {
        Carte(titre: SectionReglages.dossiers.rawValue,
              sousTitre: "Les dossiers de ce Mac : réception des boîtiers et Lightroom.") {
            ChoixChemin(titre: "Dossier de réception", aide: "Là où les boîtiers déposent les photos.",
                        chemin: $etat.reglages.dossierReception)
            ChoixChemin(titre: "Import Lightroom", aide: "Dossier surveillé par l'import automatique de Lightroom.",
                        chemin: $etat.reglages.dossierImportLightroom)
            ChoixChemin(titre: "Travail Lightroom", aide: "Là où Lightroom range les photos importées.",
                        chemin: $etat.reglages.dossierTravailLightroom)
            Text("Le dossier du NAS du stand se règle dans « 5. NAS du stand ».")
                .font(.system(size: 11)).foregroundStyle(Theme.texteTresDiscret)
        }
    }

    private var carteCopies: some View {
        Carte(titre: SectionReglages.copies.rawValue,
              sousTitre: "Copies faites à partir de l'original, qui n'est jamais recompressé.") {
            Group {
            Text("Serveur local").font(.system(size: 13, weight: .semibold))
            ChoixChemin(titre: "Fichier .cube", aide: nil, chemin: $etat.reglages.cubeServeur,
                        fichier: true, types: [UTType(filenameExtension: "cube") ?? .data])
            Ligne("Côté le plus long") {
                Stepper("\(etat.reglages.coteServeur) px", value: $etat.reglages.coteServeur, in: 800...4000, step: 100)
            }
            Ligne("Qualité JPEG") {
                Stepper("\(etat.reglages.qualiteServeur) %", value: $etat.reglages.qualiteServeur, in: 30...100, step: 2)
            }
            }
            Divider().overlay(Theme.bordure)
            Text("Galerie en ligne").font(.system(size: 13, weight: .semibold))
            Toggle("Même fichier .cube que le serveur local", isOn: $etat.reglages.cubeGalerieIdentique)
            if !etat.reglages.cubeGalerieIdentique {
                ChoixChemin(titre: "Fichier .cube galerie", aide: nil, chemin: $etat.reglages.cubeGalerie,
                            fichier: true, types: [UTType(filenameExtension: "cube") ?? .data])
            }
            Ligne("Côté le plus long") {
                Stepper("\(etat.reglages.coteGalerie) px", value: $etat.reglages.coteGalerie, in: 800...4000, step: 100)
            }
            Ligne("Qualité JPEG") {
                Stepper("\(etat.reglages.qualiteGalerie) %", value: $etat.reglages.qualiteGalerie, in: 30...100, step: 2)
            }
            Toggle("Numéro incrusté en haut à gauche (galerie seulement)", isOn: $etat.reglages.numeroIncruste)
            Text("Métadonnées gardées sur la galerie : copyright et auteur.")
                .font(.system(size: 11)).foregroundStyle(Theme.texteTresDiscret)
        }
    }

    private var carteLightroom: some View {
        Carte(titre: SectionReglages.lightroom.rawValue) {
            Toggle("Utiliser le dossier tampon (originaux envoyés à Lightroom par lots)", isOn: $etat.reglages.tamponActif)
            if etat.reglages.tamponActif {
                ChoixChemin(titre: "Dossier tampon", aide: nil, chemin: $etat.reglages.dossierTampon)
                Ligne("Taille d'un lot") {
                    Stepper("\(etat.reglages.tailleLot) photos", value: $etat.reglages.tailleLot, in: 5...200, step: 5)
                }
                Ligne("Import forcé si un boîtier se tait") {
                    Stepper("\(etat.reglages.silenceBoitierMinutes) min", value: $etat.reglages.silenceBoitierMinutes, in: 1...30)
                }
                Toggle("Retarder le lot si Lightroom est occupé", isOn: $etat.reglages.retarderSiLightroomOccupe)
            }
            Text("Avant le déplacement : écriture IPTC dans l'original (code, cavalier, cheval, épreuve, CHUTE), sans toucher l'image.")
                .font(.system(size: 11)).foregroundStyle(Theme.texteTresDiscret)
            Divider().overlay(Theme.bordure)
            HStack {
                Button("Créer les collections dynamiques Lightroom") {
                    if let u = etat.creerCollectionsLightroom() { etat.montrerDansLeFinder(u) }
                }
                .buttonStyle(BoutonStyle()).disabled(etat.reglages.cheminFFE.isEmpty)
                .help("Une collection par épreuve (code #NN_ dans un champ, pas rejetée, prise pendant le concours), comme l'ancien outil.")
            }
            Text("Dans Lightroom : clic droit sur « Collections » › Importer des paramètres de collection dynamique, puis choisir les fichiers .lrsmcol.")
                .font(.system(size: 11)).foregroundStyle(Theme.texteTresDiscret)
        }
    }

    private var carteCommandes: some View {
        Carte(titre: SectionReglages.commandes.rawValue,
              sousTitre: "Les listings de chaque concours et les commandes sont gardés dans un dossier partagé par iCloud entre les Mac du stand. Le prix se règle par concours, dans l'écran Commandes.") {
            ChoixChemin(titre: "Dossier des listings et commandes", aide: "Pas choisi : iCloud Drive › Tri-photo Listings",
                        chemin: $etat.reglages.dossierListings)
            if !etat.reglages.dossierListings.isEmpty {
                Button("Revenir à iCloud Drive › Tri-photo Listings") { etat.reglages.dossierListings = "" }.buttonStyle(BoutonStyle())
            }
            Text(etat.archives.message.isEmpty ? "En changeant de dossier, tout son contenu y est déplacé. \(etat.archives.listings.count) concours gardés, \(etat.archives.commandes.count) commandes."
                                               : etat.archives.message)
                .font(.system(size: 11)).foregroundStyle(Theme.texteDiscret)
            Divider()
            CarteCodeChiffres()
            Divider()
            Text("Serveur de vente du stand : les packs y partent tout seuls, on les encaisse au comptoir (appli Comptoir avec le lecteur Zettle, ou espèces) et Groom Pix prévient quand un pack est payé. L'appli Comptoir (iPad) prend cette adresse et ce jeton toute seule, sur le même wifi.")
                .font(.system(size: 11)).foregroundStyle(Theme.texteDiscret).fixedSize(horizontal: false, vertical: true)
            Ligne("Adresse du serveur") {
                TextField("192.168.1.10 (vide : les packs restent dans Groom Pix)", text: $etat.reglages.adresseServeurVente)
                    .textFieldStyle(.roundedBorder)
            }
            if !etat.reglages.adresseServeurVente.isEmpty {
                Ligne("Jeton du poste") {
                    SecureField("Admin du serveur › Postes › « Groom Pix » › 🔑 (gardé dans le trousseau)", text: Binding(
                        get: { etat.jetonServeurVente },
                        set: { etat.jetonServeurVente = $0.trimmingCharacters(in: .whitespacesAndNewlines) }))
                        .textFieldStyle(.roundedBorder)
                }
                HStack {
                    Button(testVenteEnCours ? "Essai en cours…" : "Tester la connexion") {
                        testVenteEnCours = true
                        Task {
                            let r = await etat.suiviVente.tester(adresse: etat.reglages.adresseServeurVente, jeton: etat.jetonServeurVente)
                            testVente = r
                            testVenteEnCours = false
                            if r.ok { await etat.suiviVente.tour() }
                        }
                    }
                    .buttonStyle(BoutonStyle()).disabled(testVenteEnCours)
                    if let t = testVente {
                        Text(t.ok ? "✓ " + t.texte : t.texte).font(.system(size: 11)).foregroundStyle(t.ok ? Theme.ok : Theme.erreur)
                    } else {
                        TexteSuiviVente(suivi: etat.suiviVente)
                    }
                }
            }
            Divider()
            Text("Admin du stand (boîte noire) : Groom Pix lit les commandes de ton admin actuel toutes les 5 minutes, en lecture seule, avec le compte « groompix ». Ce Mac doit être branché sur le réseau du stand.")
                .font(.system(size: 11)).foregroundStyle(Theme.texteDiscret).fixedSize(horizontal: false, vertical: true)
            Ligne("Adresse de l'admin") {
                TextField("190.160.40.5 (vide : pas de lecture)", text: $etat.reglages.adresseAdminStand).textFieldStyle(.roundedBorder)
            }
            if !etat.reglages.adresseAdminStand.isEmpty {
                Ligne("Identifiant") {
                    TextField("groompix", text: $etat.reglages.identifiantAdminStand).textFieldStyle(.roundedBorder)
                }
                Ligne("Mot de passe") {
                    SecureField("Gardé dans le trousseau du Mac", text: $etat.motDePasseAdminStand).textFieldStyle(.roundedBorder)
                }
                HStack(alignment: .top) {
                    Button(testAdminEnCours ? "Lecture en cours…" : "Tester la lecture") {
                        testAdminEnCours = true
                        Task {
                            await etat.boiteNoire.lireAdmin(etat)
                            testAdminEnCours = false
                        }
                    }
                    .buttonStyle(BoutonStyle()).disabled(testAdminEnCours)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(etat.boiteNoire.etatAdmin).font(.system(size: 11)).foregroundStyle(Theme.texteDiscret)
                        TexteComptoirAdmin(c: etat.comptoirAdmin)
                        if etat.boiteNoire.etatAdmin.contains("certificat") {
                            Button("Oublier le certificat") { ClientAdminStand.oublierCertificat(adresse: etat.reglages.adresseAdminStand) }
                                .buttonStyle(BoutonPlat()).font(.system(size: 11))
                                .help("À faire seulement si le serveur du stand a été réinstallé : le prochain certificat vu sera retenu.")
                        }
                        if !etat.boiteNoire.champsAdmin.isEmpty {
                            Text("Champs lus : " + etat.boiteNoire.champsAdmin.joined(separator: ", "))
                                .font(.system(size: 10)).foregroundStyle(Theme.texteTresDiscret).textSelection(.enabled)
                        }
                    }
                }
            }
        }
    }

    private var carteMemoire: some View {
        Carte(titre: SectionReglages.memoire.rawValue,
              sousTitre: "La mémoire (vignettes seulement) est partagée entre les stands par iCloud et n'est jamais remise à zéro. Les détections tournent au calme et ne font que proposer.") {
            ChoixChemin(titre: "Dossier de la mémoire", aide: "Pas choisi : iCloud Drive › Tri-photo Mémoire",
                        chemin: $etat.reglages.dossierMemoire)
            HStack {
                if !etat.reglages.dossierMemoire.isEmpty {
                    Button("Revenir à iCloud Drive › Tri-photo Mémoire") { etat.reglages.dossierMemoire = "" }.buttonStyle(BoutonStyle())
                }
                if etat.ancienDossierMemoire != nil {
                    Button("Finir le déplacement") { etat.finirDeplacementMemoire() }.buttonStyle(BoutonStyle())
                }
            }
            Text(etat.messageMemoire.isEmpty ? "En changeant de dossier, tout le contenu de la mémoire actuelle y est déplacé (rien n'est perdu ni doublé)."
                                             : etat.messageMemoire)
                .font(.system(size: 11)).foregroundStyle(etat.messageMemoire.isEmpty ? Theme.texteTresDiscret : Theme.texteDiscret)
            Toggle("Détections en tâche de fond pendant le tri", isOn: $etat.reglages.detectionsActives)
            Divider().overlay(Theme.bordure)
            Toggle("Copier les meilleures photos de chaque remise des prix (_99) dans Google Drive", isOn: $etat.reglages.remisesActives)
            if etat.reglages.remisesActives {
                ChoixChemin(titre: "Dossier Google Drive", aide: "Un dossier de Google Drive sur ce Mac (app Google Drive), partagé avec l'organisation",
                            chemin: $etat.reglages.dossierRemises)
                Ligne("Photos par remise") {
                    Stepper("\(etat.reglages.photosParRemise) photos", value: $etat.reglages.photosParRemise, in: 1...60)
                }
                Ligne("Remise finie après") {
                    Stepper("\(etat.reglages.attenteRemiseMinutes) min sans nouvelle photo _99", value: $etat.reglages.attenteRemiseMinutes, in: 2...60)
                }
                Text("Choix : netteté, visages (nets, yeux ouverts), ressemblance aux « Meilleures » de la mémoire ; les photos floues, du sol ou de code sont écartées, celles que tu marques « Meilleure » (M) passent d'abord. Ce sont les copies du serveur (avec le .cube) qui partent, une seule fois, un dossier par épreuve.")
                    .font(.system(size: 11)).foregroundStyle(Theme.texteTresDiscret)
                if !etat.moteur.resume.remises.message.isEmpty {
                    Text(etat.moteur.resume.remises.message).font(.system(size: 12)).foregroundStyle(Theme.texteDiscret)
                }
            }
        }
    }

    // MARK: - 5. NAS du stand (retours du 29/11 : tout ce qui part vers le NAS au même endroit)

    @State private var testNAS: (ok: Bool, texte: String)?

    private var carteNAS: some View {
        let chemin = etat.reglages.dossierServeurLocal
        let branche = !chemin.isEmpty && FileManager.default.fileExists(atPath: chemin)
        return VStack(alignment: .leading, spacing: 16) {
            Carte(titre: SectionReglages.nas.rawValue,
                  sousTitre: "Tout ce qui part vers le disque réseau du stand. Chemin d'une photo, de gauche à droite :") {
                HStack(spacing: 8) {
                    EtapeChemin(titre: "Boîtier", detail: "dossier de réception")
                    Image(systemName: "arrow.right").foregroundStyle(Theme.accent)
                    EtapeChemin(titre: "NAS du stand", detail: "copie \(etat.reglages.coteServeur) px + .cube\nun dossier par épreuve", fort: true)
                    Image(systemName: "arrow.right").foregroundStyle(Theme.accent)
                    EtapeChemin(titre: "Galerie du stand", detail: "relit le NAS\n(écrans de vente)", fort: !etat.reglages.urlGalerieStand.isEmpty)
                    Text("·").foregroundStyle(Theme.texteTresDiscret)
                    EtapeChemin(titre: "Original", detail: "→ Lightroom\n(jamais sur le NAS)")
                }
            }
            Carte(titre: "① Disque du NAS") {
                HStack {
                    Voyant(texte: chemin.isEmpty ? "pas choisi" : branche ? "branché" : "introuvable : est-il monté ?", etat: chemin.isEmpty ? nil : branche)
                    Spacer()
                }
                ChoixChemin(titre: "Dossier du NAS sur ce Mac",
                            aide: "Le partage SMB monté sur le Mac (ex. /Volumes/DATA). Les dossiers des épreuves y sont créés.",
                            chemin: $etat.reglages.dossierServeurLocal)
                if !chemin.isEmpty {
                    let epreuve = etat.concours?.epreuves.first?.nomDossier ?? "07 PRO 3 GP"
                    Ligne("Exemple de rangement") {
                        Text("\(URL(fileURLWithPath: chemin).lastPathComponent) › \(epreuve) › DR__7563-49.JPG")
                            .font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Theme.texteDiscret).lineLimit(1).truncationMode(.middle)
                    }
                }
                Text("Les sous-dossiers prennent le nom des épreuves FFE, nettoyé (sans parenthèses ni tirets). Les photos _00 ou sans code vont dans « À attribuer » de l'épreuve.")
                    .font(.system(size: 11)).foregroundStyle(Theme.texteTresDiscret)
                HStack {
                    Button("Tester le NAS") { testNAS = ReglagesView.testerNAS(chemin) }
                        .buttonStyle(BoutonStyle(principal: true)).disabled(chemin.isEmpty)
                    if branche {
                        Button("Ouvrir") { etat.montrerDansLeFinder(URL(fileURLWithPath: chemin)) }.buttonStyle(BoutonStyle())
                    }
                    if let t = testNAS {
                        Text(t.ok ? "✓ " + t.texte : t.texte).font(.system(size: 11)).foregroundStyle(t.ok ? Theme.ok : Theme.erreur)
                    }
                }
            }
            Carte(titre: "② Galerie du stand (écrans de vente)",
                  sousTitre: "Elle relit les dossiers du NAS qui ont reçu des photos. Vide : pas de rafraîchissement.") {
            Ligne("Adresse") {
                TextField("https://190.160.40.5 (vide : pas de rafraîchissement)", text: $etat.reglages.urlGalerieStand)
                    .textFieldStyle(.roundedBorder)
            }
            if !etat.reglages.urlGalerieStand.isEmpty {
                Ligne("Identifiant · mot de passe") {
                    TextField("Identifiant", text: $etat.reglages.identifiantGalerieStand).textFieldStyle(.roundedBorder).frame(width: 180)
                    SecureField("Mot de passe (gardé dans le trousseau)", text: Binding(
                        get: { etat.motDePasseGalerie },
                        set: { etat.motDePasseGalerie = $0 }))
                        .textFieldStyle(.roundedBorder)
                }
                Ligne("Rafraîchir la galerie") {
                    Stepper(etat.reglages.minutesGalerieStand == 0
                            ? "en direct : toutes les 30 s pendant une rafale, et 10 s après la dernière photo"
                            : "toutes les \(etat.reglages.minutesGalerieStand) min au plus, et à la fin de chaque rafale",
                            value: $etat.reglages.minutesGalerieStand, in: 0...30)
                        .help("Tout en bas (0) : en direct. Seuls les dossiers qui ont reçu des photos sont relus, jamais à chaque photo.")
                }
                HStack {
                    Button(testStandEnCours ? "Essai en cours…" : "Tester la connexion") {
                        guard let c = etat.configGalerieStand() else { return }
                        testStandEnCours = true
                        testStand = nil
                        EssaiGalerieStand.tester(c) { ok, m in
                            Task { @MainActor in testStandEnCours = false; testStand = (ok, m) }
                        }
                    }
                    .buttonStyle(BoutonStyle()).disabled(testStandEnCours)
                    Button("Rafraîchir maintenant") {
                        if etat.moteur.actif {
                            etat.moteur.rafraichirGalerie()
                        } else if let c = etat.configGalerieStand() {
                            // Sans tri en cours : on demande tout de suite à la galerie de chercher les nouveaux dossiers.
                            testStandEnCours = true
                            testStand = nil
                            EssaiGalerieStand.chercherNouveauxDossiers(c) { ok, m in
                                Task { @MainActor in testStandEnCours = false; testStand = (ok, m) }
                            }
                        }
                    }
                    .buttonStyle(BoutonStyle()).disabled(testStandEnCours)
                    if !etat.reglages.empreinteGalerieStand.isEmpty {
                        Button("Oublier le certificat du serveur") { etat.reglages.empreinteGalerieStand = "" }
                            .buttonStyle(BoutonStyle())
                            .help("À faire seulement si le serveur du stand a changé de certificat.")
                    }
                    if let t = testStand {
                        Text(t.ok ? "✓ " + t.texte : t.texte).font(.system(size: 11))
                            .foregroundStyle(t.ok ? Theme.ok : Theme.erreur)
                    } else if let g = etat.moteur.resume.galerie, !g.message.isEmpty {
                        Text(g.message).font(.system(size: 11)).foregroundStyle(g.ok == false ? Theme.erreur : Theme.texteDiscret)
                    }
                }
                Text("Les copies partent au fil de l'eau ; la galerie ne relit que les dossiers qui ont reçu des photos, toutes les X minutes au plus. Pas de requête à chaque photo.")
                    .font(.system(size: 11)).foregroundStyle(Theme.texteTresDiscret)
            }
            }
            Carte(titre: "③ Sauvegarde des originaux sur un 2e disque (option)") {
                Toggle("Copier chaque original sur un 2e disque", isOn: $etat.reglages.sauvegardeActive)
                if etat.reglages.sauvegardeActive {
                    ChoixChemin(titre: "Disque de sauvegarde",
                                aide: "Chaque original, tel qu'il arrive du boîtier, y est copié sous son nouveau nom, dans un dossier par jour.",
                                chemin: $etat.reglages.dossierSauvegarde)
                }
            }
            Carte(titre: "④ Test au démarrage") {
                Toggle("Photo test à chaque « Démarrer la journée »", isOn: $etat.reglages.testAuDemarrage)
                Text("Une photo test fait tout le trajet (IPTC, copie, NAS, Lightroom) et chaque étape est vérifiée. Rien ne part en ligne.")
                    .font(.system(size: 11)).foregroundStyle(Theme.texteTresDiscret)
            }
        }
    }

    // MARK: - Import FileZilla (HUGO 29/11)

    @State private var sitesFileZilla: [SiteFileZilla] = []
    @State private var messageFileZilla = ""

    private func importerFileZilla() {
        let p = NSOpenPanel()
        p.title = "Fichier FileZilla (export ou sitemanager.xml)"
        p.allowedContentTypes = [.xml]
        p.showsHiddenFiles = true
        let dossierFZ = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/filezilla", isDirectory: true)
        if FileManager.default.fileExists(atPath: dossierFZ.path) { p.directoryURL = dossierFZ }
        guard p.runModal() == .OK, let u = p.url, let d = try? Data(contentsOf: u) else { return }
        let sites = ImportFileZilla.lire(d)
        if sites.isEmpty {
            messageFileZilla = "Aucun site trouvé dans ce fichier."
        } else if sites.count == 1 {
            appliquerFileZilla(sites[0])
        } else {
            sitesFileZilla = sites
        }
    }

    private func appliquerFileZilla(_ site: SiteFileZilla) {
        etat.reglages.adresseFTPGalerie = site.hote
        etat.reglages.protocoleGalerie = site.protocole
        etat.reglages.portGalerie = site.port == site.protocole.portParDefaut ? 0 : site.port
        etat.reglages.identifiantGalerie = site.identifiant
        if !site.dossierDistant.isEmpty { etat.reglages.dossierGalerie = site.dossierDistant }
        if let m = site.motDePasse, !m.isEmpty { etat.motDePasseGalerieEnLigne = m }
        messageFileZilla = "« \(site.nom) » importé" + (site.motDePasseChiffre
            ? ". Mot de passe protégé par le mot de passe principal de FileZilla : tape-le ci-dessous."
            : site.motDePasse == nil ? ". FileZilla n'avait pas gardé le mot de passe : tape-le ci-dessous." : ", mot de passe rangé dans le trousseau.")
            + " Clique « Tester la connexion »."
    }

    /// Écrit un petit fichier dans le NAS, le relit et l'efface.
    static func testerNAS(_ chemin: String) -> (ok: Bool, texte: String) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: chemin) else { return (false, "Introuvable : le NAS est-il monté (Finder › Aller › Se connecter au serveur) ?") }
        let f = URL(fileURLWithPath: chemin).appendingPathComponent(".test-groompix-\(UUID().uuidString)")
        let donnees = Data("Groom Pix".utf8)
        do {
            try donnees.write(to: f)
            let relu = try Data(contentsOf: f)
            try? fm.removeItem(at: f)
            guard relu == donnees else { return (false, "Écrit mais pas relu pareil.") }
            let libre = (try? URL(fileURLWithPath: chemin).resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity
            return (true, "écriture et lecture OK" + (libre.map { " · \(ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file)) libres" } ?? ""))
        } catch {
            return (false, "Écriture impossible : \(error.localizedDescription)")
        }
    }

    private var carteEnvois: some View {
        Carte(titre: SectionReglages.envois.rawValue) {
            galerieEnLigne
            Divider().overlay(Theme.bordure)
            RegulateurUniFiView()
            Divider().overlay(Theme.bordure)
            accesDistance
            Divider().overlay(Theme.bordure)
            Toggle("Loupedeck CT : piloter Groom Pix et afficher l'état du stand (ce Mac seulement)",
                   isOn: Binding(get: { etat.loupedeckActif }, set: { etat.loupedeckActif = $0 }))
            Text("Le module « Groom Pix » du logiciel Loupedeck lit l'état chaque seconde, sans réseau. Le couper ne change rien au tri.")
                .font(.system(size: 11)).foregroundStyle(Theme.texteTresDiscret)
        }
    }

    private var carteCloture: some View {
        Carte(titre: SectionReglages.cloture.rawValue,
              sousTitre: "Chaque soir : « Clôturer la journée ». Le dernier jour : « Clôturer le concours ». L'app vérifie que tous les envois vers la galerie sont finis, puis produit le fichier d'attribution des cavaliers.") {
            ChoixChemin(titre: "Fichier d'attribution dans", aide: "Pas choisi : dans le dossier « Clôtures » de l'app.",
                        chemin: $etat.reglages.dossierClotures)
            HStack {
                Button("Créer le fichier d'attribution de début") {
                    if let u = etat.creerFichierDebut() { etat.montrerDansLeFinder(u) }
                }
                .buttonStyle(BoutonStyle()).disabled(etat.reglages.cheminFFE.isEmpty)
                .help("Fait tout seul au démarrage de la journée s'il n'existe pas encore.")
                Button("Engagés terrain…") { etat.montrerTerrain = true }.buttonStyle(BoutonStyle())
                Text("\(etat.engagesTerrain.count) engagés terrain").font(.system(size: 12)).foregroundStyle(Theme.texteDiscret)
            }
            Text("Début : « \(etat.fichierDebut.lastPathComponent) » (lignes 80, 00 et 99 comprises). Fin : « \(etat.fichierFin.lastPathComponent) », au format HMV, avec les engagés terrain.")
                .font(.system(size: 11)).foregroundStyle(Theme.texteTresDiscret)
            if !etat.messageAttribution.isEmpty {
                Text(etat.messageAttribution).font(.system(size: 12)).foregroundStyle(Theme.texteDiscret)
            }
            HStack {
                Button(GenreCloture.journee.rawValue + "…") { etat.cloture = .journee }.buttonStyle(BoutonStyle())
                Button(GenreCloture.finale.rawValue + "…") { etat.cloture = .finale }.buttonStyle(BoutonStyle())
            }
        }
    }

    /// Galerie en ligne : réglée comme un site dans FileZilla, ou écrite dans un dossier du Mac (sans connexion).
    @ViewBuilder
    private var galerieEnLigne: some View {
        let versDossier = etat.reglages.galerieVersDossier
        Text("Galerie en ligne").font(.system(size: 13, weight: .semibold))
        Ligne("Envoi") {
            Picker("", selection: $etat.reglages.galerieVersDossier) {
                Text("Par internet (FTP)").tag(false)
                Text("Dans un dossier du Mac").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 320)
        }
        Ligne("Dossier du concours") {
            Text(Etat.prefixeGalerie)
                .font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.texteDiscret)
            TextField(etat.nomConcoursFichier.isEmpty ? "nom au choix" : "vide : « \(etat.nomConcoursFichier) »",
                      text: $etat.reglages.nomDossierGalerie)
                .textFieldStyle(.roundedBorder).frame(width: 260)
        }
        Text("Les photos du concours vont dans le dossier « \(etat.dossierConcoursGalerie) » \(versDossier ? "(créé dans le dossier choisi ci-dessous)" : "(créé dans le dossier distant)"). Le début est toujours « AUTOCODE_ », puis le nom choisi (en majuscules, sans accent, les espaces deviennent des tirets). Le nom des photos ne change pas. Si ce nom change en cours de concours, les photos repartent dans le nouveau dossier ; l'ancien n'est pas touché.")
            .font(.system(size: 11)).foregroundStyle(Theme.texteTresDiscret)
        if versDossier {
            ChoixChemin(titre: "Dossier de la galerie",
                        aide: "Pas encore choisi : rien n'est écrit. Un disque externe convient.",
                        chemin: $etat.reglages.dossierLocalGalerie)
            Text("Pas de connexion au concours : les copies de la galerie (même taille, même .cube, numéro incrusté) sont écrites dans ce dossier, à plat, et il est tenu à jour comme la galerie en ligne (ajouts, remplacements, photos retirées mises à la Corbeille). Au bureau, il suffit de l'envoyer en ligne.")
                .font(.system(size: 11)).foregroundStyle(Theme.texteTresDiscret)
            HStack {
                Button(testEnCours ? "Essai en cours…" : "Tester le dossier") { testerGalerie() }
                    .buttonStyle(BoutonStyle()).disabled(testEnCours || etat.reglages.dossierLocalGalerie.isEmpty)
                Button("Mettre à jour maintenant") { etat.moteur.envoyerGalerieMaintenant() }
                    .buttonStyle(BoutonStyle()).disabled(!etat.moteur.actif)
                if !etat.reglages.dossierLocalGalerie.isEmpty {
                    Button("Ouvrir") { etat.montrerDansLeFinder(URL(fileURLWithPath: etat.reglages.dossierLocalGalerie)) }
                        .buttonStyle(BoutonStyle())
                }
                if !testGalerie.isEmpty {
                    Text(testGalerie).font(.system(size: 11)).foregroundStyle(testGalerieOK == false ? Theme.erreur : Theme.ok)
                } else if let g = etat.moteur.resume.galerieEnLigne {
                    Text(g.aFaire == 0 ? "\(g.enLigne) photos dans le dossier, à jour." : g.message)
                        .font(.system(size: 11)).foregroundStyle(g.ok == false ? Theme.erreur : Theme.texteDiscret)
                }
            }
            Ligne("Auteur par défaut") {
                TextField("Écrit dans la photo si le boîtier n'a pas de photographe (photo de synchro)", text: $etat.reglages.auteurGalerie)
                    .textFieldStyle(.roundedBorder)
            }
            Text("Envoyer ce dossier en ligne (au bureau)").font(.system(size: 13, weight: .semibold)).padding(.top, 6)
            Text("Avec la connexion ci-dessous : seules les photos nouvelles ou remplacées partent, celles retirées du dossier sont supprimées en ligne. Un envoi coupé reprend où il s'était arrêté.")
                .font(.system(size: 11)).foregroundStyle(Theme.texteTresDiscret)
        }
        connexionGalerie(versDossier: versDossier)
    }

    /// La connexion FTP / SFTP (comme dans FileZilla) : pour la galerie en ligne, ou pour envoyer le dossier au bureau.
    @ViewBuilder
    private func connexionGalerie(versDossier: Bool) -> some View {
        HStack {
            Button("Importer depuis FileZilla…") { importerFileZilla() }.buttonStyle(BoutonStyle())
                .help("Choisis le fichier exporté par FileZilla (Fichier › Exporter…) ou son sitemanager.xml : hôte, port, protocole, identifiant, mot de passe et dossier distant sont remplis.")
            if !messageFileZilla.isEmpty {
                Text(messageFileZilla).font(.system(size: 11)).foregroundStyle(Theme.texteDiscret).fixedSize(horizontal: false, vertical: true)
            }
        }
        .confirmationDialog("Quel site de FileZilla ?", isPresented: Binding(get: { !sitesFileZilla.isEmpty }, set: { if !$0 { sitesFileZilla = [] } })) {
            ForEach(sitesFileZilla) { site in
                Button("\(site.nomComplet) (\(site.hote))") { appliquerFileZilla(site); sitesFileZilla = [] }
            }
            Button("Annuler", role: .cancel) { sitesFileZilla = [] }
        }
        Ligne("Protocole") {
            Picker("", selection: $etat.reglages.protocoleGalerie) {
                ForEach(ConfigGalerieEnLigne.Protocole.allCases) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden().frame(width: 220)
            Text("comme dans FileZilla (Gestionnaire de sites › Protocole / Chiffrement)")
                .font(.system(size: 11)).foregroundStyle(Theme.texteTresDiscret)
        }
        Ligne("Hôte · port") {
            TextField(versDossier ? "ftp.mon-site.fr" : "ftp.mon-site.fr (vide : pas d'envoi)", text: $etat.reglages.adresseFTPGalerie)
                .textFieldStyle(.roundedBorder)
            TextField("\(etat.reglages.protocoleGalerie.portParDefaut)", value: $etat.reglages.portGalerie, format: .number.grouping(.never))
                .textFieldStyle(.roundedBorder).frame(width: 70)
                .help("Vide ou 0 : port habituel (\(etat.reglages.protocoleGalerie.portParDefaut)).")
        }
        if !etat.reglages.adresseFTPGalerie.isEmpty {
            Ligne("Identifiant · mot de passe") {
                TextField("Identifiant", text: $etat.reglages.identifiantGalerie).textFieldStyle(.roundedBorder).frame(width: 180)
                SecureField("Mot de passe (gardé dans le trousseau)", text: Binding(
                    get: { etat.motDePasseGalerieEnLigne },
                    set: { etat.motDePasseGalerieEnLigne = $0 }))
                    .textFieldStyle(.roundedBorder)
            }
            Ligne("Dossier distant") {
                TextField("/www/album (toutes les photos à plat dans ce dossier)", text: $etat.reglages.dossierGalerie)
                    .textFieldStyle(.roundedBorder)
            }
            if etat.reglages.protocoleGalerie == .ftpsExplicite || etat.reglages.protocoleGalerie == .ftpsImplicite {
                Toggle("Accepter le certificat du serveur même s'il n'est pas reconnu", isOn: $etat.reglages.accepterCertificatGalerie)
            }
            if !versDossier {
                Ligne("Quand envoyer") {
                    Picker("", selection: $etat.reglages.galerieLaNuit) {
                        Text("Au fil de l'eau").tag(false)
                        Text("La nuit").tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 220)
                    if etat.reglages.galerieLaNuit {
                        Stepper("à partir de \(etat.reglages.heureNuitGalerie) h", value: $etat.reglages.heureNuitGalerie, in: 0...23)
                        Stepper("jusqu'à \(etat.reglages.heureMatinGalerie) h", value: $etat.reglages.heureMatinGalerie, in: 0...23)
                    }
                }
            }
            Ligne("Débit maximum") {
                Stepper(etat.reglages.limiteKoGalerie == 0 ? "sans limite" : "\(etat.reglages.limiteKoGalerie) Ko/s",
                        value: $etat.reglages.limiteKoGalerie, in: 0...20_000, step: 250)
            }
            if versDossier {
                HStack {
                    Button(testFTPEnCours ? "Essai en cours…" : "Tester la connexion") { testerConnexionFTP() }
                        .buttonStyle(BoutonStyle()).disabled(testFTPEnCours || envoiDossierEnCours)
                    Button(envoiDossierEnCours ? "Envoi en cours…" : "Envoyer ce dossier en ligne") { envoyerDossierEnLigne() }
                        .buttonStyle(BoutonStyle(principal: true))
                        .disabled(envoiDossierEnCours || etat.reglages.dossierLocalGalerie.isEmpty)
                    if !envoiDossier.isEmpty {
                        Text(envoiDossier).font(.system(size: 11))
                            .foregroundStyle(envoiDossierOK == false ? Theme.erreur : (envoiDossierOK == true ? Theme.ok : Theme.texteDiscret))
                    }
                }
            } else {
                Ligne("Auteur par défaut") {
                    TextField("Écrit dans la photo si le boîtier n'a pas de photographe (photo de synchro)", text: $etat.reglages.auteurGalerie)
                        .textFieldStyle(.roundedBorder)
                }
                HStack {
                    Button(testEnCours ? "Essai en cours…" : "Tester la connexion") { testerGalerie() }
                        .buttonStyle(BoutonStyle()).disabled(testEnCours)
                    Button("Envoyer maintenant") { etat.moteur.envoyerGalerieMaintenant() }
                        .buttonStyle(BoutonStyle()).disabled(!etat.moteur.actif)
                        .help("Sans attendre la nuit.")
                    if !testGalerie.isEmpty {
                        Text(testGalerie).font(.system(size: 11)).foregroundStyle(testGalerieOK == false ? Theme.erreur : Theme.ok)
                    } else if let g = etat.moteur.resume.galerieEnLigne {
                        Text(g.aFaire == 0 ? "\(g.enLigne) photos en ligne, à jour." : (g.attendLaNuit ? "\(g.aFaire) photos attendent la nuit." : g.message))
                            .font(.system(size: 11)).foregroundStyle(g.ok == false ? Theme.erreur : Theme.texteDiscret)
                    }
                }
                Text("Une photo qui existe déjà en ligne est remplacée, une nouvelle est ajoutée, une photo supprimée dans Lightroom est supprimée en ligne. Seules les photos envoyées par l'app sont touchées.")
                    .font(.system(size: 11)).foregroundStyle(Theme.texteTresDiscret)
            }
        }
    }

    private func testerConnexionFTP() {
        guard let g = etat.configGalerieFTP() else { return }
        testFTPEnCours = true
        envoiDossier = "Essai de la connexion…"
        envoiDossierOK = nil
        etat.moteur.testerGalerieEnLigne(g) { ok, message in
            Task { @MainActor in
                testFTPEnCours = false
                envoiDossierOK = ok
                envoiDossier = message
            }
        }
    }

    private func envoyerDossierEnLigne() {
        guard let g = etat.configGalerieFTP() else { return }
        envoiDossierEnCours = true
        envoiDossierOK = nil
        envoiDossier = "Comparaison du dossier avec ce qui est déjà en ligne…"
        // Le dossier distant des réglages, sans le dossier du concours : chaque dossier de concours du Mac part
        // dans le dossier du même nom en ligne.
        var racine = g
        racine.dossier = etat.reglages.dossierGalerie
        let base = etat.fichierEnvoiDossier
        GalerieEnLigne.envoyerDossiers(URL(fileURLWithPath: etat.reglages.dossierLocalGalerie, isDirectory: true),
                                       config: racine, etat: { sous in
            guard let sous else { return base }
            let nom = (base.lastPathComponent as NSString).deletingPathExtension + "--" + NomDossier.nettoyer(sous) + ".json"
            return base.deletingLastPathComponent().appendingPathComponent(nom)
        }) { _, _, message, fini, ok in
            Task { @MainActor in
                envoiDossier = message
                if fini {
                    envoiDossierEnCours = false
                    envoiDossierOK = ok
                }
            }
        }
    }

    /// Accès à distance : page web en lecture seule (tableau de bord + revue), protégée par un code.
    @ViewBuilder
    private var accesDistance: some View {
        Text("Accès à distance").font(.system(size: 13, weight: .semibold))
        Toggle("Montrer le tableau de bord et la revue à un autre Mac ou un PC (lecture seule)", isOn: $etat.reglages.accesDistance)
        if etat.reglages.accesDistance {
            Ligne("Code d'accès · port") {
                TextField("6 chiffres", text: $etat.reglages.codeAccesDistance).textFieldStyle(.roundedBorder).frame(width: 110)
                Button("Nouveau code") { etat.reglages.codeAccesDistance = String(Int.random(in: 100_000...999_999)) }
                    .buttonStyle(BoutonStyle())
                TextField("8090", value: $etat.reglages.portAccesDistance, format: .number.grouping(.never))
                    .textFieldStyle(.roundedBorder).frame(width: 70)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("Dans le navigateur de l'autre ordinateur, sur le même réseau que ce Mac :")
                    .font(.system(size: 11)).foregroundStyle(Theme.texteDiscret)
                ForEach(AccesDistance.adresses(port: etat.reglages.portAccesDistance), id: \.self) { a in
                    Text(a).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                }
                Text("puis le code. Rien ne peut être réglé ni changé depuis cette page.")
                    .font(.system(size: 11)).foregroundStyle(Theme.texteTresDiscret)
                if !etat.etatAccesDistance.isEmpty {
                    Text(etat.etatAccesDistance).font(.system(size: 11))
                        .foregroundStyle(etat.etatAccesDistance.hasPrefix("En marche") ? Theme.ok : Theme.erreur)
                }
            }
        }
    }

    private func testerGalerie() {
        guard let g = etat.configGalerieEnLigne() else { return }
        testEnCours = true
        testGalerie = ""
        etat.moteur.testerGalerieEnLigne(g) { ok, message in
            Task { @MainActor in
                testEnCours = false
                testGalerieOK = ok
                testGalerie = message
            }
        }
    }
}

/// Une ligne « libellé : réglage ».
struct Ligne<Contenu: View>: View {
    var libelle: String
    @ViewBuilder var contenu: () -> Contenu

    init(_ libelle: String, @ViewBuilder contenu: @escaping () -> Contenu) {
        self.libelle = libelle
        self.contenu = contenu
    }

    var body: some View {
        HStack {
            Text(libelle).font(.system(size: 13)).foregroundStyle(Theme.texteDiscret).frame(width: 220, alignment: .leading)
            contenu()
            Spacer(minLength: 0)
        }
    }
}

/// Choix d'un dossier (ou d'un fichier) avec son chemin et son état.
struct ChoixChemin: View {
    var titre: String
    var aide: String?
    @Binding var chemin: String
    var fichier = false
    var types: [UTType] = []

    private var existe: Bool {
        var estDossier: ObjCBool = false
        return !chemin.isEmpty && FileManager.default.fileExists(atPath: chemin, isDirectory: &estDossier)
            && estDossier.boolValue != fichier
    }

    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(titre).font(.system(size: 13))
                Text(chemin.isEmpty ? (aide ?? "Pas encore choisi") : (chemin as NSString).abbreviatingWithTildeInPath)
                    .font(.system(size: 11)).foregroundStyle(Theme.texteDiscret)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if !chemin.isEmpty {
                Pastille(texte: existe ? "Trouvé" : "Introuvable", genre: existe ? .ok : .attention)
            }
            Button("Choisir…", action: choisir).buttonStyle(BoutonStyle())
        }
    }

    private func choisir() {
        let p = NSOpenPanel()
        p.title = titre
        p.canChooseDirectories = !fichier
        p.canChooseFiles = fichier
        p.canCreateDirectories = !fichier
        p.allowsMultipleSelection = false
        if fichier && !types.isEmpty { p.allowedContentTypes = types }
        if !chemin.isEmpty { p.directoryURL = URL(fileURLWithPath: chemin).deletingLastPathComponent() }
        if p.runModal() == .OK, let url = p.url { chemin = url.path }
    }
}

/// Panneau de droite : ce qui manque avant de démarrer la journée.
struct PretADemarrer: View {
    @EnvironmentObject var etat: Etat
    @State private var moteurActif = false

    var body: some View {
        let v = etat.verifications
        VStack(alignment: .leading, spacing: 12) {
            Text("Prêt à démarrer ?").font(.system(size: 14, weight: .semibold))
            ForEach(v) { c in
                HStack(alignment: .top, spacing: 8) {
                    Circle().fill(c.ok ? Theme.ok : Theme.orange).frame(width: 8, height: 8).padding(.top, 5)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(c.id).font(.system(size: 13))
                        Text(c.detail).font(.system(size: 11)).foregroundStyle(Theme.texteDiscret)
                    }
                }
            }
            if moteurActif {
                if etat.modificationsEnAttente {
                    Button("Appliquer les modifications") { etat.appliquerModifications() }
                        .buttonStyle(BoutonStyle(principal: true))
                        .padding(.top, 8)
                }
                Button("Arrêter le tri") { etat.arreterJournee() }
                    .buttonStyle(BoutonStyle())
                    .padding(.top, 8)
                Text("Le tri tourne. Les photos en cours finissent proprement.")
                    .font(.system(size: 11)).foregroundStyle(Theme.texteTresDiscret)
            } else {
                Button("Démarrer la journée") { etat.demarrerJournee() }
                    .buttonStyle(BoutonStyle(principal: true))
                    .padding(.top, 8)
                Text("Le démarrage reste possible avec un point orange (le .cube est facultatif) ; les dossiers, eux, sont obligatoires.")
                    .font(.system(size: 11)).foregroundStyle(Theme.texteTresDiscret)
            }
            if let e = etat.erreurDemarrage {
                Text(e).font(.system(size: 12)).foregroundStyle(Theme.erreur)
            }
            Divider().overlay(Theme.bordure).padding(.vertical, 4)
            Text("Mode entraînement").font(.system(size: 13, weight: .semibold))
            Text("Rejouer les photos d'un ancien concours dans le dossier de réception, pour tester sans risque.")
                .font(.system(size: 11)).foregroundStyle(Theme.texteDiscret)
            Button("Ouvrir le mode entraînement…") { etat.montrerEntrainement = true }
                .buttonStyle(BoutonStyle())
            Spacer()
        }
        .padding(16)
        .onReceive(etat.moteur.$actif) { moteurActif = $0 }
    }
}

/// Liste des épreuves du fichier FFE, avec le nom du dossier qui sera créé sur le serveur local.
struct EpreuvesView: View {
    var concours: Concours?
    @Environment(\.dismiss) private var fermer

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(concours?.nom ?? "Aucun concours").font(.system(size: 16, weight: .semibold))
                    if let c = concours {
                        Text("\(c.format.rawValue) · n° \(c.numero) · \(c.epreuves.count) épreuves · \(c.nombreEngages) engagés")
                            .font(.system(size: 12)).foregroundStyle(Theme.texteDiscret)
                    }
                }
                Spacer()
                Button("Fermer") { fermer() }.buttonStyle(BoutonStyle()).keyboardShortcut(.cancelAction)
            }
            Table(concours?.epreuves ?? []) {
                TableColumn("N°") { e in Text(e.numero) }.width(44)
                TableColumn("N° FFE") { e in Text(e.numeroFFE ?? "").foregroundStyle(Theme.texteDiscret) }.width(50)
                TableColumn("Épreuve") { e in Text(e.nom) }
                TableColumn("Concours") { e in Text(e.nomConcours ?? "") }.width(80)
                TableColumn("Date") { e in Text(e.date) }.width(90)
                TableColumn("Heure") { e in Text(e.heure) }.width(50)
                TableColumn("Piste") { e in Text(e.piste) }.width(120)
                TableColumn("Engagés") { e in Text("\(e.engages.count)") }.width(60)
                TableColumn("Dossier sur le serveur") { e in Text(e.nomDossier).foregroundStyle(Theme.texteDiscret) }
            }
        }
        .padding(20)
        .frame(minWidth: 900, minHeight: 500)
        .background(Theme.fond)
    }
}

/// Modèles de concours : enregistrer les réglages actuels (« CSO 4 pistes ») ou repartir d'un modèle.
struct ModelesView: View {
    @EnvironmentObject var etat: Etat
    @State private var nom = ""
    @State private var modeles: [String] = Stockage.modeles()
    @State private var message = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Modèles de concours").font(.system(size: 18, weight: .semibold))
            Carte(titre: "Enregistrer les réglages actuels comme modèle",
                  sousTitre: "Tout est gardé sauf le nom du concours et le fichier FFE.") {
                HStack {
                    TextField("ex. CSO 4 pistes", text: $nom).textFieldStyle(.roundedBorder).frame(width: 260)
                    Button("Enregistrer") {
                        etat.enregistrerModele(nom: nom)
                        message = "Modèle « \(NomDossier.nettoyer(nom)) » enregistré."
                        nom = ""
                        modeles = Stockage.modeles()
                    }
                    .buttonStyle(BoutonStyle(principal: true))
                    .disabled(NomDossier.nettoyer(nom).isEmpty)
                }
            }
            Carte(titre: "Repartir d'un modèle") {
                if modeles.isEmpty {
                    Text("Aucun modèle pour l'instant.").font(.system(size: 13)).foregroundStyle(Theme.texteDiscret)
                }
                ForEach(modeles, id: \.self) { m in
                    HStack {
                        Text(m).font(.system(size: 13))
                        Spacer()
                        Button("Charger") {
                            etat.chargerModele(nom: m)
                            message = "Réglages du modèle « \(m) » chargés."
                        }
                        .buttonStyle(BoutonStyle())
                    }
                }
            }
            if !message.isEmpty {
                Text(message).font(.system(size: 12)).foregroundStyle(Theme.ok)
            }
        }
    }
}

/// Un chrono dans les réglages : HM Timing (nom, adresse, codes) ou Horse & Comp (nom, page, zones), avec son voyant.
struct LigneChrono: View {
    @EnvironmentObject var etat: Etat
    @ObservedObject private var moteur: Moteur
    @Binding var chrono: ReglagesConcours.ChronoConcours
    @State private var test: (ok: Bool, texte: String)?
    @State private var enTest = false

    init(chrono: Binding<ReglagesConcours.ChronoConcours>, moteur: Moteur) {
        _chrono = chrono
        _moteur = ObservedObject(wrappedValue: moteur)
    }

    var body: some View {
        // deux lignes : les champs, puis le voyant et les boutons (rien n'est écrasé dans une fenêtre moyenne)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text(chrono.genre == .hmTiming ? "HM TIMING" : "HORSE & COMP")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Theme.surAccent)
                    .lineLimit(1).fixedSize()
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(chrono.genre == .hmTiming ? Theme.accent : Theme.orange, in: RoundedRectangle(cornerRadius: 4))
                TextField("Nom du chrono", text: $chrono.nom).textFieldStyle(.roundedBorder).frame(minWidth: 120, maxWidth: 200)
                if chrono.genre == .hmTiming {
                    TextField("Adresse (192.168.1.20:8080)", text: $chrono.adresse).textFieldStyle(.roundedBorder)
                        .frame(minWidth: 150, maxWidth: 240)
                    SecureField("Code régie", text: $chrono.codeRegie).textFieldStyle(.roundedBorder).frame(minWidth: 80, maxWidth: 110)
                    SecureField("Code tech", text: $chrono.codeTech).textFieldStyle(.roundedBorder).frame(minWidth: 80, maxWidth: 110)
                } else {
                    Text(chrono.urlIncrustation.isEmpty ? "Page d'incrustation à régler" : chrono.urlIncrustation)
                        .font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                        .frame(minWidth: 120, maxWidth: 300, alignment: .leading)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 10) {
                voyant
                Spacer(minLength: 8)
                if chrono.genre == .hmTiming {
                    Button(enTest ? "Test en cours…" : "Tester") { tester() }
                        .buttonStyle(BoutonStyle()).fixedSize()
                        .disabled(enTest || !chrono.pret)
                } else {
                    Button(chrono.zones["dossard"] == nil ? "Régler la page et les zones…" : "Page et zones…") {
                        etat.captureChoisie = chrono.id.uuidString
                        etat.montrerCapture = true
                    }
                    .buttonStyle(BoutonStyle(principal: chrono.zones["dossard"] == nil)).fixedSize()
                }
                Toggle("Branché", isOn: $chrono.actif).toggleStyle(.switch).fixedSize()
                    .help("Débranché : le chrono reste réglé mais l'app ne l'interroge plus (« Appliquer les modifications » pendant le tri).")
                Button("Retirer") { etat.reglages.chronos.removeAll { $0.id == chrono.id } }
                    .buttonStyle(BoutonStyle()).fixedSize()
                    .help("Les pistes de ce chrono passent « trouvé tout seul ».")
            }
        }
        .padding(10)
        .background(Theme.carte, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.bordure))
    }

    /// Vert : répond ; orange : ne répond pas ; gris : pas encore interrogé (tri arrêté).
    private var voyant: some View {
        let e = moteur.resume.chrono?.liens.first { $0.id == chrono.id.uuidString }
        let v: (Color, String) = {
            if !chrono.actif { return (Theme.texteTresDiscret, "débranché") }
            if let e {
                switch e.ok {
                case .some(true): return (Theme.ok, "répond" + (e.sources.isEmpty ? "" : " · " + e.sources.joined(separator: ", ")))
                case .some(false): return (Theme.orange, e.erreur.isEmpty ? "ne répond pas" : e.erreur)
                case .none: return (Theme.texteTresDiscret, "en attente…")
                }
            }
            if let t = test { return (t.ok ? Theme.ok : Theme.orange, t.texte) }
            if chrono.genre == .horseComp {
                let cap = etat.captures[chrono.id.uuidString]
                return (cap?.ouverte == true ? Theme.ok : Theme.texteTresDiscret, cap?.etatPage ?? (chrono.zones["dossard"] == nil ? "zones à dessiner" : "page fermée"))
            }
            return (Theme.texteTresDiscret, chrono.pret ? "pas encore testé" : "adresse à régler")
        }()
        return HStack(spacing: 5) {
            Circle().fill(v.0).frame(width: 8, height: 8)
            Text(v.1).font(.system(size: 12)).foregroundStyle(v.0)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func tester() {
        enTest = true
        test = nil
        TestChrono.tester(etat.reglages.lien(chrono)) { ok, texte in
            Task { @MainActor in
                test = (ok, texte)
                enTest = false
            }
        }
    }
}

/// Une case du petit schéma « où vont les photos » (Réglages › NAS du stand).
struct EtapeChemin: View {
    var titre: String
    var detail: String
    var fort = false

    var body: some View {
        VStack(spacing: 3) {
            Text(titre).font(.system(size: 12.5, weight: .semibold))
            Text(detail).font(.system(size: 10.5)).foregroundStyle(Theme.texteDiscret).multilineTextAlignment(.center)
        }
        .padding(8)
        .frame(maxWidth: .infinity, minHeight: 58)
        .background(Theme.fond, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(fort ? Theme.accent : Theme.bordure, lineWidth: 1))
    }
}

/// Dernier tour du serveur de vente (« ✓ 12 commandes au serveur, 3 payées » ou l'erreur).
struct TexteSuiviVente: View {
    @ObservedObject var suivi: SuiviServeurVente
    var body: some View {
        if !suivi.etat.isEmpty {
            Text(suivi.etat).font(.system(size: 11)).foregroundStyle(suivi.ok == false ? Theme.erreur : Theme.texteDiscret)
        }
    }
}

/// Objectif du concours en cours, en packs : affiché sur l'iPad du stand (anneaux et barre de couleur).
/// « Prendre N » propose les packs vendus au même concours la dernière fois.
struct ChampObjectif: View {
    @ObservedObject var boite: BoiteNoire
    var concours: String
    var nom: String
    /// Lu seulement quand le nom change (pas à chaque affichage des Réglages).
    var ventes: () -> [VenteNoire]
    @State private var propose: Int?
    @State private var proposeCA: Double?
    @ObservedObject private var verrou = VerrouChiffres.partage

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                TextField("0", value: Binding(get: { boite.objectifs[concours] ?? 0 },
                                              set: { boite.fixerObjectif(concours: concours, packs: $0) }), format: .number)
                    .textFieldStyle(.roundedBorder).frame(width: 70).monospacedDigit()
                Text("packs").font(.system(size: 13)).foregroundStyle(Theme.texteDiscret)
                if let propose, (boite.objectifs[concours] ?? 0) == 0 {
                    Button("Prendre \(propose)") { boite.fixerObjectif(concours: concours, packs: propose) }
                        .buttonStyle(BoutonStyle()).help("Packs vendus au même concours la dernière fois")
                }
                Spacer()
            }
            HStack(spacing: 8) {
                if verrou.cache {
                    Text(VerrouChiffres.euros(boite.objectifsCA[concours] ?? 0)).font(.system(size: 13)).blur(radius: 4)
                    Text("de chiffre sur le week-end").font(.system(size: 13)).foregroundStyle(Theme.texteDiscret)
                    BoutonCadenas()
                } else {
                    TextField("0", value: Binding(get: { boite.objectifsCA[concours] ?? 0 },
                                                  set: { boite.fixerObjectifCA(concours: concours, euros: $0) }), format: .number)
                        .textFieldStyle(.roundedBorder).frame(width: 90).monospacedDigit()
                    Text("€ de chiffre sur le week-end").font(.system(size: 13)).foregroundStyle(Theme.texteDiscret)
                    if let p = proposeCA, (boite.objectifsCA[concours] ?? 0) == 0 {
                        Button("Prendre \(Commande.euros(p))") { boite.fixerObjectifCA(concours: concours, euros: p) }
                            .buttonStyle(BoutonStyle()).help("Chiffre du même concours la dernière fois")
                    }
                }
                Spacer()
            }
            Text(concours.isEmpty ? "Donne d'abord un nom au concours (ou ajoute son fichier FFE)."
                                  : "Les packs sont montrés sur l'iPad du stand ; le chiffre reste caché derrière le code. 0 : pas d'objectif.")
                .font(.system(size: 11)).foregroundStyle(Theme.texteTresDiscret)
        }
        .disabled(concours.isEmpty)
        .task(id: concours + "|" + nom) {
            try? await Task.sleep(nanoseconds: 400_000_000)     // on attend que la frappe du nom se calme
            if Task.isCancelled { return }
            let v = ventes()
            propose = boite.objectifPropose(concours: concours, nom: nom, ventes: v)
            proposeCA = boite.objectifCAPropose(concours: concours, nom: nom, ventes: v)
        }
    }
}

/// Commandes de l'admin sur l'iPad Comptoir : dernière lecture, paiements pas encore notés dans l'admin.
struct TexteComptoirAdmin: View {
    @ObservedObject var c: ComptoirAdmin
    var body: some View {
        if !c.etat.isEmpty { Text("iPad Comptoir : " + c.etat).font(.system(size: 11)).foregroundStyle(Theme.texteDiscret) }
        ForEach(c.file, id: \.numero) { a in
            Text("Commande \(a.numero) payée \(a.paiement == "1" ? "CB" : "ES") sur l'iPad, pas encore notée dans l'admin\(a.erreur.isEmpty ? "" : " : " + a.erreur)")
                .font(.system(size: 11)).foregroundStyle(Theme.orange).fixedSize(horizontal: false, vertical: true)
        }
    }
}
