import Foundation
import TocsinCore

// Executable tests for the core: `swift run tocsin-selftest`.

var failures = 0
var checks = 0
func check(_ cond: @autoclosure () throws -> Bool, _ label: String, line: Int = #line) {
    checks += 1
    if (try? cond()) != true {
        failures += 1
        print("FAILED line \(line): \(label)")
    }
}

let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("tocsin-selftest-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tmp) }

func make(_ umid: String, app: String = "Home", aid: String = "1", title: String = "", body: String = "body",
          daysAgo: Double = 0, priority: Int = 0) -> Message {
    var m = Message(umid: umid)
    m.app = app; m.aid = aid; m.title = title; m.body = body; m.priority = priority
    m.date = Int64(Date().timeIntervalSince1970 - daysAgo * 86400)
    return m
}

// --- language
do {
    check(Lang.resolve("fr") == .fr && Lang.resolve("en") == .en, "forced language")
    check(Lang.resolve("auto", preferred: ["fr-CA", "en-CA"]) == .fr, "auto follows a French system")
    check(Lang.resolve("auto", preferred: ["de-DE"]) == .en, "auto falls back to English")
    check(Lang.resolve("auto", preferred: []) == .en, "auto with no preference")
    Lang.current = .fr
    check(L("Inbox", "Réception") == "Réception" && Priority.label(2) == "Urgence", "French texts")
    Lang.current = .en
    check(L("Inbox", "Réception") == "Inbox" && Priority.label(2) == "Emergency", "English texts")
    check(RuleAction.allCases.allSatisfy { !$0.label.isEmpty }, "action labels")
}

// --- gzip
do {
    let big = Data((0..<200_000).map { UInt8(truncatingIfNeeded: $0 / 7) })
    let z = try Gzip.compress(big)
    check(z.count < big.count / 2, "gzip compresses")
    check(z.prefix(2) == Data([0x1f, 0x8b]), "gzip header")
    check(try Gzip.decompress(z) == big, "gzip round trip")
    check(try Gzip.decompress(try Gzip.compress(Data())) == Data(), "empty gzip")
    check((try? Gzip.decompress(z.prefix(z.count / 2))) == nil, "truncated gzip rejected")
    check((try? Gzip.decompress(Data("not gzip".utf8))) == nil, "invalid data rejected")
}

// --- API JSON
do {
    let json: [String: Any] = [
        "id": 380698801670733826 as Int64, "id_str": "380698801670733826", "message": "test", "app": "Pushover",
        "aid": 380698715771387905 as Int64, "aid_str": "380698715771387905", "icon": "default", "date": 1409605784,
        "priority": 2, "acked": 0, "umid": 380698801670733826 as Int64, "umid_str": "380698801670733826",
        "title": "", "receipt": "abc", "html": 1, "url": "https://example.com",
    ]
    let m = Message(json: json)
    check(m?.pid == 380698801670733826, "64-bit pid")
    check(m?.umid == "380698801670733826", "umid")
    check(m?.needsAck == true, "emergency awaiting acknowledgment")
    check(m?.html == true && m?.url == "https://example.com", "html and url")
    check(m?.displayTitle == "Pushover", "empty title: app name")
    check(Message(json: ["message": "no id"]) == nil, "message without id rejected")
    check(m?.rawJSON?.contains("\"receipt\":\"abc\"") == true, "raw payload kept")
    let encoded = String(decoding: try JSONEncoder().encode(m!), as: UTF8.self)
    check(!encoded.contains("rawJSON") && !encoded.contains("id_str"), "raw payload left out of archives")
}

// --- text and links
do {
    let spans = MessageText.parseHTML("a &lt; b <b>bold <i>both</i></b> <font color=\"#ff0000\">red</font> <a href='https://x.io/a?b=1&amp;c=2'>link</a><br>end 3 < 4")
    check(spans.map(\.text).joined() == "a < b bold both red link\nend 3 < 4", "HTML text: \(spans.map(\.text).joined())")
    check(spans.first { $0.text == "both" }.map { $0.bold && $0.italic } == true, "nested bold/italic")
    check(spans.first { $0.text == "red" }?.color == "#ff0000", "color")
    check(spans.first { $0.text == "link" }?.link?.absoluteString == "https://x.io/a?b=1&c=2", "decoded href")

    var m = make("l1", body: "See https://example.com/page?x=1, then http://192.0.2.10:8080/dashboard. End.")
    m.url = "example-app://open/alarm"; m.urlTitle = "Open the app"
    let links = MessageText.links(in: m)
    check(links.count == 3, "three links: \(links.map(\.url.absoluteString))")
    check(links.first?.title == "Open the app" && links.first?.isUnusualScheme == true, "supplementary URL first")
    check(links.dropFirst().first?.url.absoluteString == "https://example.com/page?x=1", "punctuation excluded from URL")
    check(links.last?.isUnusualScheme == false, "http is a usual scheme")
    m.url = "https://example.com/page?x=1"
    check(MessageText.links(in: m).count == 2, "duplicate removed")

    var h = make("l2", body: "<b>Door</b> open &amp; alarm")
    h.html = true
    check(MessageText.plainText(h) == "Door open & alarm", "plain text of an HTML message")
}

// --- database
let store = try MessageStore(path: tmp.appendingPathComponent("t.sqlite").path)
do {
    let id1 = try store.insert(make("a", title: "Living room window", body: "open 100%"))
    check(id1 != nil, "insert")
    check(try store.insert(make("a")) == nil, "duplicate ignored")
    try store.insert(make("b", app: "Server", aid: "2", title: "Backup", body: "rsync finished", daysAgo: 40))
    try store.insert(make("c", app: "Server", aid: "2", title: "Disk_alert", body: "SMART", daysAgo: 200, priority: 2))
    try store.insert(make("d", body: "old read message", daysAgo: 300))

    check(store.fetch(MessageQuery(scope: .inbox)).map(\.umid) == ["a", "b", "c", "d"], "sorted newest first")
    check(store.fetch(MessageQuery(scope: .all, search: "window living")).count == 1, "multi-word search")
    check(store.fetch(MessageQuery(scope: .all, search: "100%")).count == 1, "search with %")
    check(store.fetch(MessageQuery(scope: .all, search: "_")).map(\.umid) == ["c"], "search with literal _")
    check(store.fetch(MessageQuery(scope: .all, aid: "2")).count == 2, "filter by application")
    check(store.fetch(MessageQuery(scope: .emergency)).map(\.umid) == ["c"], "emergencies")
    check(store.unreadCount() == 4, "unread count")
    var withRaw = make("raw1", body: "with payload", daysAgo: 1000); withRaw.rawJSON = #"{"extra":"field"}"#; withRaw.read = true
    let rawID = try store.insert(withRaw)!
    check(store.rawJSON(id: rawID) == #"{"extra":"field"}"# && store.rawJSON(id: id1!) == nil, "raw payload stored per message")
    store.delete(ids: [rawID])

    // A database created by an older version (no `raw` column) is upgraded in place, keeping its messages.
    let oldPath = tmp.appendingPathComponent("old.sqlite").path
    do {
        let old = try SQLiteDB(path: oldPath)
        try old.exec("""
            CREATE TABLE messages(id INTEGER PRIMARY KEY AUTOINCREMENT, umid TEXT NOT NULL UNIQUE, pid INTEGER NOT NULL DEFAULT 0,
              title TEXT NOT NULL DEFAULT '', body TEXT NOT NULL DEFAULT '', app TEXT NOT NULL DEFAULT '', aid TEXT NOT NULL DEFAULT '',
              icon TEXT NOT NULL DEFAULT '', date INTEGER NOT NULL, priority INTEGER NOT NULL DEFAULT 0, sound TEXT, url TEXT,
              url_title TEXT, acked INTEGER NOT NULL DEFAULT 0, receipt TEXT, html INTEGER NOT NULL DEFAULT 0,
              read INTEGER NOT NULL DEFAULT 0, starred INTEGER NOT NULL DEFAULT 0, archived INTEGER NOT NULL DEFAULT 0);
            INSERT INTO messages(umid, date, title) VALUES('old1', 1780000000, 'from an older version');
            """)
    }
    let upgraded = try MessageStore(path: oldPath)
    check(upgraded.message(umid: "old1")?.title == "from an older version", "older database: messages kept")
    var fresh = make("new1"); fresh.rawJSON = "{}"
    check(try upgraded.insert(fresh).map { upgraded.rawJSON(id: $0) } == "{}", "older database: raw column added")
    check((try? MessageStore(path: oldPath)) != nil, "older database: reopening is harmless")

    let d = store.message(umid: "d")!
    store.setRead(true, ids: [d.id])
    check(store.unreadCount() == 3, "mark read")
    let apps = store.apps()
    check(apps.count == 2 && apps.first { $0.aid == "2" }?.unread == 2, "applications and counters")

    // Auto-archive at 30 days, read only: only "d" goes.
    check(store.autoArchive(before: Date().addingTimeInterval(-30 * 86400), onlyRead: true) == 1, "auto-archive read only")
    // Without the constraint: "b" goes, but not "c" (unacknowledged emergency).
    check(store.autoArchive(before: Date().addingTimeInterval(-30 * 86400), onlyRead: false) == 1, "unacknowledged emergency protected")
    check(store.fetch(MessageQuery(scope: .archived)).map(\.umid) == ["b", "d"], "archived")

    store.setSetting("k", "v1"); store.setSetting("k", "v2")
    check(store.setting("k") == "v2" && store.setting("missing") == nil, "settings")
}

// --- compressed archives
do {
    let archiver = Archiver(directory: tmp.appendingPathComponent("Archives"))
    let before = Date().addingTimeInterval(-180 * 86400)
    let d = store.message(umid: "d")!
    let n = try archiver.compressOld(from: store, before: before)
    check(n == 1, "one message compressed (d), not b (too recent)")
    check(store.message(umid: "d") == nil, "removed from the database")
    let files = archiver.list()
    check(files.count == 1 && files[0].month == Archiver.monthKey(d.when), "monthly file")
    let loaded = try archiver.load(month: files[0].month)
    check(loaded.count == 1 && loaded[0].umid == "d" && loaded[0].body == "old read message", "read back")
    check(loaded[0].id < 0 && loaded[0].isCompressed && loaded[0].read, "negative id, state kept")
    check(try archiver.load(month: files[0].month)[0].id == loaded[0].id, "stable id")

    // Merge without duplicates into an existing month.
    var e = make("e", body: "same month"); e.date = d.date + 60
    let added = try archiver.append([d, e])
    check(added[files[0].month] == 1, "merge: a single addition")
    check(try archiver.load(month: files[0].month).map(\.umid) == ["e", "d"], "order after merge")

    check(try archiver.restore(month: files[0].month, into: store) == 2, "restore")
    check(archiver.list().isEmpty && store.message(umid: "d")?.archived == true, "file removed, messages archived in the database")
}

// --- alert rules
do {
    let now = Date()
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Europe/Paris")!
    func at(_ h: Int, _ min: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: h, minute: min))! }
    func msg(_ priority: Int = 0, aid: String = "1", title: String = "Title", body: String = "body", at date: Date = now) -> Message {
        var m = make(UUID().uuidString, aid: aid, title: title, body: body, priority: priority)
        m.date = Int64(date.timeIntervalSince1970)
        if priority >= 2 { m.receipt = "r" }
        return m
    }
    var s = AppSettings()

    var d = AlertEngine.decide(msg(), settings: s, now: now)
    check(d.banner && d.sound && !d.persistent, "normal: banner and sound")
    d = AlertEngine.decide(msg(-1), settings: s, now: now)
    check(d.banner && !d.sound, "low: no sound")
    d = AlertEngine.decide(msg(-2), settings: s, now: now)
    check(!d.banner && !d.sound, "lowest: nothing")
    d = AlertEngine.decide(msg(2), settings: s, now: now)
    check(d.banner && d.sound && d.persistent, "emergency: persistent")

    // Old message: quiet, unless it is an emergency.
    d = AlertEngine.decide(msg(at: now.addingTimeInterval(-3600)), settings: s, now: now)
    check(!d.banner && !d.sound, "late: quiet")
    d = AlertEngine.decide(msg(2, at: now.addingTimeInterval(-3600)), settings: s, now: now)
    check(d.persistent && d.sound, "late emergency: still alerts")

    // Mute.
    s.mutedApps = ["1"]
    check(!AlertEngine.decide(msg(), settings: s, now: now).banner, "muted")
    check(AlertEngine.decide(msg(2), settings: s, now: now).persistent, "mute has no effect on an emergency")
    check(AlertEngine.decide(msg(aid: "9"), settings: s, now: now).banner, "other application unaffected")
    s.mutedApps = []

    // Do Not Disturb from 10 PM to 7 AM (crosses midnight).
    s.quietHoursEnabled = true
    check(s.inQuietHours(at: at(23), calendar: cal) && s.inQuietHours(at: at(6, 59), calendar: cal), "night range")
    check(!s.inQuietHours(at: at(7), calendar: cal) && !s.inQuietHours(at: at(21, 59), calendar: cal), "outside the range")
    d = AlertEngine.decide(msg(at: at(23)), settings: s, now: at(23), calendar: cal)
    check(!d.banner && !d.sound, "do not disturb: nothing")
    s.quietKeepsBanner = true
    d = AlertEngine.decide(msg(at: at(23)), settings: s, now: at(23), calendar: cal)
    check(d.banner && !d.sound, "do not disturb: banner only")
    d = AlertEngine.decide(msg(1, at: at(23)), settings: s, now: at(23), calendar: cal)
    check(d.banner && d.sound, "high priority: bypasses")
    s.quietStart = 9 * 60; s.quietEnd = 17 * 60
    check(s.inQuietHours(at: at(12), calendar: cal) && !s.inQuietHours(at: at(18), calendar: cal), "day range")
    s.quietHoursEnabled = false

    // Pause.
    s.snoozeUntil = now.addingTimeInterval(600)
    check(!AlertEngine.decide(msg(), settings: s, now: now).banner, "paused")
    check(AlertEngine.decide(msg(), settings: s, now: now.addingTimeInterval(700)).banner == false, "message dated before: late")
    var later = msg(); later.date = Int64(now.timeIntervalSince1970 + 700)
    check(AlertEngine.decide(later, settings: s, now: now.addingTimeInterval(700)).banner, "pause expired")
    s.snoozeUntil = nil

    // Rules: the first match wins.
    var r1 = AlertRule(); r1.name = "Backups"; r1.pattern = "rsync"; r1.action = .silence; r1.markRead = true; r1.archive = true
    var r2 = AlertRule(); r2.name = "Smoke"; r2.pattern = "smoke|fum[ée]e"; r2.isRegex = true; r2.action = .insist; r2.sound = "siren"
    var r3 = AlertRule(); r3.name = "Whole house"; r3.aid = "1"; r3.action = .quiet
    s.rules = [r1, r2, r3]
    d = AlertEngine.decide(msg(body: "RSYNC finished"), settings: s, now: now)
    check(!d.banner && !d.sound && d.markRead && d.archive, "rule: silence + read + archive")
    d = AlertEngine.decide(msg(-1, aid: "7", title: "Détecteur de fumée"), settings: s, now: now)
    check(d.persistent && d.sound && d.soundName == "siren", "persistent rule with forced sound")
    d = AlertEngine.decide(msg(aid: "1"), settings: s, now: now)
    check(d.banner && !d.sound && d.reason.contains("Whole house"), "rule by application: \(d.reason)")
    s.rules[0].enabled = false
    check(AlertEngine.decide(msg(aid: "5", body: "rsync"), settings: s, now: now).sound, "disabled rule ignored")
    var bad = AlertRule(); bad.pattern = "(("; bad.isRegex = true
    check(!bad.matches(msg()), "invalid expression: no match")
    var rp = AlertRule(); rp.priority = 2; rp.action = .silence
    s.rules = [rp]
    d = AlertEngine.decide(msg(2), settings: s, now: now)
    check(!d.banner && !d.persistent, "emergency silenced by an explicit rule")
    s.rules = []
    s.playSounds = false
    check(!AlertEngine.decide(msg(), settings: s, now: now).sound, "sounds off")

    // Settings: lenient decoding.
    let partial = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"autoArchiveDays": 7}"#.utf8))
    check(partial.autoArchiveDays == 7 && partial.compressAfterDays == 180 && partial.markReadOnSelect, "partial settings")
    check(partial.language == "auto", "settings from an older version: automatic language")
    check(partial.reduceToMenuBar && partial.showMenuBarExtra, "settings from an older version: reduce to menu bar on")
    var full = AppSettings(); full.rules = [r2]; full.snoozeUntil = Date(timeIntervalSince1970: 1_800_000_000); full.language = "fr"
    check(try JSONDecoder().decode(AppSettings.self, from: try JSONEncoder().encode(full)) == full, "settings round trip")
}

