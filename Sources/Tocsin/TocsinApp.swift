import AppKit
import SwiftUI
import TocsinCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppState.shared.start()
    }

    // L'application continue de recevoir les notifications, fenêtre fermée.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
struct TocsinApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var state = AppState.shared

    var body: some Scene {
        Window("Tocsin", id: "main") {
            MainView()
                .environment(state)
                .frame(minWidth: 860, minHeight: 480)
        }
        .defaultSize(width: 1180, height: 720)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Message") {
                Button("Marquer comme lu / non lu") { state.toggleRead(ids: state.selection) }
                    .keyboardShortcut("u", modifiers: [.command, .shift])
                Button("Suivre / ne plus suivre") { state.toggleStar(ids: state.selection) }
                    .keyboardShortcut("l", modifiers: [.command, .shift])
                Button("Archiver / désarchiver") { state.toggleArchived(ids: state.selection) }
                    .keyboardShortcut("e", modifiers: .command)
                Button("Ouvrir le lien") { state.openFirstLink(ids: state.selection) }
                    .keyboardShortcut("o", modifiers: .command)
                Divider()
                Button("Tout marquer comme lu") { state.markAllRead() }
                    .keyboardShortcut("k", modifiers: [.command, .shift])
                Button("Actualiser") { state.refresh() }
                    .keyboardShortcut("r", modifiers: .command)
            }
        }

        Settings {
            SettingsView().environment(state)
        }

        MenuBarExtra(isInserted: $state.settings.showMenuBarExtra) {
            MenuBarView().environment(state)
        } label: {
            MenuBarLabel().environment(state)
        }
        .menuBarExtraStyle(.window)
    }
}

// MARK: Éléments partagés

extension Color {
    /// Couleur d'un attribut HTML `color` : `#rgb`, `#rrggbb` ou un nom courant.
    init?(html value: String) {
        let named: [String: String] = [
            "red": "#ff3b30", "green": "#28a745", "blue": "#007aff", "orange": "#ff9500", "yellow": "#e6b800",
            "purple": "#af52de", "gray": "#8e8e93", "grey": "#8e8e93", "black": "#000000", "white": "#ffffff",
        ]
        var hex = (named[value.lowercased()] ?? value).trimmingCharacters(in: .whitespaces)
        guard hex.hasPrefix("#") else { return nil }
        hex.removeFirst()
        if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
        guard hex.count == 6, let v = UInt32(hex, radix: 16) else { return nil }
        self.init(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}

func priorityColor(_ p: Int) -> Color? {
    switch p {
    case 2...: return .red
    case 1: return .orange
    default: return nil
    }
}

/// Icône de l'application émettrice, ou une pastille à son initiale en attendant.
struct AppIconView: View {
    @Environment(AppState.self) private var state
    let icon: String
    let name: String
    var size: CGFloat = 30

    private static let palette: [Color] = [.blue, .teal, .indigo, .purple, .pink, .orange, .green, .brown]

    private var tint: Color {
        var seed = 0
        for scalar in name.unicodeScalars { seed = (seed &* 31 &+ Int(scalar.value)) & 0xffff }
        return Self.palette[seed % Self.palette.count]
    }

    @ViewBuilder private var content: some View {
        if let image = state.icons.image(icon) {
            Image(nsImage: image).resizable().interpolation(.high)
        } else {
            ZStack {
                Rectangle().fill(tint.gradient)
                Text(String(name.prefix(1)).uppercased())
                    .font(.system(size: size * 0.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            }
        }
    }

    var body: some View {
        content
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.23, style: .continuous))
    }
}

struct MenuBarLabel: View {
    @Environment(AppState.self) private var state
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: state.settings.isSnoozed(at: Date()) ? "bell.slash" : (state.unreadTotal > 0 ? "bell.badge" : "bell"))
            if state.unreadTotal > 0 { Text("\(state.unreadTotal)") }
        }
        .onAppear { state.openMainWindow = { openWindow(id: "main") } }
    }
}

