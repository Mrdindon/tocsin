import AppKit
import SwiftUI
import TocsinCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        let event = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        AppState.shared.start()
        // The system sometimes relaunches the app without its window (for instance after it was
        // quit while reduced to the menu bar). Opened by hand, Tocsin always shows its window;
        // opened at login, it starts reduced when that option is on.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            AppState.shared.settleAfterLaunch(atLogin: atLogin)
        }
    }

    // The app keeps receiving notifications with its window closed.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
struct TocsinApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var state = AppState.shared

    var body: some Scene {
        // Reading the language here re-evaluates menus when it changes; `.id` rebuilds each window.
        let language = state.settings.language
        Window("Tocsin", id: "main") {
            MainView()
                .environment(state)
                .frame(minWidth: 860, minHeight: 480)
                .id(language)
        }
        .defaultSize(width: 1180, height: 720)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Message") {
                Button(L("Mark as Read / Unread", "Marquer comme lu / non lu")) { state.toggleRead(ids: state.selection) }
                    .keyboardShortcut("u", modifiers: [.command, .shift])
                Button(L("Star / Unstar", "Suivre / ne plus suivre")) { state.toggleStar(ids: state.selection) }
                    .keyboardShortcut("l", modifiers: [.command, .shift])
                Button(L("Archive / Unarchive", "Archiver / désarchiver")) { state.toggleArchived(ids: state.selection) }
                    .keyboardShortcut("e", modifiers: .command)
                Button(L("Open Link", "Ouvrir le lien")) { state.openFirstLink(ids: state.selection) }
                    .keyboardShortcut("o", modifiers: .command)
                Divider()
                Button(L("Mark All as Read", "Tout marquer comme lu")) { state.markAllRead() }
                    .keyboardShortcut("k", modifiers: [.command, .shift])
                Button(L("Refresh", "Actualiser")) { state.refresh() }
                    .keyboardShortcut("r", modifiers: .command)
            }
            CommandGroup(after: .windowArrangement) {
                Button(L("Reduce to Menu Bar", "Réduire dans la barre des menus")) { state.reduceToMenuBar() }
                    .keyboardShortcut("m", modifiers: [.command, .shift])
            }
        }

        Settings {
            SettingsView().environment(state).id(language)
        }

        MenuBarExtra(isInserted: $state.settings.showMenuBarExtra) {
            MenuBarView().environment(state).id(language)
        } label: {
            MenuBarLabel().environment(state)
        }
        .menuBarExtraStyle(.window)
    }
}

// MARK: Shared pieces

extension Color {
    /// Color from an HTML `color` attribute: `#rgb`, `#rrggbb` or a common name.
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

/// Icon of the sending application, or a badge with its initial meanwhile.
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
                Text(L("No messages", "Aucun message")).foregroundStyle(.secondary).padding(12)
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
                Button(L("Open Tocsin", "Ouvrir Tocsin")) {
                    state.openMainWindow = { openWindow(id: "main") }
                    state.showMainWindow()
                }
                Button(L("Mark All Read", "Tout marquer lu")) { state.markAllRead() }.disabled(state.unreadTotal == 0)
                Spacer()
                SnoozeMenu()
                Button(L("Quit", "Quitter")) { NSApp.terminate(nil) }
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
            case .connected: return (.green, L("Connected", "Connecté"))
            case .connecting: return (.yellow, L("Connecting…", "Connexion…"))
            case .waiting(let why): return (.orange, L("Offline, retrying: \(why)", "Hors ligne, nouvel essai : \(why)"))
            case .stopped(let why): return (.red, why)
            case .offline: return (.gray, L("Not signed in", "Non connecté"))
            case .demo: return (.purple, L("Demo mode (no connection)", "Mode démo (aucune connexion)"))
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
                Text(L("Paused until \(until.formatted(date: .omitted, time: .shortened))", "En pause jusqu'à \(until.formatted(date: .omitted, time: .shortened))"))
                Button(L("Resume Alerts", "Réactiver les alertes")) { state.snooze(minutes: nil) }
                Divider()
            }
            Button(L("Pause for 30 Minutes", "Pause de 30 minutes")) { state.snooze(minutes: 30) }
            Button(L("Pause for 1 Hour", "Pause d'une heure")) { state.snooze(minutes: 60) }
            Button(L("Pause for 4 Hours", "Pause de 4 heures")) { state.snooze(minutes: 240) }
            Button(L("Until Tomorrow 8 AM", "Jusqu'à demain 8 h")) { state.snoozeUntilTomorrowMorning() }
        } label: {
            Label(L("Pause Alerts", "Pause des alertes"), systemImage: snoozed ? "bell.slash.fill" : "bell")
        }
        .help(snoozed ? L("Alerts paused", "Alertes en pause") : L("Pause alerts (emergencies still come through)", "Mettre les alertes en pause (les urgences passent quand même)"))
    }
}

/// Floating window for emergencies and persistent alerts.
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
                                Label(L("Emergency", "Urgence"), systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).font(.caption.bold())
                            }
                        }
                        Text(MessageText.plainText(m)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        HStack {
                            ForEach(MessageText.links(in: m).prefix(2)) { link in
                                Button(link.title ?? link.url.host ?? L("Open Link", "Ouvrir le lien")) { state.open(link.url, of: m) }
                            }
                            Spacer()
                            Button(m.needsAck ? L("Acknowledge", "Acquitter") : L("Close", "Fermer")) { state.dismissAlert(m) }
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