// --- export
do {
    var m = make("x1", app: "Cameras", title: "Motion, \"front door\"", body: "line 1\nline 2 https://example.com/clip")
    m.date = 1_780_000_000
    m.priority = 1
    let csv = String(decoding: try Exporter.export([m], format: .csv), as: UTF8.self)
    check(csv.contains("date,app,title,message,priority"), "CSV header")
    check(csv.contains("\"Motion, \"\"front door\"\"\""), "CSV escaping")
    check(csv.contains("\"line 1\nline 2 https://example.com/clip\""), "CSV line break inside quotes")
    let json = try JSONSerialization.jsonObject(with: try Exporter.export([m], format: .json)) as? [[String: Any]]
    check(json?.first?["links"] as? [String] == ["https://example.com/clip"], "links in JSON")
    let md = String(decoding: try Exporter.export([m], format: .markdown), as: UTF8.self)
    check(md.contains("Cameras — Motion") && md.contains("](https://example.com/clip)"), "Markdown")
    check(md.contains("_(high priority)_"), "Markdown priority in English")
    Lang.current = .fr
    let mdFR = String(decoding: try Exporter.export([m], format: .markdown), as: UTF8.self)
    check(mdFR.contains("_(priorité haute)_"), "Markdown priority in French")
    Lang.current = .en
}

