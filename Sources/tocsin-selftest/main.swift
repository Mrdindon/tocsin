import Foundation
import TocsinCore

// Tests exécutables du cœur : `swift run tocsin-selftest`.

var failures = 0
var checks = 0
func check(_ cond: @autoclosure () throws -> Bool, _ label: String, line: Int = #line) {
    checks += 1
    if (try? cond()) != true {
        failures += 1
        print("ÉCHEC ligne \(line) : \(label)")
    }
}

let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("tocsin-selftest-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tmp) }

func make(_ umid: String, app: String = "Maison", aid: String = "1", title: String = "", body: String = "corps",
          daysAgo: Double = 0, priority: Int = 0) -> Message {
    var m = Message(umid: umid)
    m.app = app; m.aid = aid; m.title = title; m.body = body; m.priority = priority
    m.date = Int64(Date().timeIntervalSince1970 - daysAgo * 86400)
    return m
}

// --- gzip
do {
    let big = Data((0..<200_000).map { UInt8(truncatingIfNeeded: $0 / 7) })
    let z = try Gzip.compress(big)
    check(z.count < big.count / 2, "gzip compresse")
    check(z.prefix(2) == Data([0x1f, 0x8b]), "en-tête gzip")
    check(try Gzip.decompress(z) == big, "aller-retour gzip")
    check(try Gzip.decompress(try Gzip.compress(Data())) == Data(), "gzip vide")
    check((try? Gzip.decompress(z.prefix(z.count / 2))) == nil, "gzip tronqué refusé")
    check((try? Gzip.decompress(Data("pas du gzip".utf8))) == nil, "données invalides refusées")
}

// --- JSON de l'API
do {
    let json: [String: Any] = [
        "id": 380698801670733826 as Int64, "id_str": "380698801670733826", "message": "test", "app": "Pushover",
        "aid": 380698715771387905 as Int64, "aid_str": "380698715771387905", "icon": "default", "date": 1409605784,
        "priority": 2, "acked": 0, "umid": 380698801670733826 as Int64, "umid_str": "380698801670733826",
        "title": "", "receipt": "abc", "html": 1, "url": "https://example.com",
    ]
    let m = Message(json: json)
    check(m?.pid == 380698801670733826, "pid 64 bits")
    check(m?.umid == "380698801670733826", "umid")
    check(m?.needsAck == true, "urgence à acquitter")
    check(m?.html == true && m?.url == "https://example.com", "html et url")
    check(m?.displayTitle == "Pushover", "titre vide : nom de l'app")
    check(Message(json: ["message": "sans id"]) == nil, "message sans id refusé")
}

// --- texte et liens
do {
    let spans = MessageText.parseHTML("a &lt; b <b>gras <i>les deux</i></b> <font color=\"#ff0000\">rouge</font> <a href='https://x.io/a?b=1&amp;c=2'>lien</a><br>fin 3 < 4")
    check(spans.map(\.text).joined() == "a < b gras les deux rouge lien\nfin 3 < 4", "texte HTML : \(spans.map(\.text).joined())")
    check(spans.first { $0.text == "les deux" }.map { $0.bold && $0.italic } == true, "imbrication gras/italique")
    check(spans.first { $0.text == "rouge" }?.color == "#ff0000", "couleur")
    check(spans.first { $0.text == "lien" }?.link?.absoluteString == "https://x.io/a?b=1&c=2", "href décodé")

    var m = make("l1", body: "Voir https://example.com/page?x=1, puis http://192.0.2.10:8080/tableau. Fin.")
    m.url = "exemple-app://ouvrir/alarme"; m.urlTitle = "Ouvrir l'app"
    let links = MessageText.links(in: m)
    check(links.count == 3, "trois liens : \(links.map(\.url.absoluteString))")
    check(links.first?.title == "Ouvrir l'app" && links.first?.isUnusualScheme == true, "URL supplémentaire en premier")
    check(links.dropFirst().first?.url.absoluteString == "https://example.com/page?x=1", "ponctuation exclue de l'URL")
    check(links.last?.isUnusualScheme == false, "http est un schéma usuel")
    m.url = "https://example.com/page?x=1"
    check(MessageText.links(in: m).count == 2, "doublon retiré")

    var h = make("l2", body: "<b>Porte</b> ouverte &amp; alarme")
    h.html = true
    check(MessageText.plainText(h) == "Porte ouverte & alarme", "texte brut d'un message HTML")
}

// --- base
let store = try MessageStore(path: tmp.appendingPathComponent("t.sqlite").path)
do {
    let id1 = try store.insert(make("a", title: "Fenêtre du salon", body: "ouverte 100%"))
    check(id1 != nil, "insertion")
    check(try store.insert(make("a")) == nil, "doublon ignoré")
    try store.insert(make("b", app: "Serveur", aid: "2", title: "Sauvegarde", body: "rsync terminé", daysAgo: 40))
    try store.insert(make("c", app: "Serveur", aid: "2", title: "Alerte_disque", body: "SMART", daysAgo: 200, priority: 2))
    try store.insert(make("d", body: "vieux message lu", daysAgo: 300))

    check(store.fetch(MessageQuery(scope: .inbox)).map(\.umid) == ["a", "b", "c", "d"], "tri par date décroissante")
    check(store.fetch(MessageQuery(scope: .all, search: "salon fenêtre")).count == 1, "recherche multi-mots")
    check(store.fetch(MessageQuery(scope: .all, search: "100%")).count == 1, "recherche avec %")
    check(store.fetch(MessageQuery(scope: .all, search: "_")).map(\.umid) == ["c"], "recherche avec _ littéral")
    check(store.fetch(MessageQuery(scope: .all, aid: "2")).count == 2, "filtre par application")
    check(store.fetch(MessageQuery(scope: .emergency)).map(\.umid) == ["c"], "urgences")
    check(store.unreadCount() == 4, "non lus")

    let d = store.message(umid: "d")!
    store.setRead(true, ids: [d.id])
    check(store.unreadCount() == 3, "marquer lu")
    let apps = store.apps()
    check(apps.count == 2 && apps.first { $0.aid == "2" }?.unread == 2, "applications et compteurs")

    // Archivage automatique à 30 jours, lus seulement : seul « d » part.
    check(store.autoArchive(before: Date().addingTimeInterval(-30 * 86400), onlyRead: true) == 1, "auto-archive lus seulement")
    // Sans la contrainte : « b » part, mais pas « c » (urgence non acquittée).
    check(store.autoArchive(before: Date().addingTimeInterval(-30 * 86400), onlyRead: false) == 1, "urgence non acquittée protégée")
    check(store.fetch(MessageQuery(scope: .archived)).map(\.umid) == ["b", "d"], "archivés")

    store.setSetting("k", "v1"); store.setSetting("k", "v2")
    check(store.setting("k") == "v2" && store.setting("absent") == nil, "réglages")
}

// --- archives compressées
do {
    let archiver = Archiver(directory: tmp.appendingPathComponent("Archives"))
    let before = Date().addingTimeInterval(-180 * 86400)
    let d = store.message(umid: "d")!
    let n = try archiver.compressOld(from: store, before: before)
    check(n == 1, "un message compressé (d), pas b (trop récent)")
    check(store.message(umid: "d") == nil, "retiré de la base")
    let files = archiver.list()
    check(files.count == 1 && files[0].month == Archiver.monthKey(d.when), "fichier mensuel")
    let loaded = try archiver.load(month: files[0].month)
    check(loaded.count == 1 && loaded[0].umid == "d" && loaded[0].body == "vieux message lu", "relecture")
    check(loaded[0].id < 0 && loaded[0].isCompressed && loaded[0].read, "identifiant négatif, état conservé")
    check(try archiver.load(month: files[0].month)[0].id == loaded[0].id, "identifiant stable")

    // Fusion sans doublon dans un mois existant.
    var e = make("e", body: "même mois"); e.date = d.date + 60
    let added = try archiver.append([d, e])
    check(added[files[0].month] == 1, "fusion : un seul ajout")
    check(try archiver.load(month: files[0].month).map(\.umid) == ["e", "d"], "ordre après fusion")

    check(try archiver.restore(month: files[0].month, into: store) == 2, "restauration")
    check(archiver.list().isEmpty && store.message(umid: "d")?.archived == true, "fichier retiré, messages archivés en base")
}

// --- règles d'alerte
do {
    let now = Date()
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Europe/Paris")!
    func at(_ h: Int, _ min: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: h, minute: min))! }
    func msg(_ priority: Int = 0, aid: String = "1", title: String = "Titre", body: String = "corps", at date: Date = now) -> Message {
        var m = make(UUID().uuidString, aid: aid, title: title, body: body, priority: priority)
        m.date = Int64(date.timeIntervalSince1970)
        if priority >= 2 { m.receipt = "r" }
        return m
    }
    var s = AppSettings()

    var d = AlertEngine.decide(msg(), settings: s, now: now)
    check(d.banner && d.sound && !d.persistent, "normal : bannière et son")
    d = AlertEngine.decide(msg(-1), settings: s, now: now)
    check(d.banner && !d.sound, "basse : sans son")
    d = AlertEngine.decide(msg(-2), settings: s, now: now)
    check(!d.banner && !d.sound, "minimale : rien")
    d = AlertEngine.decide(msg(2), settings: s, now: now)
    check(d.banner && d.sound && d.persistent, "urgence : persistante")

    // Message ancien : silencieux, sauf urgence.
    d = AlertEngine.decide(msg(at: now.addingTimeInterval(-3600)), settings: s, now: now)
    check(!d.banner && !d.sound, "différé : silencieux")
    d = AlertEngine.decide(msg(2, at: now.addingTimeInterval(-3600)), settings: s, now: now)
    check(d.persistent && d.sound, "urgence différée : alerte quand même")

    // Sourdine.
    s.mutedApps = ["1"]
    check(!AlertEngine.decide(msg(), settings: s, now: now).banner, "sourdine")
    check(AlertEngine.decide(msg(2), settings: s, now: now).persistent, "sourdine sans effet sur une urgence")
    check(AlertEngine.decide(msg(aid: "9"), settings: s, now: now).banner, "autre application non touchée")
    s.mutedApps = []

    // Ne pas déranger de 22 h à 7 h (traverse minuit).
    s.quietHoursEnabled = true
    check(s.inQuietHours(at: at(23), calendar: cal) && s.inQuietHours(at: at(6, 59), calendar: cal), "plage de nuit")
    check(!s.inQuietHours(at: at(7), calendar: cal) && !s.inQuietHours(at: at(21, 59), calendar: cal), "hors plage")
    d = AlertEngine.decide(msg(at: at(23)), settings: s, now: at(23), calendar: cal)
    check(!d.banner && !d.sound, "ne pas déranger : rien")
    s.quietKeepsBanner = true
    d = AlertEngine.decide(msg(at: at(23)), settings: s, now: at(23), calendar: cal)
    check(d.banner && !d.sound, "ne pas déranger : bannière seule")
    d = AlertEngine.decide(msg(1, at: at(23)), settings: s, now: at(23), calendar: cal)
    check(d.banner && d.sound, "priorité haute : passe outre")
    s.quietStart = 9 * 60; s.quietEnd = 17 * 60
    check(s.inQuietHours(at: at(12), calendar: cal) && !s.inQuietHours(at: at(18), calendar: cal), "plage de jour")
    s.quietHoursEnabled = false

    // Pause.
    s.snoozeUntil = now.addingTimeInterval(600)
    check(!AlertEngine.decide(msg(), settings: s, now: now).banner, "pause")
    check(AlertEngine.decide(msg(), settings: s, now: now.addingTimeInterval(700)).banner == false, "message daté d'avant : différé")
    var later = msg(); later.date = Int64(now.timeIntervalSince1970 + 700)
    check(AlertEngine.decide(later, settings: s, now: now.addingTimeInterval(700)).banner, "pause expirée")
    s.snoozeUntil = nil

    // Règles : la première qui correspond l'emporte.
    var r1 = AlertRule(); r1.name = "Sauvegardes"; r1.pattern = "rsync"; r1.action = .silence; r1.markRead = true; r1.archive = true
    var r2 = AlertRule(); r2.name = "Fumée"; r2.pattern = "fum[ée]e|smoke"; r2.isRegex = true; r2.action = .insist; r2.sound = "siren"
    var r3 = AlertRule(); r3.name = "Toute la maison"; r3.aid = "1"; r3.action = .quiet
    s.rules = [r1, r2, r3]
    d = AlertEngine.decide(msg(body: "RSYNC terminé"), settings: s, now: now)
    check(!d.banner && !d.sound && d.markRead && d.archive, "règle silence + lu + archive")
    d = AlertEngine.decide(msg(-1, aid: "7", title: "Détecteur de fumée"), settings: s, now: now)
    check(d.persistent && d.sound && d.soundName == "siren", "règle persistante avec son imposé")
    d = AlertEngine.decide(msg(aid: "1"), settings: s, now: now)
    check(d.banner && !d.sound && d.reason.contains("Toute la maison"), "règle par application : \(d.reason)")
    s.rules[0].enabled = false
    check(AlertEngine.decide(msg(aid: "5", body: "rsync"), settings: s, now: now).sound, "règle désactivée ignorée")
    var bad = AlertRule(); bad.pattern = "(("; bad.isRegex = true
    check(!bad.matches(msg()), "expression invalide : aucune correspondance")
    var rp = AlertRule(); rp.priority = 2; rp.action = .silence
    s.rules = [rp]
    d = AlertEngine.decide(msg(2), settings: s, now: now)
    check(!d.banner && !d.persistent, "urgence neutralisée par règle explicite")
    s.rules = []
    s.playSounds = false
    check(!AlertEngine.decide(msg(), settings: s, now: now).sound, "sons coupés")

    // Réglages : décodage tolérant.
    let partial = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"autoArchiveDays": 7}"#.utf8))
    check(partial.autoArchiveDays == 7 && partial.compressAfterDays == 180 && partial.markReadOnSelect, "réglages partiels")
    var full = AppSettings(); full.rules = [r2]; full.snoozeUntil = Date(timeIntervalSince1970: 1_800_000_000)
    check(try JSONDecoder().decode(AppSettings.self, from: try JSONEncoder().encode(full)) == full, "aller-retour des réglages")
}

// --- export
do {
    var m = make("x1", app: "Caméras", title: "Mouvement, \"entrée\"", body: "ligne 1\nligne 2 https://example.com/clip")
    m.date = 1_780_000_000
    let csv = String(decoding: try Exporter.export([m], format: .csv), as: UTF8.self)
    check(csv.contains("\"Mouvement, \"\"entrée\"\"\""), "échappement CSV")
    check(csv.contains("\"ligne 1\nligne 2 https://example.com/clip\""), "retour de ligne CSV entre guillemets")
    let json = try JSONSerialization.jsonObject(with: try Exporter.export([m], format: .json)) as? [[String: Any]]
    check(json?.first?["links"] as? [String] == ["https://example.com/clip"], "liens dans le JSON")
    let md = String(decoding: try Exporter.export([m], format: .markdown), as: UTF8.self)
    check(md.contains("Caméras — Mouvement") && md.contains("](https://example.com/clip)"), "Markdown")
}

print(failures == 0 ? "OK : \(checks) vérifications réussies" : "\(failures) échec(s) sur \(checks)")
exit(failures == 0 ? 0 : 1)
