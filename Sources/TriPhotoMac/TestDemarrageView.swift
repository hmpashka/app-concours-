import SwiftUI
import TriPhotoCommun
import TriPhotoMoteur

/// Photo test du « Démarrer la journée » (demande HUGO 29/11/2026), côté Mac : lance le test du moteur (photo, IPTC,
/// copie, NAS, place, Lightroom) et ajoute ce que seule l'app connaît (chrono, fichier FFE, galeries, iPhone).
@MainActor
final class EtatTest: ObservableObject {
    @Published var etapes: [EtapeTest] = []
    @Published var enCours = false
    @Published var fini: Date?
    @Published var montrer = false

    var problemes: [EtapeTest] { etapes.filter { $0.etat == .probleme } }
    var toutVert: Bool { fini != nil && problemes.isEmpty }

    private func poser(_ e: EtapeTest) {
        if let i = etapes.firstIndex(where: { $0.id == e.id }) { etapes[i] = e } else { etapes.append(e) }
    }

    func lancer(_ etat: Etat) {
        guard !enCours else { return }
        let r = etat.reglages
        guard !r.dossierImportLightroom.isEmpty, !r.dossierServeurLocal.isEmpty, !r.dossierReception.isEmpty else { return }
        etapes = []
        fini = nil
        enCours = true
        montrer = true
        let cube = r.cubeServeur.isEmpty ? nil : try? FichierCube(fichier: URL(fileURLWithPath: r.cubeServeur))
        let c = ConfigTest(importLightroom: URL(fileURLWithPath: r.dossierImportLightroom, isDirectory: true),
                           travailLightroom: r.dossierTravailLightroom.isEmpty ? nil : URL(fileURLWithPath: r.dossierTravailLightroom, isDirectory: true),
                           serveur: URL(fileURLWithPath: r.dossierServeurLocal, isDirectory: true),
                           reception: URL(fileURLWithPath: r.dossierReception, isDirectory: true),
                           cube: cube, cote: r.coteServeur, qualite: r.qualiteServeur)
        var restants = 1                                   // le test du moteur, plus chaque essai réseau
        func unDeMoins() {
            restants -= 1
            if restants == 0 { enCours = false; fini = Date() }
        }

        // Fichier FFE (tout de suite)
        if let concours = etat.concours {
            poser(EtapeTest(id: "ffe", titre: "Fichier FFE", detail: "\(concours.epreuves.count) épreuves · \(concours.nombreEngages) engagés", etat: .ok))
        } else {
            poser(EtapeTest(id: "ffe", titre: "Fichier FFE", detail: "pas chargé : pas de noms dans les mots-clés ni de dossiers d'épreuves", etat: .probleme))
        }
        // iPhone Piste
        let n = etat.serveur.connectes.count
        poser(EtapeTest(id: "iphone", titre: "iPhone Piste", detail: n == 0 ? "aucun connecté pour l'instant" : "\(n) connecté\(n > 1 ? "s" : "")",
                        etat: n == 0 ? .neutre : .ok))
        // Galerie du stand
        if let g = etat.configGalerieStand() {
            restants += 1
            poser(EtapeTest(id: "stand", titre: "Galerie du stand"))
            let t = Date()
            EssaiGalerieStand.tester(g) { ok, m in
                Task { @MainActor [weak self] in
                    self?.poser(EtapeTest(id: "stand", titre: "Galerie du stand", detail: m, etat: ok ? .ok : .probleme, duree: Date().timeIntervalSince(t)))
                    unDeMoins()
                }
            }
        } else {
            poser(EtapeTest(id: "stand", titre: "Galerie du stand", detail: "pas réglée", etat: .neutre))
        }
        // Galerie en ligne (connexion seulement, rien n'est envoyé)
        if let g = etat.configGalerieEnLigne() {
            restants += 1
            poser(EtapeTest(id: "enligne", titre: "Galerie en ligne"))
            let t = Date()
            etat.moteur.testerGalerieEnLigne(g) { ok, m in
                Task { @MainActor [weak self] in
                    self?.poser(EtapeTest(id: "enligne", titre: "Galerie en ligne", detail: ok ? "connexion OK (rien n'a été envoyé)" : m,
                                          etat: ok ? .ok : .probleme, duree: Date().timeIntervalSince(t)))
                    unDeMoins()
                }
            }
        } else {
            poser(EtapeTest(id: "enligne", titre: "Galerie en ligne", detail: "pas réglée", etat: .neutre))
        }
        // Chrono : on regarde ce que le tri en cours en dit, au bout de quelques secondes
        poser(EtapeTest(id: "chrono", titre: "Chrono"))
        restants += 1
        Task { @MainActor [weak self] in
            for _ in 0..<15 {
                if etat.moteur.resume.chrono?.ok != nil { break }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            if let ch = etat.moteur.resume.chrono {
                let ok = ch.ok == true
                self?.poser(EtapeTest(id: "chrono", titre: "Chrono", detail: ok ? "\(etat.texteChronos) répond · \(ch.passages) passages" : (ch.erreur.isEmpty ? "ne répond pas" : ch.erreur),
                                      etat: ok ? .ok : .probleme))
            } else {
                self?.poser(EtapeTest(id: "chrono", titre: "Chrono", detail: "pas de chrono réglé : les photos partent avec le code du photographe", etat: .neutre))
            }
            unDeMoins()
        }
        // Le trajet de la photo test (moteur)
        TestDemarrage.lancer(c, etape: { e in
            Task { @MainActor [weak self] in self?.poser(e) }
        }, fini: {
            Task { @MainActor in unDeMoins() }
        })
    }
}

struct TestDemarrageView: View {
    @EnvironmentObject var etat: Etat
    @ObservedObject var test: EtatTest

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 16) {
                RoundedRectangle(cornerRadius: 6)
                    .fill(LinearGradient(colors: [Color(red: 0.055, green: 0.165, blue: 0.278), Color(red: 0.79, green: 0.64, blue: 0.29)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 120, height: 80)
                    .overlay(Text("PHOTO TEST\nGroom Pix\n#00_00").font(.system(size: 12, weight: .bold)).multilineTextAlignment(.center)
                        .foregroundStyle(.white))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Démarrer la journée : test de tout le circuit").font(.system(size: 17, weight: .semibold))
                    Text("Une photo test fait le trajet d'une vraie photo (30 s à 2 min, Lightroom compris). Rien ne part en ligne ; sur le NAS elle est effacée après relecture ; dans Lightroom, supprime-la d'un clic (TEST_GROOMPIX).")
                        .font(.system(size: 12)).foregroundStyle(Theme.texteDiscret).fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(spacing: 0) {
                ForEach(test.etapes) { e in
                    HStack(alignment: .top, spacing: 10) {
                        TestDemarrageView.icone(e.etat).frame(width: 20)
                        Text(e.titre).font(.system(size: 13, weight: .semibold)).frame(width: 170, alignment: .leading)
                        Text(e.detail).font(.system(size: 12)).foregroundStyle(e.etat == .probleme ? Theme.erreur : Theme.texteDiscret)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        if let d = e.duree {
                            Text(d < 10 ? String(format: "%.1f s", d) : "\(Int(d)) s").font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(Theme.texteTresDiscret)
                        }
                    }
                    .padding(.vertical, 6)
                    Divider().overlay(Theme.bordure)
                }
            }
            HStack {
                if test.enCours {
                    ProgressView().controlSize(.small)
                    Text("Test en cours… le tri a déjà démarré, tu peux fermer cette fenêtre.").font(.system(size: 12)).foregroundStyle(Theme.texteDiscret)
                } else if test.toutVert {
                    Text("✓ Tout est bon.").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ok)
                } else {
                    Text("\(test.problemes.count) problème\(test.problemes.count > 1 ? "s" : "") : à corriger avant les premières photos.")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.erreur)
                }
                Spacer()
                if !test.enCours && !test.toutVert {
                    Button("Ouvrir les réglages") { test.montrer = false; etat.ecran = .reglages }.buttonStyle(BoutonStyle())
                    Button("Refaire le test") { test.lancer(etat) }.buttonStyle(BoutonStyle())
                }
                Button("Fermer") { test.montrer = false }.buttonStyle(BoutonStyle(principal: true)).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 820)
        .background(Theme.panneau)
        .onChange(of: test.fini) { f in
            // tout vert : la fenêtre se ferme toute seule ; le résultat reste en haut de l'accueil
            if f != nil, test.toutVert {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if test.toutVert { test.montrer = false } }
            }
        }
    }

    @ViewBuilder
    static func icone(_ e: EtapeTest.Etat) -> some View {
        switch e {
        case .enCours: ProgressView().controlSize(.small)
        case .ok: Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.ok)
        case .probleme: Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.erreur)
        case .neutre: Image(systemName: "minus.circle").foregroundStyle(Theme.texteTresDiscret)
        }
    }
}
