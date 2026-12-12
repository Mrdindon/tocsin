import ServiceManagement
import SwiftUI
import TocsinCore

struct SettingsView: View {
    @State private var tab = Demo.show.split(separator: ":").dropFirst().first.map(String.init) ?? "general"

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings().tabItem { Label("Général", systemImage: "gearshape") }.tag("general")
            AlertSettings().tabItem { Label("Alertes", systemImage: "bell.badge") }.tag("alerts")
            RuleSettings().tabItem { Label("Règles", systemImage: "list.bullet.rectangle") }.tag("rules")
            ArchiveSettings().tabItem { Label("Archivage", systemImage: "archivebox") }.tag("archive")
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
            Section("Compte Pushover") {
                if let s = state.session {
                    LabeledContent("Appareil", value: s.deviceName)
                    LabeledContent("État") { ConnectionBadge() }
                    Button("Se déconnecter…") { confirmLogout = true }
                } else {
                    Text(state.demo ? "Mode démo : aucune connexion à Pushover." : "Non connecté.")
                }
            }
            Section("Application") {
                Toggle("Ouvrir Tocsin à l'ouverture de session", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in
                        do {
                            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        } catch {
                            state.lastError = "Réglage d'ouverture de session impossible : \(error.localizedDescription)"
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
                Toggle("Afficher l'icône dans la barre des menus", isOn: $state.settings.showMenuBarExtra)
                Toggle("Marquer un message comme lu quand on le sélectionne", isOn: $state.settings.markReadOnSelect)
            }
            Section("Liens") {
                Toggle("Ouvrir les liens en arrière-plan (Tocsin reste devant)", isOn: $state.settings.openLinksInBackground)
                Toggle("Demander avant d'ouvrir un lien qui n'est pas une page web", isOn: $state.settings.confirmUnusualSchemes)
            }
            Section {
                Text("Tocsin \(AppState.version) est un client Open Client non officiel. Il n'est ni publié ni pris en charge par Pushover. Comptes et licences : pushover.net.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Se déconnecter de Pushover ?", isPresented: $confirmLogout) {
            Button("Se déconnecter", role: .destructive) { state.logout() }
        } message: {
            Text("Les messages déjà reçus restent sur ce Mac. L'appareil reste inscrit à votre compte : retirez-le sur pushover.net si vous ne comptez plus l'utiliser.")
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
            Section("Sons") {
                Toggle("Jouer les sons", isOn: $state.settings.playSounds)
                LabeledContent("Son par défaut") {
                    HStack {
                        TextField("", text: $state.settings.defaultSound).frame(width: 130)
                        Button("Écouter") { state.sounds.play(state.settings.defaultSound) }
                    }
                }
                Text("Nom d'un son Pushover (pushover, bike, bugle, siren, none…), joué quand le message n'en impose pas.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Priorités") {
                Toggle("Afficher une bannière pour les messages de priorité basse", isOn: $state.settings.lowPriorityBanner)
                Picker("Passent outre Ne pas déranger et la pause", selection: $state.settings.bypassPriority) {
                    Text("Priorité haute et urgences").tag(1)
                    Text("Urgences seulement").tag(2)
                }
            }
            Section("Ne pas déranger") {
                Toggle("Plage horaire quotidienne", isOn: $state.settings.quietHoursEnabled)
                DatePicker("Début", selection: timeBinding(\.quietStart), displayedComponents: .hourAndMinute)
                    .disabled(!state.settings.quietHoursEnabled)
                DatePicker("Fin", selection: timeBinding(\.quietEnd), displayedComponents: .hourAndMinute)
                    .disabled(!state.settings.quietHoursEnabled)
                Toggle("Garder les bannières (couper seulement le son)", isOn: $state.settings.quietKeepsBanner)
                    .disabled(!state.settings.quietHoursEnabled)
            }
            Section("Applications en sourdine") {
                if state.settings.mutedApps.isEmpty {
                    Text("Aucune. Clic droit sur une application de la barre latérale pour la mettre en sourdine.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(state.settings.mutedApps, id: \.self) { aid in
                    HStack {
                        Text(state.apps.first { $0.aid == aid }?.name ?? aid)
                        Spacer()
                        Button("Réactiver") { state.toggleMute(aid: aid) }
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
            Text("À l'arrivée d'un message, la première règle active qui correspond décide de l'alerte. L'ordre compte.")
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
                Text("Sélectionnez une règle pour la modifier, ou créez-en une avec +.")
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
            TextField("Nom", text: $rule.name)
            Picker("Application", selection: $rule.aid) {
                Text("Toutes").tag(String?.none)
                ForEach(state.apps) { app in Text(app.name).tag(String?.some(app.aid)) }
            }
            Picker("Priorité", selection: $rule.priority) {
                Text("Toutes").tag(Int?.none)
                ForEach([-2, -1, 0, 1, 2], id: \.self) { p in Text(Priority.label(p)).tag(Int?.some(p)) }
            }
            TextField("Contient", text: $rule.pattern, prompt: Text("texte du titre ou du message (vide : tout)"))
            Toggle("Expression régulière", isOn: $rule.isRegex)
            if patternIsInvalid {
                Text("Expression invalide : la règle ne correspondra à aucun message.").font(.caption).foregroundStyle(.red)
            }
            Picker("Alerte", selection: $rule.action) {
                ForEach(RuleAction.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            TextField("Son imposé", text: Binding(get: { rule.sound ?? "" }, set: { rule.sound = $0.isEmpty ? nil : $0 }),
                      prompt: Text("nom d'un son Pushover (vide : inchangé)"))
            Toggle("Marquer comme lu à l'arrivée", isOn: $rule.markRead)
            Toggle("Archiver à l'arrivée", isOn: $rule.archive)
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
            Section("Archivage automatique") {
                Picker("Archiver les messages après", selection: $state.settings.autoArchiveDays) {
                    Text("Jamais").tag(0)
                    ForEach([7, 14, 30, 60, 90], id: \.self) { Text("\($0) jours").tag($0) }
                }
                Toggle("Seulement les messages lus", isOn: $state.settings.autoArchiveOnlyRead)
                    .disabled(state.settings.autoArchiveDays == 0)
                Text("Un message archivé quitte la boîte de réception mais reste consultable et cherchable. Les messages suivis et les urgences non acquittées ne sont jamais archivés automatiquement.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Compression") {
                Picker("Compresser les messages archivés après", selection: $state.settings.compressAfterDays) {
                    Text("Jamais").tag(0)
                    ForEach([30, 90, 180, 365], id: \.self) { Text("\($0) jours").tag($0) }
                }
                Text("Les messages compressés sortent de la base et vont dans un fichier gzip par mois (AAAA-MM.jsonl.gz, lisible avec zcat). Ils restent consultables dans la barre latérale, en lecture seule.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Stockage") {
                LabeledContent("Base", value: "\(state.counts[.all] ?? 0) message(s), \(size(state.databaseSize))")
                LabeledContent("Archives compressées", value: "\(state.archives.count) mois, \(size(state.archiver.totalSize))")
                HStack {
                    Button("Archiver et compresser maintenant") { state.runMaintenance() }
                    Button("Ouvrir le dossier des données") { NSWorkspace.shared.open(state.root) }
                }
                if let report = state.maintenanceReport {
                    Text("Dernier passage : \(report)").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }
}
