import Foundation
import TocsinCore

/// Données fictives du mode démo (`--demo`) : aucune connexion, base temporaire.
enum Demo {
    /// Écran à ouvrir d'office en mode démo, pour les captures et la vérification visuelle :
    /// `TOCSIN_DEMO_SHOW=settings:general|alerts|rules|archive` ou `alert`.
    static let show = ProcessInfo.processInfo.environment["TOCSIN_DEMO_SHOW"] ?? ""

    static func rules() -> [AlertRule] {
        var backup = AlertRule()
        backup.name = "Sauvegardes réussies"; backup.aid = "backup"; backup.pattern = "aucune erreur"
        backup.action = .silence; backup.markRead = true; backup.archive = true
        var smoke = AlertRule()
        smoke.name = "Fumée ou eau"; smoke.pattern = "fum[ée]e|fuite"; smoke.isRegex = true
        smoke.action = .insist; smoke.sound = "siren"
        return [backup, smoke]
    }

    static func seed(store: MessageStore, archiver: Archiver) {
        guard store.totalCount() == 0 else { return }
        let now = Date().timeIntervalSince1970
        var n = 0
        func add(_ app: String, _ aid: String, _ title: String, _ body: String, hoursAgo: Double, priority: Int = 0,
                 url: String? = nil, urlTitle: String? = nil, html: Bool = false, read: Bool = false,
                 starred: Bool = false, archived: Bool = false, acked: Bool = false) -> Message {
            n += 1
            var m = Message(umid: "demo-\(n)")
            m.app = app; m.aid = aid; m.title = title; m.body = body
            m.date = Int64(now - hoursAgo * 3600)
            m.priority = priority; m.url = url; m.urlTitle = urlTitle; m.html = html
            m.read = read; m.starred = starred; m.archived = archived; m.acked = acked
            return m
        }
        let live: [Message] = [
            add("Domotique", "home", "Fenêtre du salon", "La fenêtre du salon est ouverte depuis 15 minutes.", hoursAgo: 0.1,
                priority: 1, url: "exemple-app://tableau/salon", urlTitle: "Ouvrir le tableau de bord"),
            add("Caméras", "cam", "Mouvement : entrée", "Personne détectée à l'entrée.\nClip : https://example.com/clips/entree-1842.mp4", hoursAgo: 0.6),
            add("Sauvegardes", "backup", "Sauvegarde terminée", "<b>Sauvegarde nocturne</b> : 12 dossiers copiés en 14 min, <font color=\"green\">aucune erreur</font>.<br>Rapport : <a href=\"https://example.com/sauvegardes/rapport\">journal complet</a>", hoursAgo: 3, html: true, read: true),
            add("Surveillance", "watch", "", "Le service « www.example.com » est de nouveau joignable (interruption de 3 min).", hoursAgo: 5, priority: -1, read: true),
            add("Domotique", "home", "Détecteur de fumée", "Fumée détectée à la cuisine.", hoursAgo: 26, priority: 2, read: true, starred: true, acked: true),
            add("Réseau", "net", "Connexion Internet", "Perte de paquets de 22 % sur le lien principal.", hoursAgo: 27, priority: 1, read: true),
            add("Caméras", "cam", "Mouvement : jardin", "Animal détecté dans le jardin. https://example.com/clips/jardin-0932.mp4", hoursAgo: 30, read: true),
            add("Agenda", "cal", "Rendez-vous", "Dentiste demain à 9 h 30.", hoursAgo: 52, read: true),
            add("Sauvegardes", "backup", "Espace disque", "Le disque de sauvegarde est rempli à 91 %.", hoursAgo: 75,
                url: "https://example.com/sauvegardes", urlTitle: "Voir l'espace disque", read: true),
            add("Surveillance", "watch", "", "Le service « www.example.com » ne répond plus.", hoursAgo: 5.05, priority: 1, read: true),
            add("Domotique", "home", "Lave-vaisselle", "Le cycle est terminé.", hoursAgo: 99, read: true, archived: true),
            add("Domotique", "home", "Arrosage", "L'arrosage du matin est terminé.", hoursAgo: 150, read: true, archived: true),
        ]
        for m in live { _ = try? store.insert(m) }
        // Deux mois d'archives compressées.
        var old: [Message] = []
        for i in 0..<40 {
            old.append(add(i % 3 == 0 ? "Sauvegardes" : "Domotique", i % 3 == 0 ? "backup" : "home",
                           i % 3 == 0 ? "Sauvegarde terminée" : "Fenêtre du salon",
                           i % 3 == 0 ? "Sauvegarde nocturne : aucune erreur." : "La fenêtre du salon est refermée.",
                           hoursAgo: Double(24 * 200 + i * 31), read: true, archived: true))
        }
        _ = try? archiver.append(old)
    }
}
