import SwiftUI
import TocsinCore

struct MainView: View {
    @Environment(AppState.self) private var state
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @State private var confirmDelete = false

    var body: some View {
        @Bindable var state = state
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 190, ideal: 225, max: 320)
        } content: {
            MessageListView()
                .navigationSplitViewColumnWidth(min: 320, ideal: 420, max: 700)
        } detail: {
            DetailView()
        }
        .searchable(text: $state.search, placement: .toolbar, prompt: "Rechercher dans \(state.title)")
        .toolbar { toolbar }
        .confirmationDialog("Supprimer définitivement \(state.editableSelection.count) message(s) ?",
                            isPresented: $confirmDelete) {
            Button("Supprimer", role: .destructive) { state.delete(ids: state.editableSelection) }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Les messages supprimés ne sont plus sur les serveurs de Pushover : ils ne peuvent pas être récupérés.")
        }
        .alert("Tocsin", isPresented: Binding(get: { state.lastError != nil }, set: { if !$0 { state.lastError = nil } })) {
            Button("OK") { state.lastError = nil }
        } message: {
            Text(state.lastError ?? "")
        }
        .sheet(isPresented: .constant(state.needsLogin)) { LoginView() }
        .environment(\.openURL, OpenURLAction { url in
            state.open(url)
            return .handled
        })
        .onAppear {
            state.openMainWindow = { openWindow(id: "main") }
            if state.demo, Demo.show.hasPrefix("settings") { openSettings() }
        }
        .onChange(of: state.selection) { _, selection in
            if state.settings.markReadOnSelect, selection.count == 1, let id = selection.first,
               state.messages.first(where: { $0.id == id })?.read == false {
                state.setRead(true, ids: selection)
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        let editable = state.editableSelection
        ToolbarItemGroup {
            Button { state.toggleRead(ids: editable) } label: { Label("Lu / non lu", systemImage: "envelope.badge") }
                .help("Marquer comme lu ou non lu (⇧⌘U)")
                .disabled(editable.isEmpty)
            Button { state.toggleStar(ids: editable) } label: { Label("Suivre", systemImage: "star") }
                .help("Suivre : un message suivi n'est jamais archivé ni compressé automatiquement (⇧⌘L)")
                .disabled(editable.isEmpty)
            Button { state.toggleArchived(ids: editable) } label: { Label("Archiver", systemImage: "archivebox") }
                .help("Archiver ou désarchiver (⌘E)")
                .disabled(editable.isEmpty)
            Button { confirmDelete = true } label: { Label("Supprimer", systemImage: "trash") }
                .help("Supprimer définitivement")
                .disabled(editable.isEmpty)
        }
        ToolbarItem {
            Menu {
                ExportMenuItems(items: state.selectedMessages, label: "la sélection")
                Divider()
                ExportMenuItems(items: state.messages, label: "la liste affichée")
            } label: {
                Label("Exporter", systemImage: "square.and.arrow.up")
            }
            .help("Exporter en JSON, CSV ou Markdown")
        }
        ToolbarItem { SnoozeMenu() }
        ToolbarItem {
            Button { state.refresh() } label: { Label("Actualiser", systemImage: "arrow.clockwise") }
                .help("Actualiser (⌘R)")
        }
    }
}

struct ExportMenuItems: View {
    @Environment(AppState.self) private var state
    let items: [Message]
    let label: String

    var body: some View {
        ForEach(ExportFormat.allCases) { format in
            Button("Exporter \(label) en \(format.label) (\(items.count))") { state.export(items, format: format) }
                .disabled(items.isEmpty)
        }
    }
}

// MARK: Barre latérale

