# Tocsin — consignes pour Claude

Voir `README.md` pour le contexte. Ce fichier ne contient que ce qui guide le travail de Claude.

## Environnement
- Cible : macOS 14+, Swift 6 en mode de langage 5 (`swift-tools-version:5.10`), Command Line Tools seuls (pas de Xcode, donc pas de `xcodebuild` ni de XCTest).
- Build / test : `swift build --scratch-path ~/Library/Caches/Tocsin-build` puis `~/Library/Caches/Tocsin-build/debug/tocsin-selftest`.
- Application : `scripts/build-app.sh` (assemble `~/Library/Caches/Tocsin-build/Tocsin.app`), `scripts/build-app.sh install` (copie dans `~/Applications`).
- Vérification visuelle sans compte : lancer le binaire du paquet avec `--demo` et, au besoin, `TOCSIN_DEMO_SHOW=settings:general|alerts|rules|archive` ou `alert` ; capturer la fenêtre avec `screencapture -l <id>`.
- Toujours passer `--scratch-path` hors du projet : le dossier du projet peut être synchronisé (nuage), un `.build` local le serait aussi.
- Après l'ajout d'un dossier de sources, faire `touch Package.swift` : SwiftPM garde sinon l'ancienne liste de cibles.

## Conventions
- Interface, commentaires et documentation en français ; identifiants de code en anglais.
- Toute logique testable va dans `TocsinCore` (sans SwiftUI ni AppKit) et reçoit une vérification dans `Sources/tocsin-selftest/main.swift`.
- Aucune dépendance externe : SQLite, zlib, Security et UserNotifications du système.
- Référence de l'API : https://pushover.net/api/client (la relire avant de toucher à `PushoverAPI.swift` ou à la boucle WebSocket d'`AppState`).

## À ne pas faire
- Dépôt public : ne rien commiter qui décrive une infrastructure réelle (noms d'hôtes, adresses, domaines, noms de services personnels). Les exemples, les tests et le mode démo n'utilisent que des données fictives (`example.com`, `192.0.2.x`).
- Ne jamais commiter de secrets. La session vit dans le Trousseau, jamais dans un fichier ni dans un journal.
- Ne pas essayer de connexion réelle à Pushover sans demande explicite : chaque inscription crée un appareil sur le compte.
- Ne pas confirmer la réception à Pushover (`update_highest_message`) avant que les messages soient écrits dans la base : c'est irréversible.
- Ne pas utiliser le logo Pushover ni mettre « Pushover » dans le nom de l'application ; garder la mention « non officiel » (règles de distribution de l'Open Client API).
- Ne pas supprimer d'archives ni de base de l'utilisateur ; les écritures d'archives restent atomiques et précèdent toute suppression en base.
