#!/bin/bash
# Fabrique « Groom Pix.app » dans build/ (Mac seulement, avec Xcode ou les outils en ligne de commande).
#
#   ./scripts/construire-app.sh            app pour ce Mac
#   ./scripts/construire-app.sh universel  app pour Mac Intel ET Mac à puce Apple (demande Xcode complet)
#   SANS_ESSAIS=1 ./scripts/construire-app.sh …   sans les essais (dépannage seulement)
#
# Avant de fabriquer l'app (analyse du 30/11/2026) : les tests (swift test) puis les essais extrêmes du moteur
# (rafale, photos abîmées, NAS débranché, plantage…) sur les photos d'essai. Si une photo est perdue, envoyée
# deux fois ou modifiée, l'app n'est PAS fabriquée : l'ancienne reste en place. À faire au bureau, jamais en
# concours (quelques minutes, le Mac travaille). Dossier des photos d'essai : PHOTOS_ESSAI, sinon celui du projet.
#
# L'app est signée « ad hoc » (sans compte développeur) : au premier lancement, clic droit > Ouvrir.
set -euo pipefail

ICI="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ICI"

# Version = jour de la construction + repère du code (analyse du 30/11/2026) : visible dans le menu Aide et
# « À propos », et donnée aux iPhone. « +modifié » : construite avec des changements pas encore enregistrés.
VERSION="$(date +%Y.%m.%d)"
CODE="$(git -C "$ICI" rev-parse --short HEAD 2>/dev/null || echo inconnu)"
if [ -n "$(git -C "$ICI" status --porcelain -- Sources Package.swift 2>/dev/null)" ]; then CODE="$CODE+modifié"; fi
NOM="Groom Pix"
APP="build/$NOM.app"

if [ -z "${SANS_ESSAIS:-}" ]; then
    PHOTOS_ESSAI="${PHOTOS_ESSAI:-$HOME/Desktop/claude/App concours/test/photo prise sur la piste}"
    echo "== Tests =="
    JT="$(mktemp)"
    if ! swift test > "$JT" 2>&1; then
        tail -n 30 "$JT"; rm -f "$JT"
        echo "ÉCHEC des tests : app pas fabriquée (l'ancienne reste en place)."; exit 1
    fi
    tail -n 3 "$JT"; rm -f "$JT"
    if [ -d "$PHOTOS_ESSAI" ]; then
        echo "== Essais extrêmes du moteur sur $PHOTOS_ESSAI =="
        if ! swift run -c release essai-extreme "$PHOTOS_ESSAI"; then
            echo "ÉCHEC des essais extrêmes : app pas fabriquée (l'ancienne reste en place)."
            exit 1
        fi
    else
        echo "ATTENTION : pas de photos d'essai ($PHOTOS_ESSAI) : essais extrêmes pas faits."
    fi
fi

if [ "${1:-}" = "universel" ]; then
    swift build -c release --arch arm64 --arch x86_64
    # chemin demandé à swift : il change selon la version (.build/apple/… ou .build/out/…)
    BINAIRE="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/TriPhotoMac"
else
    swift build -c release
    BINAIRE="$(swift build -c release --show-bin-path)/TriPhotoMac"
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BINAIRE" "$APP/Contents/MacOS/$NOM"

# Icône : Ressources/Icone-1024.png -> Groom Pix.icns
ICONSET="build/Icone.iconset"
rm -rf "$ICONSET"; mkdir -p "$ICONSET"
for t in 16 32 128 256 512; do
    sips -z $t $t Ressources/Icone-1024.png --out "$ICONSET/icon_${t}x${t}.png" >/dev/null
    d=$((t * 2))
    sips -z $d $d Ressources/Icone-1024.png --out "$ICONSET/icon_${t}x${t}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/$NOM.icns"
rm -rf "$ICONSET"
# icônes des deux thèmes (le Dock prend celle du thème choisi)
cp Ressources/Icone-bleuOr.png Ressources/Icone-graphite.png "$APP/Contents/Resources/"
# sons du Mac dans l'app : les bulles de notification ne savent jouer que les sons rangés dans l'app
cp /System/Library/Sounds/*.aiff "$APP/Contents/Resources/" 2>/dev/null || true

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>$NOM</string>
    <key>CFBundleDisplayName</key><string>$NOM</string>
    <key>CFBundleIdentifier</key><string>fr.hmtimings.triphoto</string>
    <key>CFBundleExecutable</key><string>$NOM</string>
    <key>CFBundleIconFile</key><string>$NOM</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$CODE</string>
    <key>GroomPixCode</key><string>$CODE</string>
    <key>CFBundleDevelopmentRegion</key><string>fr</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.photography</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSHumanReadableCopyright</key><string>© HM Photographie · photographie des sports équestres</string>
    <!-- HM Timing (http sur le réseau du concours) et la page d'incrustation Horses & Competitions -->
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsArbitraryLoads</key><true/>
        <key>NSAllowsLocalNetworking</key><true/>
    </dict>
    <key>NSLocalNetworkUsageDescription</key><string>Groom Pix lit le chrono HM Timing et parle aux iPhone des pistes sur le réseau du concours.</string>
    <!-- les iPhone de l'app Piste trouvent le Mac tout seuls -->
    <key>NSBonjourServices</key>
    <array><string>_triphoto._tcp</string></array>
</dict>
</plist>
PLIST

# Bureau synchronisé par iCloud : il ajoute des attributs Finder que codesign refuse (« detritus not allowed »).
xattr -cr "$APP"
# Signée avec le certificat « Apple Development » de HUGO s'il est sur le Mac : macOS accepte alors les
# notifications et le trousseau ne redemande pas l'accès à chaque nouvelle version. Sinon signature locale.
# par empreinte SHA-1 (2e colonne) : le nom seul est « ambiguous » quand deux certificats portent le même nom
IDENT="$(security find-identity -v -p codesigning 2>/dev/null | grep -m1 "Apple Development" | awk '{print $2}' || true)"
# signée hors du Bureau (iCloud y remet des attributs Finder que codesign refuse), puis recopiée
T="$(mktemp -d)"
ditto --noextattr "$APP" "$T/app.app"
xattr -cr "$T/app.app"
codesign --force --deep --sign "${IDENT:--}" "$T/app.app"
rm -rf "$APP"
ditto "$T/app.app" "$APP"
rm -rf "$T"
echo "Signée avec : ${IDENT:-signature locale}"
echo "Prêt : $ICI/$APP (version $VERSION · $CODE)"
