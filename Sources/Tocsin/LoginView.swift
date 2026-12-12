import SwiftUI
import TocsinCore

struct LoginView: View {
    @Environment(AppState.self) private var state
    @State private var email = ""
    @State private var password = ""
    @State private var twofa = ""
    @State private var needsTwoFactor = false
    @State private var deviceName = LoginView.defaultDeviceName
    @State private var busy = false
    @State private var error: String?

    static var defaultDeviceName: String {
        let host = (Host.current().localizedName ?? "mac").lowercased()
        let cleaned = String(host.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
        return String(("tocsin-" + cleaned).prefix(25))
    }

    private var deviceNameIsValid: Bool {
        !deviceName.isEmpty && deviceName.count <= 25
            && deviceName.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Sign In to Pushover", "Connexion à Pushover")).font(.title2.weight(.semibold))
            Text(L("Tocsin is an unofficial client: it is not released or supported by Pushover. It registers on your account as a desktop device, which requires a Pushover for Desktop license (30-day trial, then purchase on pushover.net).", "Tocsin est un client non officiel : il n'est ni publié ni pris en charge par Pushover. Il s'inscrit à votre compte comme un appareil de bureau, ce qui demande une licence Pushover pour ordinateur (essai de 30 jours, puis achat sur pushover.net)."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            Form {
                TextField(L("Email", "Courriel"), text: $email).textContentType(.username)
                SecureField(L("Password", "Mot de passe"), text: $password).textContentType(.password)
                if needsTwoFactor {
                    TextField(L("Two-factor code", "Code de validation en deux étapes"), text: $twofa)
                }
                TextField(L("Device name", "Nom de l'appareil"), text: $deviceName)
                if !deviceNameIsValid {
                    Text(L("25 characters at most: unaccented letters, digits, hyphen and underscore.", "25 caractères au plus : lettres sans accent, chiffres, tiret et soulignement."))
                        .font(.caption).foregroundStyle(.red)
                }
            }
            .formStyle(.columns)
            .onSubmit { submit() }

            Text(L("The password is used once, sent directly to api.pushover.net. Only the session token is kept, in this Mac's Keychain.", "Le mot de passe sert une seule fois, envoyé directement à api.pushover.net. Seul le jeton de session est conservé, dans le Trousseau de ce Mac."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            if let error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red).font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Link(L("Create an account or buy a license", "Créer un compte ou acheter une licence"), destination: URL(string: "https://pushover.net/")!)
                    .font(.callout)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button(L("Quit", "Quitter")) { NSApp.terminate(nil) }
                Button(L("Sign In", "Se connecter")) { submit() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(busy || email.isEmpty || password.isEmpty || !deviceNameIsValid || (needsTwoFactor && twofa.isEmpty))
            }
        }
        .padding(22)
        .frame(width: 500)
        .interactiveDismissDisabled()
    }

    private func submit() {
        guard !busy, !email.isEmpty, !password.isEmpty, deviceNameIsValid else { return }
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                let login = try await state.api.login(email: email, password: password, twofa: needsTwoFactor ? twofa : nil)
                let device: String
                do {
                    device = try await state.api.registerDevice(secret: login.secret, name: deviceName)
                } catch {
                    self.error = L("Signed in, but the device “\(deviceName)” could not be registered: \(error.localizedDescription). If that name is already taken, choose another.", "Connexion réussie, mais l'appareil « \(deviceName) » n'a pas pu être inscrit : \(error.localizedDescription). Si ce nom est déjà pris, choisissez-en un autre.")
                    return
                }
                password = ""
                twofa = ""
                state.completeLogin(PushoverSession(userKey: login.userKey, secret: login.secret,
                                                    deviceID: device, deviceName: deviceName))
            } catch PushoverError.twoFactorRequired {
                needsTwoFactor = true
                error = twofa.isEmpty ? L("This account requires a two-factor code.", "Ce compte demande un code de validation en deux étapes.") : L("Two-factor code rejected.", "Code de validation refusé.")
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
