import ServiceManagement
import SwiftUI
import TocsinCore

struct SettingsView: View {
    @State private var tab = Demo.show.split(separator: ":").dropFirst().first.map(String.init) ?? "general"

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings().tabItem { Label(L("General", "Général"), systemImage: "gearshape") }.tag("general")
            AlertSettings().tabItem { Label(L("Alerts", "Alertes"), systemImage: "bell.badge") }.tag("alerts")
            RuleSettings().tabItem { Label(L("Rules", "Règles"), systemImage: "list.bullet.rectangle") }.tag("rules")
            ImageSettings().tabItem { Label("Images", systemImage: "photo") }.tag("images")
            ArchiveSettings().tabItem { Label(L("Archiving", "Archivage"), systemImage: "archivebox") }.tag("archive")
        }
        .frame(width: 620, height: 520)
    }
}

private struct GeneralSettings: View {
    @Environment(AppState.self) private var state
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var confirmLogout = false

    var body: some View {
        @Bindable var state = state
        Form {
            Section(L("Pushover Account", "Compte Pushover")) {
                if let s = state.session {
                    LabeledContent(L("Device", "Appareil"), value: s.deviceName)
                    LabeledContent(L("Status", "État")) { ConnectionBadge() }
                    Button(L("Sign Out…", "Se déconnecter…")) { confirmLogout = true }
                } else {
                    Text(state.demo ? L("Demo mode: no connection to Pushover.", "Mode démo : aucune connexion à Pushover.") : L("Not signed in.", "Non connecté."))
                }
            }
            Section("Application") {
                Picker(L("Language", "Langue"), selection: $state.settings.language) {
                    Text(L("Automatic (system)", "Automatique (système)")).tag("auto")
                    Text("English").tag("en")
                    Text("Français").tag("fr")
                }
                Text(L("Standard menus and date formats follow after Tocsin is reopened.",
                       "Les menus standards et le format des dates suivent à la réouverture de Tocsin."))
                    .font(.caption).foregroundStyle(.secondary)
                Toggle(L("Open Tocsin at login", "Ouvrir Tocsin à l'ouverture de session"), isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in
                        do {
                            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        } catch {
                            state.lastError = L("Could not change the login item: \(error.localizedDescription)", "Réglage d'ouverture de session impossible : \(error.localizedDescription)")
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
                Toggle(L("Show icon in the menu bar", "Afficher l'icône dans la barre des menus"), isOn: $state.settings.showMenuBarExtra)
                Toggle(L("Reduce to the menu bar when the window is closed or minimized", "Réduire dans la barre des menus quand la fenêtre est fermée ou réduite"),
                       isOn: $state.settings.reduceToMenuBar)
                    .disabled(!state.settings.showMenuBarExtra)
                Text(L("Tocsin leaves the Dock and keeps receiving notifications; click the bell in the menu bar to bring it back. ⇧⌘M reduces at any time.",
                       "Tocsin quitte le Dock et continue de recevoir les notifications ; cliquez sur la cloche de la barre des menus pour le retrouver. ⇧⌘M réduit à tout moment."))
                    .font(.caption).foregroundStyle(.secondary)
                Toggle(L("Mark a message as read when selected", "Marquer un message comme lu quand on le sélectionne"), isOn: $state.settings.markReadOnSelect)
            }
            Section(L("Links", "Liens")) {
                Toggle(L("Open links in the background (Tocsin stays in front)", "Ouvrir les liens en arrière-plan (Tocsin reste devant)"), isOn: $state.settings.openLinksInBackground)
                Toggle(L("Ask before opening a link that is not a web page", "Demander avant d'ouvrir un lien qui n'est pas une page web"), isOn: $state.settings.confirmUnusualSchemes)
            }
            Section {
                Text(L("Tocsin \(AppState.version) is an unofficial Open Client. It is not released or supported by Pushover. Accounts and licenses: pushover.net.", "Tocsin \(AppState.version) est un client Open Client non officiel. Il n'est ni publié ni pris en charge par Pushover. Comptes et licences : pushover.net."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .confirmationDialog(L("Sign out of Pushover?", "Se déconnecter de Pushover ?"), isPresented: $confirmLogout) {
            Button(L("Sign Out", "Se déconnecter"), role: .destructive) { state.logout() }
        } message: {
            Text(L("Messages already received stay on this Mac. The device stays registered on your account: remove it on pushover.net if you no longer plan to use it.", "Les messages déjà reçus restent sur ce Mac. L'appareil reste inscrit à votre compte : retirez-le sur pushover.net si vous ne comptez plus l'utiliser."))
        }
    }
}

private struct AlertSettings: View {
    @Environment(AppState.self) private var state

    private func timeBinding(_ keyPath: WritableKeyPath<AppSettings, Int>) -> Binding<Date> {
        Binding {
            Calendar.current.date(bySettingHour: state.settings[keyPath: keyPath] / 60,
                                  minute: state.settings[keyPath: keyPath] % 60, second: 0, of: Date()) ?? Date()
        } set: { date in
            let c = Calendar.current.dateComponents([.hour, .minute], from: date)
            state.settings[keyPath: keyPath] = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        }
    }

    var body: some View {
        @Bindable var state = state
        Form {
            Section(L("Sounds", "Sons")) {
                Toggle(L("Play sounds", "Jouer les sons"), isOn: $state.settings.playSounds)
                LabeledContent(L("Default sound", "Son par défaut")) {
                    HStack {
                        TextField("", text: $state.settings.defaultSound).frame(width: 130)
                        Button(L("Play", "Écouter")) { state.sounds.play(state.settings.defaultSound) }
                    }
                }
                Text(L("Name of a Pushover sound (pushover, bike, bugle, siren, none…), played when the message does not set one.", "Nom d'un son Pushover (pushover, bike, bugle, siren, none…), joué quand le message n'en impose pas."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(L("Priorities", "Priorités")) {
                Toggle(L("Show a banner for low-priority messages", "Afficher une bannière pour les messages de priorité basse"), isOn: $state.settings.lowPriorityBanner)
                Picker(L("Bypass Do Not Disturb and pause", "Passent outre Ne pas déranger et la pause"), selection: $state.settings.bypassPriority) {
                    Text(L("High priority and emergencies", "Priorité haute et urgences")).tag(1)
                    Text(L("Emergencies only", "Urgences seulement")).tag(2)
                }
            }
            Section(L("Do Not Disturb", "Ne pas déranger")) {
                Toggle(L("Daily schedule", "Plage horaire quotidienne"), isOn: $state.settings.quietHoursEnabled)
                DatePicker(L("From", "Début"), selection: timeBinding(\.quietStart), displayedComponents: .hourAndMinute)
                    .disabled(!state.settings.quietHoursEnabled)
                DatePicker(L("To", "Fin"), selection: timeBinding(\.quietEnd), displayedComponents: .hourAndMinute)
                    .disabled(!state.settings.quietHoursEnabled)
                Toggle(L("Keep banners (mute sound only)", "Garder les bannières (couper seulement le son)"), isOn: $state.settings.quietKeepsBanner)
                    .disabled(!state.settings.quietHoursEnabled)
            }
            Section(L("Muted Apps", "Applications en sourdine")) {
                if state.settings.mutedApps.isEmpty {
                    Text(L("None. Right-click an app in the sidebar to mute it.", "Aucune. Clic droit sur une application de la barre latérale pour la mettre en sourdine."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(state.settings.mutedApps, id: \.self) { aid in
                    HStack {
                        Text(state.apps.first { $0.aid == aid }?.name ?? aid)
                        Spacer()
                        Button(L("Unmute", "Réactiver")) { state.toggleMute(aid: aid) }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct RuleSettings: View {
    @Environment(AppState.self) private var state
    @State private var selected: UUID?

    private var index: Int? { state.settings.rules.firstIndex { $0.id == selected } }

    private func move(_ delta: Int) {
        guard let i = index else { return }
        let j = i + delta
        guard state.settings.rules.indices.contains(j) else { return }
        state.settings.rules.swapAt(i, j)
    }

    var body: some View {
        @Bindable var state = state
        VStack(alignment: .leading, spacing: 10) {
            Text(L("When a message arrives, the first enabled rule that matches decides the alert. Order matters.", "À l'arrivée d'un message, la première règle active qui correspond décide de l'alerte. L'ordre compte."))
                .font(.callout).foregroundStyle(.secondary)
            List(selection: $selected) {
                ForEach($state.settings.rules) { $rule in
                    HStack {
                        Toggle("", isOn: $rule.enabled).labelsHidden()
                        Text(rule.name)
                        Spacer()
                        Text(rule.action.label).font(.caption).foregroundStyle(.secondary)
                    }
                    .tag(rule.id)
                }
            }
            .frame(height: 140)
            .border(.separator)
            HStack {
                Button {
                    let rule = AlertRule()
                    state.settings.rules.append(rule)
                    selected = rule.id
                } label: { Image(systemName: "plus") }
                Button {
                    if let i = index {
                        state.settings.rules.remove(at: i)
                        selected = nil
                    }
                } label: { Image(systemName: "minus") }.disabled(index == nil)
                Button { move(-1) } label: { Image(systemName: "arrow.up") }.disabled(index == nil || index == 0)
                Button { move(1) } label: { Image(systemName: "arrow.down") }
                    .disabled(index == nil || index == state.settings.rules.count - 1)
            }
            if let i = index {
                RuleEditor(rule: $state.settings.rules[i])
            } else {
                Text(L("Select a rule to edit it, or create one with +.", "Sélectionnez une règle pour la modifier, ou créez-en une avec +."))
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(16)
        .onChange(of: state.settings.rules.count, initial: true) {
            if index == nil { selected = state.settings.rules.first?.id }
        }
    }
}

private struct RuleEditor: View {
    @Environment(AppState.self) private var state
    @Binding var rule: AlertRule

    private var patternIsInvalid: Bool {
        rule.isRegex && !rule.pattern.isEmpty && (try? NSRegularExpression(pattern: rule.pattern)) == nil
    }

    var body: some View {
        Form {
            TextField(L("Name", "Nom"), text: $rule.name)
            Picker("Application", selection: $rule.aid) {
                Text(L("All", "Toutes")).tag(String?.none)
                ForEach(state.apps) { app in Text(app.name).tag(String?.some(app.aid)) }
            }
            Picker(L("Priority", "Priorité"), selection: $rule.priority) {
                Text(L("All", "Toutes")).tag(Int?.none)
                ForEach([-2, -1, 0, 1, 2], id: \.self) { p in Text(Priority.label(p)).tag(Int?.some(p)) }
            }
            TextField(L("Contains", "Contient"), text: $rule.pattern, prompt: Text(L("text in the title or message (empty: anything)", "texte du titre ou du message (vide : tout)")))
            Toggle(L("Regular expression", "Expression régulière"), isOn: $rule.isRegex)
            if patternIsInvalid {
                Text(L("Invalid expression: the rule will not match any message.", "Expression invalide : la règle ne correspondra à aucun message.")).font(.caption).foregroundStyle(.red)
            }
            Picker(L("Alert", "Alerte"), selection: $rule.action) {
                ForEach(RuleAction.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            TextField(L("Forced sound", "Son imposé"), text: Binding(get: { rule.sound ?? "" }, set: { rule.sound = $0.isEmpty ? nil : $0 }),
                      prompt: Text(L("Pushover sound name (empty: unchanged)", "nom d'un son Pushover (vide : inchangé)")))
            Toggle(L("Mark as read on arrival", "Marquer comme lu à l'arrivée"), isOn: $rule.markRead)
            Toggle(L("Archive on arrival", "Archiver à l'arrivée"), isOn: $rule.archive)
        }
        .formStyle(.columns)
    }
}

private struct ArchiveSettings: View {
    @Environment(AppState.self) private var state

    private func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    var body: some View {
        @Bindable var state = state
        Form {
            Section(L("Automatic Archiving", "Archivage automatique")) {
                Picker(L("Archive messages after", "Archiver les messages après"), selection: $state.settings.autoArchiveDays) {
                    Text(L("Never", "Jamais")).tag(0)
                    ForEach([7, 14, 30, 60, 90], id: \.self) { Text(L("\($0) days", "\($0) jours")).tag($0) }
                }
                Toggle(L("Read messages only", "Seulement les messages lus"), isOn: $state.settings.autoArchiveOnlyRead)
                    .disabled(state.settings.autoArchiveDays == 0)
                Text(L("An archived message leaves the inbox but stays viewable and searchable. Starred messages and unacknowledged emergencies are never archived automatically.", "Un message archivé quitte la boîte de réception mais reste consultable et cherchable. Les messages suivis et les urgences non acquittées ne sont jamais archivés automatiquement."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Compression") {
                Picker(L("Compress archived messages after", "Compresser les messages archivés après"), selection: $state.settings.compressAfterDays) {
                    Text(L("Never", "Jamais")).tag(0)
                    ForEach([30, 90, 180, 365], id: \.self) { Text(L("\($0) days", "\($0) jours")).tag($0) }
                }
                Text(L("Compressed messages leave the database for one gzip file per month (YYYY-MM.jsonl.gz, readable with zcat). They stay viewable in the sidebar, read-only.", "Les messages compressés sortent de la base et vont dans un fichier gzip par mois (AAAA-MM.jsonl.gz, lisible avec zcat). Ils restent consultables dans la barre latérale, en lecture seule."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(L("Storage", "Stockage")) {
                LabeledContent(L("Database", "Base"), value: "\(state.counts[.all] ?? 0) message(s), \(size(state.databaseSize))")
                LabeledContent(L("Compressed Archives", "Archives compressées"), value: L("\(state.archives.count) month(s), \(size(state.archiver.totalSize))", "\(state.archives.count) mois, \(size(state.archiver.totalSize))"))
                HStack {
                    Button(L("Archive and Compress Now", "Archiver et compresser maintenant")) { state.runMaintenance() }
                    Button(L("Open Data Folder", "Ouvrir le dossier des données")) { NSWorkspace.shared.open(state.root) }
                }
                if let report = state.maintenanceReport {
                    Text(L("Last run: \(report)", "Dernier passage : \(report)")).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct ImageSettings: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state
        let apps = state.store.apps()
        Form {
            Section {
                Text(L("Pushover does not deliver image attachments to third-party clients. For camera alerts sent by Blue Iris, Tocsin can fetch the picture of the alert from your own server instead: it reads the camera name in the notification link and asks the server for the alert recorded at that moment.",
                       "Pushover ne transmet pas les images jointes aux clients tiers. Pour les alertes de caméra envoyées par Blue Iris, Tocsin peut récupérer l'image de l'alerte sur votre propre serveur : il lit le nom de la caméra dans le lien de la notification et demande au serveur l'alerte enregistrée à ce moment-là."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach($state.settings.imageSources) { $source in
                ImageSourceEditor(source: $source, apps: apps)
            }
            Section {
                Button(L("Add a Blue Iris Server", "Ajouter un serveur Blue Iris")) { state.settings.imageSources.append(ImageSource()) }
                LabeledContent(L("Stored Pictures", "Images conservées"),
                               value: "\(state.attachments.count), \(ByteCountFormatter.string(fromByteCount: state.attachments.totalSize, countStyle: .file))")
                Text(L("The server must be reachable from this Mac, and the user needs access to clips. The password is kept in the macOS Keychain. A picture is deleted with its message.",
                       "Le serveur doit être joignable depuis ce Mac, et l'utilisateur doit avoir accès aux clips. Le mot de passe est conservé dans le Trousseau macOS. Une image est supprimée avec son message."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct ImageSourceEditor: View {
    @Environment(AppState.self) private var state
    @Binding var source: ImageSource
    let apps: [AppInfo]
    @State private var password = ""
    @State private var hasPassword = false
    @State private var testing = false
    @State private var result: String?

    private func savePassword() {
        guard !password.isEmpty else { return }
        state.setImagePassword(password, for: source)
        hasPassword = state.hasImagePassword(source)
        password = ""
    }

    var body: some View {
        Section(L("Blue Iris Server", "Serveur Blue Iris")) {
            Toggle(L("Enabled", "Activé"), isOn: $source.enabled)
            Picker(L("Pushover application", "Application Pushover"), selection: $source.aid) {
                Text(L("Any (messages with a Blue Iris link)", "Toutes (messages avec un lien Blue Iris)")).tag("")
                ForEach(apps) { Text($0.name).tag($0.aid) }
                if !source.aid.isEmpty, !apps.contains(where: { $0.aid == source.aid }) {
                    Text(source.aid).tag(source.aid)
                }
            }
            TextField(L("Server address", "Adresse du serveur"), text: $source.baseURL, prompt: Text(verbatim: "http://192.0.2.10:81"))
                .autocorrectionDisabled()
            TextField(L("User", "Utilisateur"), text: $source.username).autocorrectionDisabled()
            SecureField(L("Password", "Mot de passe"), text: $password,
                        prompt: Text(hasPassword ? L("Saved in the Keychain", "Enregistré dans le Trousseau") : ""))
                .onSubmit { savePassword() }
            HStack {
                Button(L("Test Connection", "Tester la connexion")) {
                    savePassword()
                    testing = true
                    result = nil
                    let current = source
                    Task {
                        result = await state.testImageSource(current)
                        testing = false
                    }
                }
                .disabled(testing || BlueIris.base(source.baseURL) == nil)
                if testing { ProgressView().controlSize(.small) }
                if let result { Text(result).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                Spacer()
                Button(L("Remove", "Supprimer"), role: .destructive) { state.removeImageSource(source.id) }
            }
        }
        .onAppear { hasPassword = state.hasImagePassword(source) }
    }
}
