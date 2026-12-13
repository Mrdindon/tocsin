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
        .searchable(text: $state.search, placement: .toolbar, prompt: L("Search \(state.title)", "Rechercher dans \(state.title)"))
        .toolbar { toolbar }
        .confirmationDialog(L("Permanently delete \(state.editableSelection.count) message(s)?", "Supprimer définitivement \(state.editableSelection.count) message(s) ?"),
                            isPresented: $confirmDelete) {
            Button(L("Delete", "Supprimer"), role: .destructive) { state.delete(ids: state.editableSelection) }
            Button(L("Cancel", "Annuler"), role: .cancel) {}
        } message: {
            Text(L("Deleted messages are no longer on Pushover's servers: they cannot be recovered.", "Les messages supprimés ne sont plus sur les serveurs de Pushover : ils ne peuvent pas être récupérés."))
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
            state.enterForeground()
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
            Button { state.toggleRead(ids: editable) } label: { Label(L("Read / Unread", "Lu / non lu"), systemImage: "envelope.badge") }
                .help(L("Mark as read or unread (⇧⌘U)", "Marquer comme lu ou non lu (⇧⌘U)"))
                .disabled(editable.isEmpty)
            Button { state.toggleStar(ids: editable) } label: { Label(L("Star", "Suivre"), systemImage: "star") }
                .help(L("Star: a starred message is never archived or compressed automatically (⇧⌘L)", "Suivre : un message suivi n'est jamais archivé ni compressé automatiquement (⇧⌘L)"))
                .disabled(editable.isEmpty)
            Button { state.toggleArchived(ids: editable) } label: { Label(L("Archive", "Archiver"), systemImage: "archivebox") }
                .help(L("Archive or unarchive (⌘E)", "Archiver ou désarchiver (⌘E)"))
                .disabled(editable.isEmpty)
            Button { confirmDelete = true } label: { Label(L("Delete", "Supprimer"), systemImage: "trash") }
                .help(L("Delete Permanently", "Supprimer définitivement"))
                .disabled(editable.isEmpty)
        }
        ToolbarItem {
            Menu {
                ExportMenuItems(items: state.selectedMessages, label: L("selection", "la sélection"))
                Divider()
                ExportMenuItems(items: state.messages, label: L("displayed list", "la liste affichée"))
            } label: {
                Label(L("Export", "Exporter"), systemImage: "square.and.arrow.up")
            }
            .help(L("Export as JSON, CSV or Markdown", "Exporter en JSON, CSV ou Markdown"))
        }
        ToolbarItem { SnoozeMenu() }
        ToolbarItem {
            Button { state.refresh() } label: { Label(L("Refresh", "Actualiser"), systemImage: "arrow.clockwise") }
                .help(L("Refresh (⌘R)", "Actualiser (⌘R)"))
        }
    }
}

struct ExportMenuItems: View {
    @Environment(AppState.self) private var state
    let items: [Message]
    let label: String

    var body: some View {
        ForEach(ExportFormat.allCases) { format in
            Button(L("Export \(label) as \(format.label) (\(items.count))", "Exporter \(label) en \(format.label) (\(items.count))")) { state.export(items, format: format) }
                .disabled(items.isEmpty)
        }
    }
}

// MARK: Sidebar