// --- Pictures from a Blue Iris server
do {
    var m = Message(umid: "bi1")
    m.url = "blueiris://?camera=Front%20Door&alerts"
    check(BlueIris.camera(in: m) == "Front Door", "camera name read from the notification link")
    m.url = "blueiris://?alerts&CAMERA=Porch"
    check(BlueIris.camera(in: m) == "Porch", "camera name: any position, any case")
    m.url = "https://example.com/?camera=Porch"
    check(BlueIris.camera(in: m) == nil, "camera name: only in blueiris links")
    m.url = nil
    check(BlueIris.camera(in: m) == nil, "camera name: no link")

    check(BlueIris.base(" 192.0.2.10:81/ ")?.absoluteString == "http://192.0.2.10:81", "server address: scheme added, slash removed")
    check(BlueIris.base("https://cams.example.com")?.absoluteString == "https://cams.example.com", "server address: https kept")
    check(BlueIris.base("") == nil && BlueIris.base("ftp://example.com") == nil, "server address: invalid rejected")
    // MD5("user:abc:secret"), computed with `md5 -s`.
    check(BlueIris.loginResponse(user: "user", session: "abc", password: "secret") == "36b8080eb4672232963d1b52f036e620", "login challenge answer")

    let list: [[String: Any]] = [
        ["camera": "Porch", "path": "@300.bvr", "date": 1_000_500],
        ["camera": "Porch", "path": "@200.bvr", "date": 1_000_098],
        ["camera": "Porch", "path": "@100.bvr", "date": 1_000_040],
        ["camera": "Garden", "path": "@150.bvr", "date": 1_000_100],
    ]
    check(BlueIris.pickAlert(list, camera: "porch", near: 1_000_100) == "@200.bvr", "alert picked: closest for that camera")
    check(BlueIris.pickAlert(list, camera: "Porch", near: 1_000_900) == nil, "alert picked: none when too far")
    check(BlueIris.pickAlert(list, camera: "Porch", near: 1_000_450) == "@300.bvr", "alert picked: slightly after the notification")
    check(BlueIris.pickAlert([], camera: "Porch", near: 1) == nil, "alert picked: empty list")
    check(BlueIris.triggerDelay(["offset": 1000, "triggeroffset": 3000]) == 2000 && BlueIris.triggerDelay(["offset": 5]) == 0, "moment of the alert in its recording")
    check(BlueIris.eventURL(base: "192.0.2.10:81", path: "@4242.bvr")?.absoluteString == "http://192.0.2.10:81/ui3.htm?rec=4242&maximize=1", "address of an alert's recording")
    check(BlueIris.eventURL(base: "192.0.2.10", path: "@42&x=1") == nil && BlueIris.eventURL(base: "192.0.2.10", path: "") == nil, "address of a recording: odd record rejected")
    check(BlueIris.isImage(Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00])) && !BlueIris.isImage(Data("<html>".utf8)), "picture recognised")

    var source = ImageSource()
    check(!source.isUsable, "image source: incomplete")
    source.baseURL = "192.0.2.10:81"
    check(source.isUsable, "image source: usable for any application")
    source.aid = "cam"
    check(source.isUsable, "image source: usable for one application")
    var settings = AppSettings()
    settings.imageSources = [source]
    let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
    check(back.imageSources == [source], "image sources saved with the settings")
    check(!String(decoding: try JSONEncoder().encode(settings), as: UTF8.self).lowercased().contains("password"), "no password in the settings")
}

