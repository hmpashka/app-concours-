# Groom Pix (ex « Tri-photo ») : l'assistant du stand photo

App Mac native (Swift) + app iPhone « Groom Pix » pour les concours de HM Photographie. Elle remplace la version
Python (`tri-photos` du dépôt sporttiming, « v00 »), qui reste la référence fonctionnelle.

Noms : le code s'appelle `TriPhoto…`, l'app « Groom Pix », et ses dossiers de données gardent « Tri-photo »
(`~/Library/Application Support/Tri-photo/`, iCloud « Tri-photo Mémoire », « Tri-photo Listings ») pour ne rien
perdre. Le cahier des charges et les décisions de HUGO sont dans la mémoire du projet.

## Trajet d'une photo au concours

1. Les boîtiers (pistes 1 à 4) déposent leurs photos dans le **dossier de réception** du Mac.
2. Le **moteur** (`Sources/TriPhotoMoteur/Moteur.swift`, une fois par seconde, 3 à 8 photos en parallèle en
   priorité basse) : contrôle (mal transférée, photo de synchro QR, photo de code), code `#épreuve_dossard` vérifié
   avec le chrono (HM Timing ou Horse & Comp, « À valider » si doute), renommage `NOM-minute.JPG` (une seule fois).
3. **Copie .cube** (1 500 px) écrite dans la **boîte d'envoi** du Mac (`BoiteEnvoi.swift`), puis poussée vers le
   **NAS du stand** par un envoyeur à part : un NAS absent ou lent ne bloque jamais le tri ni Lightroom.
4. **IPTC écrit dans l'original** (sans recompression), original déposé dans l'import automatique de **Lightroom**
   (ou le dossier tampon, par lots). Il n'est retiré de la réception qu'une fois sa copie vérifiée.
5. **Suivi du dossier de travail Lightroom** (`SuiviLightroom.swift`) : photo supprimée → copie retirée du NAS ;
   code changé → copie refaite.
6. **Galerie du stand** rafraîchie par lots (`GalerieStand.swift`), **galerie en ligne** en FTP/SFTP
   (`GalerieEnLigne.swift`, numéro incrusté, régulateur UniFi `ReseauUniFi.swift`).
7. **Détections** au calme (mémoire partagée iCloud, `Memoire.swift`), **remises des prix** (_99) vers Google Drive.
8. **Clôture** : fichier d'attribution des cavaliers (`FichierEngages.swift`), « Au bureau » : index des archives.

Chaque photo a sa fiche dans `journal.sqlite` (`Journal.swift`) : reprise après plantage sans perte ni doublon.
Ce que l'app vit (NAS perdu, chrono injoignable…) est noté dans `journal-technique-<jour>.txt`
(`JournalTechnique.swift`, menu Aide › Journal technique du concours).

## Organisation du code

- `Sources/TriPhotoCommun` : partagé avec l'iPhone. FFE, codes, engagés, commandes, et le **langage du lien**
  Mac ↔ iPhone (`LienPiste.swift`, `LienPiste.version` à augmenter à chaque message ajouté ou changé).
- `Sources/TriPhotoMoteur` : le moteur photos, sans écran (voir le trajet ci-dessus).
- `Sources/TriPhotoMac` : l'app Mac (SwiftUI) : écrans, réglages, lien iPhone (`ServeurPiste.swift`), APNs,
  licence, Loupedeck, accès à distance.
- `iPhone/` : app iPhone + widget (projet Xcode fait par XcodeGen, `iPhone/project.yml`), modes Photographe et Stand.
- `Sources/essai-*` : essais sans interface (moteur, essais extrêmes, Au bureau, faux iPhone).
- `Tests/` : tests automatiques, avec des fichiers inventés.

## Construire (sur un Mac)

```bash
./scripts/construire-app.sh universel   # tests + essais extrêmes, puis build/Groom Pix.app
SANS_ESSAIS=1 ./scripts/construire-app.sh universel   # dépannage seulement
./scripts/construire-iphone.sh           # app iPhone
```

La version de l'app = jour de construction + repère du code (« 2026.11.30 · 42b201f »), visible dans le menu Aide.
Le Mac et les iPhone se donnent la version de leur lien et préviennent si l'un est plus ancien.

Les Mac de concours sont à puce Apple : toujours construire en `universel`. Après un essai réussi, la branche de
travail est rangée dans `main` et nommée (« concours-29-11 ») pour pouvoir revenir en arrière.