struct MenuBarView: View {
    @Environment(AppState.self) private var state
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Tocsin").font(.headline)
                Spacer()
                ConnectionBadge()
            }
            .padding(12)
            Divider()
            if state.recent.isEmpty {
                Text("Aucun message").foregroundStyle(.secondary).padding(12)
            } else {
                ForEach(state.recent) { m in
                    Button {
                        state.openMainWindow = { openWindow(id: "main") }
                        state.reveal(m.id)
                    } label: {
                        HStack(alignment: .top, spacing: 8) {
                            AppIconView(icon: m.icon, name: m.app, size: 22)
                            VStack(alignment: .leading, spacing: 1) {
                                HStack {
                                    Text(m.displayTitle).fontWeight(m.read ? .regular : .semibold).lineLimit(1)
                                    Spacer()
                                    Text(m.when, style: .relative).font(.caption2).foregroundStyle(.secondary)
                                }
                                Text(MessageText.plainText(m)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                }
            }
            Divider().padding(.top, 4)
            HStack {
                Button("Ouvrir Tocsin") {
                    state.openMainWindow = { openWindow(id: "main") }
                    state.showMainWindow()
                }
                Button("Tout marquer lu") { state.markAllRead() }.disabled(state.unreadTotal == 0)
                Spacer()
                SnoozeMenu()
                Button("Quitter") { NSApp.terminate(nil) }
            }
            .padding(12)
        }
        .frame(width: 400)
    }
}

struct ConnectionBadge: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let (color, text): (Color, String) = {
            switch state.connection {
            case .connected: return (.green, "Connecté")
            case .connecting: return (.yellow, "Connexion…")
            case .waiting(let why): return (.orange, "Hors ligne, nouvel essai : \(why)")
            case .stopped(let why): return (.red, why)
            case .offline: return (.gray, "Non connecté")
            case .demo: return (.purple, "Mode démo (aucune connexion)")
            }
        }()
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .help(text)
    }
}

struct SnoozeMenu: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let snoozed = state.settings.isSnoozed(at: Date())
        Menu {
            if snoozed, let until = state.settings.snoozeUntil {
                Text("En pause jusqu'à \(until.formatted(date: .omitted, time: .shortened))")
                Button("Réactiver les alertes") { state.snooze(minutes: nil) }
                Divider()
            }
            Button("Pause de 30 minutes") { state.snooze(minutes: 30) }
            Button("Pause d'une heure") { state.snooze(minutes: 60) }
            Button("Pause de 4 heures") { state.snooze(minutes: 240) }
            Button("Jusqu'à demain 8 h") { state.snoozeUntilTomorrowMorning() }
        } label: {
            Label("Pause des alertes", systemImage: snoozed ? "bell.slash.fill" : "bell")
        }
        .help(snoozed ? "Alertes en pause" : "Mettre les alertes en pause (les urgences passent quand même)")
    }
}

/// Fenêtre flottante des urgences et des alertes persistantes.
struct AlertPanelView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(state.pendingAlerts) { m in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            AppIconView(icon: m.icon, name: m.app, size: 34)
                            VStack(alignment: .leading) {
                                Text(m.displayTitle).font(.headline)
                                Text("\(m.app) · \(m.when.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if m.needsAck {
                                Label("Urgence", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).font(.caption.bold())
                            }
                        }
                        Text(MessageText.plainText(m)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        HStack {
                            ForEach(MessageText.links(in: m).prefix(2)) { link in
                                Button(link.title ?? link.url.host ?? "Ouvrir le lien") { state.open(link.url) }
                            }
                            Spacer()
                            Button(m.needsAck ? "Acquitter" : "Fermer") { state.dismissAlert(m) }
                                .keyboardShortcut(.defaultAction)
                                .buttonStyle(.borderedProminent)
                                .tint(m.needsAck ? .red : .accentColor)
                        }
                    }
                    .padding(12)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
                }
            }
            .padding(14)
        }
        .frame(minWidth: 460, minHeight: 200, maxHeight: 520)
    }
}