struct SidebarView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state
        List(selection: $state.sidebar) {
            Section("Messages") {
                row(L("Inbox", "Réception"), "tray", .inbox, badge: state.unreadTotal)
                row(L("Unread", "Non lus"), "envelope.badge", .unread)
                row(L("Starred", "Suivis"), "star", .starred, count: state.counts[.starred])
                row(L("Emergencies", "Urgences"), "exclamationmark.triangle", .emergency, count: state.counts[.emergency])
                row(L("Archived", "Archivés"), "archivebox", .archived, count: state.counts[.archived])
                row(L("All", "Tous"), "tray.2", .all, count: state.counts[.all])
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
                            Button(muted ? L("Resume Alerts", "Réactiver les alertes") : L("Mute", "Mettre en sourdine")) { state.toggleMute(aid: app.aid) }
                            Button(L("Mark All as Read", "Tout marquer comme lu")) { state.markAllRead(aid: app.aid) }
                        }
                    }
                }
            }
            if !state.archives.isEmpty {
                Section(L("Compressed Archives", "Archives compressées")) {
                    Label(L("All", "Toutes"), systemImage: "doc.zipper").tag(SidebarItem.compressedAll)
                    ForEach(state.archives) { file in
                        HStack {
                            Label(file.month, systemImage: "calendar")
                            Spacer()
                            Text(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .tag(SidebarItem.compressed(file.month))
                        .contextMenu {
                            Button(L("Restore This Month to the Database", "Restaurer ce mois dans la base")) { state.restoreArchive(file.month) }
                            Button(L("Show in Finder", "Afficher dans le Finder")) { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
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

// MARK: Message list

struct MessageListView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state
        Group {
            if state.messages.isEmpty {
                ContentUnavailableView {
                    Label(state.search.isEmpty ? L("No messages", "Aucun message") : L("No results", "Aucun résultat"), systemImage: state.search.isEmpty ? "tray" : "magnifyingglass")
                } description: {
                    Text(state.search.isEmpty ? L("Nothing to show in “\(state.title)”.", "Rien à afficher dans « \(state.title) ».") : L("No message contains “\(state.search)”.", "Aucun message ne contient « \(state.search) »."))
                }
            } else {
                List(selection: $state.selection) {
                    ForEach(state.sections) { section in
                        Section(Self.dayTitle(section.day)) {
                            ForEach(section.items) { m in MessageRow(message: m) }
                        }
                    }
                    if state.truncated {
                        Text(L("Only the \(AppState.listLimit) most recent messages are shown. Narrow the search to see the others.", "Seuls les \(AppState.listLimit) messages les plus récents sont affichés. Précisez la recherche pour voir les autres."))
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
            // Connection permanently stopped: say so clearly, with a way to recover.
            if case .stopped(let reason) = state.connection {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                    Text(L("Receiving stopped: \(reason)", "Réception interrompue : \(reason)")).font(.callout).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(L("Retry", "Réessayer")) { state.connect() }
                    Button(L("Sign In Again…", "Se reconnecter…")) { state.logout() }
                }
                .padding(10)
                .background(.yellow.opacity(0.15))
            }
        }
        .navigationTitle(state.title)
        .navigationSubtitle("\(state.messages.count) message(s)" + (state.showingCompressed ? L(" · read-only", " · lecture seule") : ""))
    }

    static func dayTitle(_ day: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return L("Today", "Aujourd'hui") }
        if cal.isDateInYesterday(day) { return L("Yesterday", "Hier") }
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
                Button(L("Open \(link.title ?? link.url.host ?? link.url.absoluteString)", "Ouvrir \(link.title ?? link.url.host ?? link.url.absoluteString)")) { state.open(link.url, of: first) }
            }
            if let link = links.first {
                Button(L("Copy Link", "Copier le lien")) { state.copy(link.url.absoluteString) }
            }
            Button(L("Copy Text", "Copier le texte")) { state.copy(MessageText.plainText(first)) }
            if let raw = state.store.rawJSON(id: first.id) {
                Button(L("Copy Raw Data (JSON)", "Copier les données brutes (JSON)")) { state.copy(raw) }
            }
            Divider()
        }
        if !editable.isEmpty {
            Button(L("Mark as Read / Unread", "Marquer comme lu / non lu")) { state.toggleRead(ids: editable) }
            Button(L("Star / Unstar", "Suivre / ne plus suivre")) { state.toggleStar(ids: editable) }
            Button(L("Archive / Unarchive", "Archiver / désarchiver")) { state.toggleArchived(ids: editable) }
            Divider()
        }
        if let first = targets.first, targets.count == 1, !first.aid.isEmpty {
            Button(state.settings.mutedApps.contains(first.aid) ? L("Unmute \(first.app)", "Réactiver les alertes de \(first.app)") : L("Mute \(first.app)", "Mettre \(first.app) en sourdine")) {
                state.toggleMute(aid: first.aid)
            }
            Divider()
        }
        Menu(L("Export", "Exporter")) { ExportMenuItems(items: targets, label: L("selection", "la sélection")) }
        if !editable.isEmpty {
            Divider()
            Button(L("Delete Permanently", "Supprimer définitivement"), role: .destructive) { state.delete(ids: editable) }
        }
    }
}

// MARK: Detail

struct DetailView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let selected = state.selectedMessages
        if selected.count == 1 {
            MessageDetail(message: selected[0])
        } else if selected.isEmpty {
            ContentUnavailableView(L("No Message Selected", "Aucun message sélectionné"), systemImage: "bell",
                                   description: Text(L("Select a message to read it.", "Choisissez un message pour le lire.")))
        } else {
            ContentUnavailableView(L("\(selected.count) Messages Selected", "\(selected.count) messages sélectionnés"), systemImage: "checklist",
                                   description: Text(L("Use the toolbar to mark, archive, export or delete them.", "Utilisez la barre d'outils pour les marquer, les archiver, les exporter ou les supprimer.")))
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
                            if m.priority != 0 { tag(L("\(Priority.label(m.priority)) priority", "Priorité \(Priority.label(m.priority).lowercased())"), priorityColor(m.priority) ?? .gray) }
                            if m.starred { tag(L("Starred", "Suivi"), .yellow) }
                            if m.archived { tag(m.isCompressed ? L("Compressed archive", "Archive compressée") : L("Archived", "Archivé"), .gray) }
                            if state.settings.mutedApps.contains(m.aid) { tag(L("App muted", "Application en sourdine"), .gray) }
                        }
                    }
                    Spacer()
                }

                if m.needsAck {
                    HStack {
                        Label(L("Unacknowledged emergency: Pushover repeats it until it is acknowledged.", "Urgence non acquittée : Pushover la répète jusqu'à l'acquittement."), systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                        Spacer()
                        Button(L("Acknowledge", "Acquitter")) { state.dismissAlert(m) }.buttonStyle(.borderedProminent).tint(.red)
                    }
                    .padding(10)
                    .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                }

                Divider()

                Text(attributed)
                    .textSelection(.enabled)
                    .lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)

                picture(m)

                if !links.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(links.count == 1 ? L("Link", "Lien") : L("Links (\(links.count))", "Liens (\(links.count))")).font(.headline)
                        ForEach(links) { link in LinkRow(link: link, message: m) }
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .id(m.id)
        .task(id: m.umid) {
            // A message received before its image source was set up, or while the server was away.
            if state.imageSource(for: m) != nil, state.attachments.file(m.umid) == nil,
               state.attachments.status[m.umid] == nil {
                await state.fetchImage(for: m)
            }
        }
    }

    @ViewBuilder
    private func picture(_ m: Message) -> some View {
        if let image = state.attachments.image(m.umid) {
            Image(nsImage: image)
                .resizable().scaledToFit()
                .frame(maxWidth: 640, maxHeight: 440)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .onTapGesture(count: 2) { state.openAttachment(m) }
                .contextMenu {
                    Button(L("Open Picture", "Ouvrir l'image")) { state.openAttachment(m) }
                    Button(L("Copy Picture", "Copier l'image")) { state.copyAttachment(m) }
                    Button(L("Show in Finder", "Afficher dans le Finder")) { state.revealAttachment(m) }
                }
                .help(L("Double-click to open the picture", "Double-cliquez pour ouvrir l'image"))
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if state.imageSource(for: m) != nil {
            switch state.attachments.status[m.umid] {
            case .loading:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(L("Fetching the alert picture…", "Récupération de l'image de l'alerte…"))
                }
                .font(.callout).foregroundStyle(.secondary)
            case .failed(let why):
                HStack(spacing: 8) {
                    Label(L("No picture: \(why)", "Pas d'image : \(why)"), systemImage: "photo")
                        .font(.callout).foregroundStyle(.secondary)
                    Button(L("Retry", "Réessayer")) { Task { await state.fetchImage(for: m) } }.controlSize(.small)
                }
            case nil:
                EmptyView()
            }
        }
    }

    private func tag(_ text: String, _ color: Color) -> some View {
        Text(text).font(.caption).padding(.horizontal, 7).padding(.vertical, 2)
            .background(color.opacity(0.18), in: Capsule())
    }
}

struct LinkRow: View {
    @Environment(AppState.self) private var state
    let link: LinkItem
    var message: Message?

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: link.isUnusualScheme ? "arrow.up.forward.app" : "link")
                .foregroundStyle(.secondary).frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(link.title ?? link.url.host ?? link.url.absoluteString).lineLimit(1)
                // The real address is always visible, even when the link text says something else.
                Text(link.url.absoluteString).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            }
            Spacer()
            Button(L("Open", "Ouvrir")) { state.open(link.url, of: message) }
            Button { state.copy(link.url.absoluteString) } label: { Image(systemName: "doc.on.doc") }
                .help(L("Copy address", "Copier l'adresse"))
        }
        .padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}