struct SidebarView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state
        List(selection: $state.sidebar) {
            Section("Messages") {
                row("Réception", "tray", .inbox, badge: state.unreadTotal)
                row("Non lus", "envelope.badge", .unread)
                row("Suivis", "star", .starred, count: state.counts[.starred])
                row("Urgences", "exclamationmark.triangle", .emergency, count: state.counts[.emergency])
                row("Archivés", "archivebox", .archived, count: state.counts[.archived])
                row("Tous", "tray.2", .all, count: state.counts[.all])
            }
            if !state.apps.isEmpty {
                Section("Applications") {
                    ForEach(state.apps) { app in
                        let muted = state.settings.mutedApps.contains(app.aid)
                        HStack(spacing: 8) {
                            AppIconView(icon: app.icon, name: app.name, size: 18)
                            Text(app.name).lineLimit(1)
                            if muted { Image(systemName: "bell.slash").font(.caption).foregroundStyle(.secondary) }
                            Spacer()
                            if app.unread > 0 { Text("\(app.unread)").font(.caption).foregroundStyle(.secondary) }
                        }
                        .tag(SidebarItem.app(app.aid))
                        .contextMenu {
                            Button(muted ? "Réactiver les alertes" : "Mettre en sourdine") { state.toggleMute(aid: app.aid) }
                            Button("Tout marquer comme lu") { state.markAllRead(aid: app.aid) }
                        }
                    }
                }
            }
            if !state.archives.isEmpty {
                Section("Archives compressées") {
                    Label("Toutes", systemImage: "doc.zipper").tag(SidebarItem.compressedAll)
                    ForEach(state.archives) { file in
                        HStack {
                            Label(file.month, systemImage: "calendar")
                            Spacer()
                            Text(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .tag(SidebarItem.compressed(file.month))
                        .contextMenu {
                            Button("Restaurer ce mois dans la base") { state.restoreArchive(file.month) }
                            Button("Afficher dans le Finder") { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            ConnectionBadge()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.bar)
        }
    }

    private func row(_ title: String, _ symbol: String, _ item: SidebarItem, badge: Int = 0, count: Int? = nil) -> some View {
        HStack {
            Label(title, systemImage: symbol)
            Spacer()
            if badge > 0 {
                Text("\(badge)").font(.caption.bold()).padding(.horizontal, 6).padding(.vertical, 1)
                    .background(Color.accentColor, in: Capsule()).foregroundStyle(.white)
            } else if let count, count > 0 {
                Text("\(count)").font(.caption).foregroundStyle(.secondary)
            }
        }
        .tag(item)
    }
}

// MARK: Liste des messages

struct MessageListView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state
        Group {
            if state.messages.isEmpty {
                ContentUnavailableView {
                    Label(state.search.isEmpty ? "Aucun message" : "Aucun résultat", systemImage: state.search.isEmpty ? "tray" : "magnifyingglass")
                } description: {
                    Text(state.search.isEmpty ? "Rien à afficher dans « \(state.title) »." : "Aucun message ne contient « \(state.search) ».")
                }
            } else {
                List(selection: $state.selection) {
                    ForEach(state.sections) { section in
                        Section(Self.dayTitle(section.day)) {
                            ForEach(section.items) { m in MessageRow(message: m) }
                        }
                    }
                    if state.truncated {
                        Text("Seuls les \(AppState.listLimit) messages les plus récents sont affichés. Précisez la recherche pour voir les autres.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .listStyle(.inset)
                .contextMenu(forSelectionType: Int64.self) { ids in
                    MessageContextMenu(ids: ids)
                } primaryAction: { ids in
                    state.openFirstLink(ids: ids)
                }
                .onDeleteCommand { state.setArchived(true, ids: state.editableSelection) }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            // Arrêt définitif de la connexion : on le dit clairement, avec de quoi repartir.
            if case .stopped(let reason) = state.connection {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                    Text("Réception interrompue : \(reason)").font(.callout).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Réessayer") { state.connect() }
                    Button("Se reconnecter…") { state.logout() }
                }
                .padding(10)
                .background(.yellow.opacity(0.15))
            }
        }
        .navigationTitle(state.title)
        .navigationSubtitle("\(state.messages.count) message(s)" + (state.showingCompressed ? " · lecture seule" : ""))
    }

    static func dayTitle(_ day: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return "Aujourd'hui" }
        if cal.isDateInYesterday(day) { return "Hier" }
        return day.formatted(.dateTime.weekday(.wide).day().month(.wide).year())
    }
}

struct MessageRow: View {
    let message: Message

    var body: some View {
        let m = message
        HStack(alignment: .top, spacing: 9) {
            Circle().fill(m.read ? Color.clear : Color.accentColor).frame(width: 8, height: 8).padding(.top, 11)
            AppIconView(icon: m.icon, name: m.app)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    if let color = priorityColor(m.priority) {
                        Image(systemName: m.priority >= 2 ? "exclamationmark.triangle.fill" : "exclamationmark.circle.fill")
                            .foregroundStyle(color).font(.caption)
                    }
                    Text(m.displayTitle).fontWeight(m.read ? .regular : .semibold).lineLimit(1)
                    Spacer(minLength: 6)
                    if m.starred { Image(systemName: "star.fill").foregroundStyle(.yellow).font(.caption) }
                    if m.archived { Image(systemName: "archivebox").foregroundStyle(.secondary).font(.caption) }
                    if m.url != nil || m.body.contains("://") { Image(systemName: "link").foregroundStyle(.secondary).font(.caption) }
                    Text(m.when.formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                }
                if !m.title.isEmpty { Text(m.app).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                Text(MessageText.plainText(m).replacingOccurrences(of: "\n", with: " "))
                    .font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .padding(.vertical, 3)
    }
}

struct MessageContextMenu: View {
    @Environment(AppState.self) private var state
    let ids: Set<Int64>

    var body: some View {
        let targets = state.messages.filter { ids.contains($0.id) }
        let editable = ids.filter { $0 > 0 }
        if let first = targets.first, targets.count == 1 {
            let links = MessageText.links(in: first)
            ForEach(links.prefix(5)) { link in
                Button("Ouvrir \(link.title ?? link.url.host ?? link.url.absoluteString)") { state.open(link.url) }
            }
            if let link = links.first {
                Button("Copier le lien") { state.copy(link.url.absoluteString) }
            }
            Button("Copier le texte") { state.copy(MessageText.plainText(first)) }
            Divider()
        }
        if !editable.isEmpty {
            Button("Marquer comme lu / non lu") { state.toggleRead(ids: editable) }
            Button("Suivre / ne plus suivre") { state.toggleStar(ids: editable) }
            Button("Archiver / désarchiver") { state.toggleArchived(ids: editable) }
            Divider()
        }
        if let first = targets.first, targets.count == 1, !first.aid.isEmpty {
            Button(state.settings.mutedApps.contains(first.aid) ? "Réactiver les alertes de \(first.app)" : "Mettre \(first.app) en sourdine") {
                state.toggleMute(aid: first.aid)
            }
            Divider()
        }
        Menu("Exporter") { ExportMenuItems(items: targets, label: "la sélection") }
        if !editable.isEmpty {
            Divider()
            Button("Supprimer définitivement", role: .destructive) { state.delete(ids: editable) }
        }
    }
}

// MARK: Détail

struct DetailView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let selected = state.selectedMessages
        if selected.count == 1 {
            MessageDetail(message: selected[0])
        } else if selected.isEmpty {
            ContentUnavailableView("Aucun message sélectionné", systemImage: "bell",
                                   description: Text("Choisissez un message pour le lire."))
        } else {
            ContentUnavailableView("\(selected.count) messages sélectionnés", systemImage: "checklist",
                                   description: Text("Utilisez la barre d'outils pour les marquer, les archiver, les exporter ou les supprimer."))
        }
    }
}

struct MessageDetail: View {
    @Environment(AppState.self) private var state
    let message: Message

    private var attributed: AttributedString {
        var out = AttributedString()
        for span in MessageText.spans(for: message) {
            var part = AttributedString(span.text)
            var font = Font.body
            if span.bold { font = font.bold() }
            if span.italic { font = font.italic() }
            part.font = font
            if span.underline { part.underlineStyle = .single }
            if let c = span.color, let color = Color(html: c) { part.foregroundColor = color }
            if let link = span.link {
                part.link = link
                part.underlineStyle = .single
            }
            out.append(part)
        }
        return out
    }

    var body: some View {
        let m = message
        let links = MessageText.links(in: m)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 12) {
                    AppIconView(icon: m.icon, name: m.app, size: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(m.displayTitle).font(.title2.weight(.semibold)).textSelection(.enabled)
                        Text("\(m.app) · \(m.when.formatted(date: .complete, time: .standard))")
                            .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                        HStack(spacing: 6) {
                            if m.priority != 0 { tag("Priorité \(Priority.label(m.priority).lowercased())", priorityColor(m.priority) ?? .gray) }
                            if m.starred { tag("Suivi", .yellow) }
                            if m.archived { tag(m.isCompressed ? "Archive compressée" : "Archivé", .gray) }
                            if state.settings.mutedApps.contains(m.aid) { tag("Application en sourdine", .gray) }
                        }
                    }
                    Spacer()
                }

                if m.needsAck {
                    HStack {
                        Label("Urgence non acquittée : Pushover la répète jusqu'à l'acquittement.", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                        Spacer()
                        Button("Acquitter") { state.dismissAlert(m) }.buttonStyle(.borderedProminent).tint(.red)
                    }
                    .padding(10)
                    .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                }

                Divider()

                Text(attributed)
                    .textSelection(.enabled)
                    .lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if !links.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(links.count == 1 ? "Lien" : "Liens (\(links.count))").font(.headline)
                        ForEach(links) { link in LinkRow(link: link) }
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .id(m.id)
    }

    private func tag(_ text: String, _ color: Color) -> some View {
        Text(text).font(.caption).padding(.horizontal, 7).padding(.vertical, 2)
            .background(color.opacity(0.18), in: Capsule())
    }
}

struct LinkRow: View {
    @Environment(AppState.self) private var state
    let link: LinkItem

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: link.isUnusualScheme ? "arrow.up.forward.app" : "link")
                .foregroundStyle(.secondary).frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(link.title ?? link.url.host ?? link.url.absoluteString).lineLimit(1)
                // L'adresse réelle est toujours visible, même quand le texte du lien dit autre chose.
                Text(link.url.absoluteString).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            }
            Spacer()
            Button("Ouvrir") { state.open(link.url) }
            Button { state.copy(link.url.absoluteString) } label: { Image(systemName: "doc.on.doc") }
                .help("Copier l'adresse")
        }
        .padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}