// --- Manual check against a server: tocsin-selftest --blueiris <address> <user> <camera> <unix time> [output.jpg]
// (password read from the TOCSIN_BI_PASSWORD environment variable)
let arguments = CommandLine.arguments
if arguments.count >= 6, arguments[1] == "--blueiris" {
    var source = ImageSource()
    source.aid = "manual"; source.baseURL = arguments[2]; source.username = arguments[3]
    let password = ProcessInfo.processInfo.environment["TOCSIN_BI_PASSWORD"] ?? ""
    let done = DispatchSemaphore(value: 0)
    Task {
        do {
            let client = try BlueIrisClient(source: source, password: password, userAgent: "Tocsin-selftest")
            let data = try await client.alertImage(camera: arguments[4], at: Int64(arguments[5]) ?? 0)
            if arguments.count > 6 { try data.write(to: URL(fileURLWithPath: arguments[6])) }
            print("Blue Iris: picture received, \(data.count) bytes")
            let record = try await client.alertRecord(camera: arguments[4], at: Int64(arguments[5]) ?? 0)
            print("Blue Iris: recording at \(BlueIris.eventURL(base: source.baseURL, path: record)?.absoluteString ?? "?")")
        } catch {
            print("Blue Iris: \(error.localizedDescription)")
            failures += 1
        }
        done.signal()
    }
    done.wait()
}

print(failures == 0 ? "OK: \(checks) checks passed" : "\(failures) failure(s) out of \(checks)")
exit(failures == 0 ? 0 : 1)
