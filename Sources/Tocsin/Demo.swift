import AppKit
import TocsinCore

/// Made-up data for demo mode (`--demo`): no connection, temporary database.
enum Demo {
    /// Screen to open right away in demo mode, for screenshots and visual checks:
    /// `TOCSIN_DEMO_SHOW=settings:general|alerts|rules|images|archive`, `alert` or `image`.
    static let show = ProcessInfo.processInfo.environment["TOCSIN_DEMO_SHOW"] ?? ""

    static func rules() -> [AlertRule] {
        var backup = AlertRule()
        backup.name = L("Successful backups", "Sauvegardes réussies")
        backup.aid = "backup"
        backup.pattern = L("no errors", "aucune erreur")
        backup.action = .silence
        backup.markRead = true
        backup.archive = true
        var smoke = AlertRule()
        smoke.name = L("Smoke or water", "Fumée ou eau")
        smoke.pattern = L("smoke|leak", "fum[ée]e|fuite")
        smoke.isRegex = true
        smoke.action = .insist
        smoke.sound = "siren"
        return [backup, smoke]
    }

    /// A made-up Blue Iris server for the demo camera application.
    static func imageSource() -> ImageSource {
        var source = ImageSource()
        source.aid = "cam"
        source.baseURL = "http://192.0.2.10:81"
        source.username = "viewer"
        return source
    }

    /// Draws a stand-in picture for the demo camera alerts (no server is contacted).
    @MainActor
    static func seedPictures(store: MessageStore, attachments: AttachmentStore) {
        var query = MessageQuery()
        query.aid = "cam"
        for m in store.fetch(query) where BlueIris.camera(in: m) != nil && attachments.file(m.umid) == nil {
            let size = NSSize(width: 1280, height: 720)
            let image = NSImage(size: size, flipped: false) { rect in
                NSGradient(colors: [NSColor(calibratedRed: 0.16, green: 0.22, blue: 0.30, alpha: 1),
                                    NSColor(calibratedRed: 0.42, green: 0.50, blue: 0.56, alpha: 1)])?.draw(in: rect, angle: 90)
                NSColor(calibratedWhite: 0.12, alpha: 1).setFill()
                NSRect(x: 0, y: 0, width: rect.width, height: 150).fill()
                NSColor.systemYellow.setStroke()
                let box = NSBezierPath(rect: NSRect(x: 520, y: 170, width: 200, height: 400))
                box.lineWidth = 5
                box.stroke()
                let label = L("person 86%", "personne 86 %") as NSString
                label.draw(at: NSPoint(x: 524, y: 578), withAttributes: [
                    .font: NSFont.boldSystemFont(ofSize: 30), .foregroundColor: NSColor.systemYellow])
                (L("Demo picture · front door", "Image de démonstration · entrée") as NSString).draw(at: NSPoint(x: 36, y: 56), withAttributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 34, weight: .medium), .foregroundColor: NSColor.white])
                return true
            }
            guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8]) else { continue }
            attachments.save(jpeg, umid: m.umid)
        }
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
        let home = L("Smart Home", "Domotique")
        let cameras = L("Cameras", "Caméras")
        let backups = L("Backups", "Sauvegardes")
        let monitoring = L("Monitoring", "Surveillance")
        let network = L("Network", "Réseau")
        let calendar = L("Calendar", "Agenda")
        let live: [Message] = [
            add(home, "home", L("Living room window", "Fenêtre du salon"),
                L("The living room window has been open for 15 minutes.", "La fenêtre du salon est ouverte depuis 15 minutes."),
                hoursAgo: 0.1, priority: 1, url: "example-app://dashboard/living-room",
                urlTitle: L("Open the dashboard", "Ouvrir le tableau de bord")),
            add(cameras, "cam", L("Motion: front door", "Mouvement : entrée"),
                L("Person detected at the front door.\nClip: https://example.com/clips/front-door-1842.mp4",
                  "Personne détectée à l'entrée.\nClip : https://example.com/clips/front-door-1842.mp4"), hoursAgo: 0.6,
                url: "blueiris://?camera=FrontDoor&alerts", urlTitle: L("Stream", "Flux vidéo")),
            add(backups, "backup", L("Backup finished", "Sauvegarde terminée"),
                L("<b>Nightly backup</b>: 12 folders copied in 14 min, <font color=\"green\">no errors</font>.<br>Report: <a href=\"https://example.com/backups/report\">full log</a>",
                  "<b>Sauvegarde nocturne</b> : 12 dossiers copiés en 14 min, <font color=\"green\">aucune erreur</font>.<br>Rapport : <a href=\"https://example.com/backups/report\">journal complet</a>"),
                hoursAgo: 3, html: true, read: true),
            add(monitoring, "watch", "",
                L("Service “www.example.com” is reachable again (3 min outage).",
                  "Le service « www.example.com » est de nouveau joignable (interruption de 3 min)."),
                hoursAgo: 5, priority: -1, read: true),
            add(home, "home", L("Smoke detector", "Détecteur de fumée"),
                L("Smoke detected in the kitchen.", "Fumée détectée à la cuisine."),
                hoursAgo: 26, priority: 2, read: true, starred: true, acked: true),
            add(network, "net", L("Internet connection", "Connexion Internet"),
                L("22% packet loss on the main link.", "Perte de paquets de 22 % sur le lien principal."),
                hoursAgo: 27, priority: 1, read: true),
            add(cameras, "cam", L("Motion: garden", "Mouvement : jardin"),
                L("Animal detected in the garden. https://example.com/clips/garden-0932.mp4",
                  "Animal détecté dans le jardin. https://example.com/clips/garden-0932.mp4"), hoursAgo: 30, read: true),
            add(calendar, "cal", L("Appointment", "Rendez-vous"),
                L("Dentist tomorrow at 9:30 AM.", "Dentiste demain à 9 h 30."), hoursAgo: 52, read: true),
            add(backups, "backup", L("Disk space", "Espace disque"),
                L("The backup disk is 91% full.", "Le disque de sauvegarde est rempli à 91 %."), hoursAgo: 75,
                url: "https://example.com/backups", urlTitle: L("View disk space", "Voir l'espace disque"), read: true),
            add(monitoring, "watch", "",
                L("Service “www.example.com” is not responding.", "Le service « www.example.com » ne répond plus."),
                hoursAgo: 5.05, priority: 1, read: true),
            add(home, "home", L("Dishwasher", "Lave-vaisselle"), L("The cycle is finished.", "Le cycle est terminé."),
                hoursAgo: 99, read: true, archived: true),
            add(home, "home", L("Watering", "Arrosage"),
                L("Morning watering is finished.", "L'arrosage du matin est terminé."), hoursAgo: 150, read: true, archived: true),
        ]
        for m in live { _ = try? store.insert(m) }
        // Two months of compressed archives.
        var old: [Message] = []
        for i in 0..<40 {
            let isBackup = i % 3 == 0
            old.append(add(isBackup ? backups : home, isBackup ? "backup" : "home",
                           isBackup ? L("Backup finished", "Sauvegarde terminée") : L("Living room window", "Fenêtre du salon"),
                           isBackup ? L("Nightly backup: no errors.", "Sauvegarde nocturne : aucune erreur.")
                                    : L("The living room window is closed again.", "La fenêtre du salon est refermée."),
                           hoursAgo: Double(24 * 200 + i * 31), read: true, archived: true))
        }
        _ = try? archiver.append(old)
    }
}
