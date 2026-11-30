import Foundation

/// Version de cette app Mac, écrite par scripts/construire-app.sh à chaque construction (analyse du 30/11/2026) :
/// « 2026.11.30 » (jour de la construction) et le repère du code (« 42b201f »). On voit ainsi d'un coup d'œil
/// si la remorque A et la remorque B ont la même app. « dév. » : app lancée sans le script (essais).
enum VersionApp {
    static var jour: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dév." }
    static var code: String { Bundle.main.object(forInfoDictionaryKey: "GroomPixCode") as? String ?? "" }
    /// « 2026.11.30 · 42b201f »
    static var texte: String { code.isEmpty ? jour : "\(jour) · \(code)" }
}
