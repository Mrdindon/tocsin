# Tocsin

> Client macOS natif, libre et non officiel pour recevoir, trier et archiver ses notifications Pushover.

*Unofficial, open-source native macOS client for Pushover notifications: a real three-pane Mac app with
search, archiving, monthly gzip archives, JSON/CSV/Markdown export, link handling and alert rules.
The interface is in French for now.*

![Fenêtre principale de Tocsin en mode démo](docs/capture.png)

| | |
|---|---|
| **État** | première version (0.1.0, 2026-12-12) : interface vérifiée en mode démo, **connexion réelle à Pushover pas encore éprouvée** |
| **Cible** | macOS 14 ou plus récent (Apple Silicon ou Intel) |
| **Techno** | Swift 6 / SwiftUI, SwiftPM, SQLite et zlib du système (aucune dépendance externe) |
| **Licence** | MIT |
| **Dépôt** | github.com/Mrdindon/tocsin (public) |

**Tocsin est un client « Open Client » non officiel. Il n'est ni publié ni pris en charge par Pushover.**
Il utilise l'[Open Client API](https://pushover.net/api/client) et demande, comme tout client de bureau,
une licence Pushover pour ordinateur (essai de 30 jours, puis achat sur <https://pushover.net/>).
Comptes et licences se gèrent uniquement sur pushover.net.

## But

L'application Pushover pour Mac est l'application iPad emballée : le défilement à la souris y est pénible
et il n'y a ni recherche sérieuse, ni archivage, ni export. Tocsin la remplace par une application Mac à
trois colonnes (boîtes et applications, liste, détail). Le nom vient de la sonnerie de cloche qui alertait
autrefois un village.

- **Liste native** : défilement à la souris ou au pavé, navigation au clavier, sélection multiple,
  recherche instantanée, regroupement par jour, compteurs de non lus par application.
- **Archivage** : manuel, ou automatique après N jours ; les messages archivés restent cherchables.
- **Compression** : les vieux messages archivés sortent de la base vers un fichier gzip par mois
  (`AAAA-MM.jsonl.gz`), toujours consultables dans l'app (lecture seule) et restaurables.
- **Export** : sélection ou liste affichée, en JSON, CSV ou Markdown.
- **Liens** : URL du texte cliquables, HTML de Pushover interprété, liste des liens du message avec
  l'adresse réelle toujours visible, copie, ouverture en arrière-plan, confirmation avant d'ouvrir un lien
  qui n'est pas une page web (`ssh://`, `vnc://`…).
- **Alertes** : règles (application, texte ou expression régulière, priorité → silence, bannière seule,
  bannière et son, alerte persistante ; marquer lu ou archiver à l'arrivée ; son imposé), sourdine par
  application, plage Ne pas déranger, pause temporaire, sons Pushover.
- **Urgences (priorité 2)** : fenêtre flottante jusqu'à l'acquittement, transmis à Pushover (arrête les
  rappels sur tous les appareils). Ni la sourdine, ni la pause, ni Ne pas déranger ne les bloquent.
- **Barre des menus** : compteur de non lus, derniers messages, pause des alertes.

## Installation

Xcode n'est pas nécessaire : les Command Line Tools suffisent (`xcode-select --install`).

```sh
git clone https://github.com/Mrdindon/tocsin.git
cd tocsin
scripts/build-app.sh install      # compile et installe ~/Applications/Tocsin.app
```

Pour essayer sans compte, avec des données fictives et aucune connexion :

```sh
open -n ~/Applications/Tocsin.app --args --demo
```

Il n'y a pas de binaire publié : l'application se compile sur place et reçoit une signature locale (ad hoc).

## Utilisation

Premier lancement : saisir le courriel et le mot de passe Pushover (et le code de validation en deux
étapes si le compte en a un), puis choisir un nom d'appareil. Tocsin devient un appareil de plus sur le
compte ; l'application officielle peut rester installée à côté.

| Raccourci | Action |
|---|---|
| ⇧⌘U | Marquer comme lu / non lu |
| ⇧⌘L | Suivre / ne plus suivre |
| ⌘E ou ⌫ | Archiver |
| ⌘O, Entrée ou double-clic | Ouvrir le premier lien du message |
| ⇧⌘K | Tout marquer comme lu |
| ⌘R | Actualiser |
| ⌘, | Réglages (alertes, règles, archivage) |

Un clic droit sur un message donne ses liens, la copie, l'export et la sourdine de son application.

### Comment une alerte est décidée

À l'arrivée d'un message, dans l'ordre :

1. La priorité Pushover fixe le comportement de base : minimale (rien), basse (bannière sans son),
   normale et haute (bannière et son), urgence (fenêtre persistante jusqu'à l'acquittement).
2. Une application en sourdine ne produit ni bannière ni son.
3. La première règle active qui correspond remplace ce qui précède.
4. La pause et Ne pas déranger coupent le reste, sauf les priorités réglées pour passer outre.
5. Un message reçu avec plus de 10 minutes de retard (Mac en veille) est rangé sans bruit.

Une urgence non acquittée traverse les étapes 2, 4 et 5. Seule une règle écrite pour elle peut la faire taire.

## Données et vie privée

- Tout reste sur le Mac : `~/Library/Application Support/Tocsin/` (`tocsin.sqlite`, `Archives/`, `icons/`,
  `sounds/`). La variable `TOCSIN_HOME` désigne un autre dossier.
- Le mot de passe sert une seule fois, envoyé à `api.pushover.net`, et n'est pas conservé. Le jeton de
  session va dans le Trousseau macOS (service `com.github.mrdindon.tocsin`).
- Tocsin ne parle qu'aux serveurs de Pushover (`api.pushover.net`, `client.pushover.net`). Aucune
  télémétrie, aucun autre service.
- Lire une archive sans l'application : `zcat Archives/2026-05.jsonl.gz | jq .`

## Limites connues

- **L'historique commence à l'installation.** Pushover supprime un message de ses serveurs dès que
  l'appareil en confirme la réception : les notifications reçues avant par un autre client ne peuvent pas
  être importées, et un message supprimé dans Tocsin est perdu.
- La connexion réelle (ouverture de session, WebSocket, bannières, sons, acquittement) suit la
  documentation de l'API mais n'a pas encore été éprouvée sur un vrai compte. Les retours sont bienvenus.
- La signature est locale : après une recompilation, macOS peut redemander l'accès au Trousseau et
  l'autorisation des notifications.
- Pas encore pris en charge : pièces jointes (images), synchronisation de l'état lu entre appareils
  (l'API Open Client ne les expose pas), interface en anglais.

## Contenu

| Chemin | Rôle |
|---|---|
| `Package.swift` | Paquet SwiftPM : bibliothèque `TocsinCore`, application `Tocsin`, tests `tocsin-selftest`. |
| `Sources/TocsinCore/` | Cœur sans interface : `MessageStore` (SQLite), `Archiver` et `Gzip` (archives mensuelles), `Alerts` (règles et décision d'alerte), `MessageText` (HTML et liens), `Exporter`, `PushoverAPI` et `Keychain`. |
| `Sources/Tocsin/` | Application SwiftUI : `AppState` (synchronisation, WebSocket, actions), `Services` (bannières, sons, icônes), vues, données du mode démo. |
| `Sources/tocsin-selftest/` | Tests exécutables du cœur (XCTest n'est pas fourni par les Command Line Tools seuls). |
| `scripts/build-app.sh` | Compile, assemble `Tocsin.app` (icône, `Info.plist`, signature ad hoc), installe sur demande. |
| `scripts/make-icon.swift` | Dessine l'icône de l'application. |
| `CLAUDE.md` | Consignes pour travailler sur le projet avec Claude Code. |

## Développement

```sh
swift build --scratch-path ~/Library/Caches/Tocsin-build
~/Library/Caches/Tocsin-build/debug/tocsin-selftest        # 78 vérifications du cœur
```

Toute logique testable vit dans `TocsinCore`, sans SwiftUI ni AppKit, et reçoit une vérification dans
`Sources/tocsin-selftest/main.swift`. Pour vérifier une fenêtre sans compte, lancer le binaire avec
`--demo` et `TOCSIN_DEMO_SHOW=settings:general|alerts|rules|archive` ou `alert`.

Règles de distribution de Pushover, à respecter dans toute contribution : pas de logo Pushover comme
icône, pas « Pushover » dans le nom de l'application, mention « non officiel » visible, aucune donnée de
compte hors de l'ordinateur de l'utilisateur.

## Historique

- 2026-12-12 : version 0.1.0. Cœur couvert par 78 vérifications ; fenêtre principale, réglages, connexion
  et alerte d'urgence vérifiés à l'écran en mode démo.
