import AppKit
import CryptoKit
import LocalAuthentication
import SwiftUI
import TriPhotoCommun

/// Les chiffres de vente cachés derrière un code à 4 chiffres (HUGO 03/12/2026) : sans le code, tout l'écran reste
/// utilisable, seuls les montants et les totaux sont masqués. Au lancement c'est caché ; ça se referme tout seul
/// après 10 minutes sans toucher au Mac. Code oublié : Touch ID ou le mot de passe de session du Mac.
@MainActor
final class VerrouChiffres: ObservableObject {
    static let partage = VerrouChiffres()

    /// Trousseau : empreinte SHA-256 du code (jamais le code en clair).
    private static let compte = "code-chiffres"
    private static let inactiviteMax: TimeInterval = 600

    @Published private(set) var ouvert = false
    @Published private(set) var codeRegle = false
    /// Après 5 codes faux : on attend 30 s.
    @Published private(set) var bloqueJusqua: Date?
    private var essaisRates = 0
    private var derniereActivite = Date()
    private var moniteur: Any?
    private var minuterie: Timer?

    private init() {
        codeRegle = !Trousseau.lire(Self.compte).isEmpty
        moniteur = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel, .mouseMoved]) { [weak self] e in
            self?.derniereActivite = Date()
            return e
        }
        minuterie = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            Task { @MainActor in VerrouChiffres.partage.verifierInactivite() }
        }
    }

    /// Vrai quand les chiffres doivent être masqués (pas de code réglé : rien n'est caché).
    var cache: Bool { codeRegle && !ouvert }

    /// Un montant tel qu'il s'affiche : « •••• € » tant que c'est caché.
    static func euros(_ v: Double) -> String { partage.cache ? "•••• €" : Commande.euros(v) }

    private static func empreinte(_ code: String) -> String {
        SHA256.hash(data: Data(("groompix-chiffres|" + code).utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func codeValide(_ code: String) -> Bool { code.count == 4 && code.allSatisfy(\.isNumber) }

    /// Essaie un code. Faux : `bloqueJusqua` peut être posé.
    func essayer(_ code: String) -> Bool {
        if let b = bloqueJusqua, b > Date() { return false }
        guard Self.empreinte(code) == Trousseau.lire(Self.compte) else {
            essaisRates += 1
            if essaisRates >= 5 { bloqueJusqua = Date().addingTimeInterval(30); essaisRates = 0 }
            return false
        }
        essaisRates = 0
        bloqueJusqua = nil
        ouvrir()
        return true
    }

    /// Touch ID, sinon le mot de passe de session du Mac.
    func ouvrirAvecLeMac(raison: String = "voir les chiffres de vente") async -> Bool {
        let ctx = LAContext()
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else { return false }
        let ok = (try? await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: raison)) ?? false
        if ok { ouvrir() }
        return ok
    }

    func fermer() {
        withAnimation(.easeOut(duration: 0.2)) { ouvert = false }
    }

    private func ouvrir() {
        derniereActivite = Date()
        withAnimation(.easeOut(duration: 0.2)) { ouvert = true }
    }

    /// Nouveau code (vide : plus de code, les chiffres restent visibles). Seulement quand c'est ouvert.
    func regler(_ code: String) -> Bool {
        guard !codeRegle || ouvert else { return false }
        if code.isEmpty {
            Trousseau.ecrire(Self.compte, "")
            codeRegle = false
            return true
        }
        guard Self.codeValide(code) else { return false }
        Trousseau.ecrire(Self.compte, Self.empreinte(code))
        codeRegle = true
        ouvert = true          // on vient de le taper : on garde les chiffres visibles jusqu'à la prochaine fermeture
        derniereActivite = Date()
        return true
    }

    private func verifierInactivite() {
        if ouvert && codeRegle && Date().timeIntervalSince(derniereActivite) > Self.inactiviteMax { fermer() }
    }
}

/// Le cadenas : « Voir les chiffres » (demande le code) ou « Cacher les chiffres ».
struct BoutonCadenas: View {
    @ObservedObject var verrou = VerrouChiffres.partage
    @State private var saisie = false

    var body: some View {
        if verrou.codeRegle {
            Button {
                if verrou.ouvert { verrou.fermer() } else { saisie = true }
            } label: {
                Label(verrou.ouvert ? "Cacher les chiffres" : "Voir les chiffres",
                      systemImage: verrou.ouvert ? "lock.open" : "lock.fill")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(BoutonStyle())
            .help(verrou.ouvert ? "Masque les montants tout de suite" : "Code à 4 chiffres, ou Touch ID")
            .popover(isPresented: $saisie, arrowEdge: .bottom) { SaisieCode(fermer: { saisie = false }) }
        }
    }
}

/// Fenêtre du code : 4 chiffres, validé tout seul au 4e ; Touch ID / mot de passe du Mac en secours.
struct SaisieCode: View {
    @ObservedObject var verrou = VerrouChiffres.partage
    var fermer: () -> Void
    @State private var code = ""
    @State private var faux = false
    @FocusState private var focus: Bool

    var body: some View {
        VStack(spacing: 12) {
            Text("Code des chiffres").font(.system(size: 14, weight: .semibold))
            SecureField("4 chiffres", text: $code)
                .textFieldStyle(.roundedBorder).frame(width: 120).multilineTextAlignment(.center)
                .font(.system(size: 18, weight: .semibold)).monospacedDigit()
                .focused($focus)
                .onChange(of: code) { c in
                    let n = String(c.filter(\.isNumber).prefix(4))
                    if n != c { code = n; return }
                    faux = false
                    if n.count == 4 {
                        if verrou.essayer(n) { fermer() } else { faux = true; code = "" }
                    }
                }
                .offset(x: faux ? -4 : 0)
                .animation(faux ? .interpolatingSpring(stiffness: 900, damping: 12) : nil, value: faux)
            if let b = verrou.bloqueJusqua, b > Date() {
                Text("Trop d'essais : attends 30 secondes.").font(.system(size: 11)).foregroundStyle(Theme.erreur)
            } else if faux {
                Text("Code faux.").font(.system(size: 11)).foregroundStyle(Theme.erreur)
            }
            Button {
                Task { if await verrou.ouvrirAvecLeMac() { fermer() } }
            } label: {
                Label("Touch ID ou mot de passe du Mac", systemImage: "touchid").font(.system(size: 12))
            }
            .buttonStyle(BoutonPlat())
        }
        .padding(18)
        .onAppear { focus = true }
    }
}

/// Réglages › Commandes : choisir, changer ou retirer le code.
struct CarteCodeChiffres: View {
    @ObservedObject var verrou = VerrouChiffres.partage
    @State private var nouveau = ""
    @State private var message = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Code des chiffres").font(.system(size: 13, weight: .semibold))
            Text("Sans ce code, le stand utilise tout Groom Pix mais les montants et les totaux (Boîte noire, liste des commandes, exports) restent cachés. Ça se referme tout seul après 10 minutes sans toucher au Mac.")
                .font(.system(size: 11)).foregroundStyle(Theme.texteTresDiscret).fixedSize(horizontal: false, vertical: true)
            if verrou.codeRegle && !verrou.ouvert {
                HStack(spacing: 8) {
                    Text("Un code est réglé. Ouvre d'abord les chiffres pour le changer.").font(.system(size: 12)).foregroundStyle(Theme.texteDiscret)
                    BoutonCadenas()
                }
            } else {
                HStack(spacing: 8) {
                    SecureField(verrou.codeRegle ? "Nouveau code" : "4 chiffres", text: $nouveau)
                        .textFieldStyle(.roundedBorder).frame(width: 110).monospacedDigit()
                        .onChange(of: nouveau) { c in
                            let n = String(c.filter(\.isNumber).prefix(4))
                            if n != c { nouveau = n }
                        }
                    Button(verrou.codeRegle ? "Changer le code" : "Choisir ce code") {
                        if verrou.regler(nouveau) { message = "Code enregistré."; nouveau = "" } else { message = "Il faut 4 chiffres." }
                    }
                    .buttonStyle(BoutonStyle()).disabled(!VerrouChiffres.codeValide(nouveau))
                    if verrou.codeRegle {
                        Button("Retirer le code") { _ = verrou.regler(""); message = "Plus de code : les chiffres sont visibles." }
                            .buttonStyle(BoutonStyle())
                    }
                }
            }
            if !message.isEmpty { Text(message).font(.system(size: 11)).foregroundStyle(Theme.texteDiscret) }
        }
    }
}
