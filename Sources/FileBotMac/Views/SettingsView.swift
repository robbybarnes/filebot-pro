import MediaCore
import SwiftUI

struct SettingsView: View {
    @AppStorage("appearance") var appearance = "System"
    @AppStorage("recursive") var recursive = true
    @State private var provider = Provider.tmdb
    @State private var secret = ""
    @State private var status = ""

    var body: some View {
        Form {
            Section("General") {
                Picker("Appearance", selection: $appearance) {
                    ForEach(["System", "Light", "Dark"], id: \.self) { Text($0) }
                }.pickerStyle(.segmented)
                Toggle("Include subfolders", isOn: $recursive)
            }
            Section("Metadata") {
                Text(
                    "The local movie and anime catalogs work offline. TVmaze needs an internet connection and no key. Searches send titles to the selected service."
                )
                .foregroundStyle(.secondary)
                Picker("Service", selection: $provider) {
                    ForEach(Provider.allCases.filter(\.needsKey), id: \.self) { Text($0.rawValue) }
                }.onChange(of: provider) { _, _ in
                    secret = ""
                    status = ""
                }
                SecureField(provider == .tmdb ? "API key or read token" : "API key", text: $secret)
                if provider == .acoustID {
                    Text("Optional music matching uses fpcalc and sends a fingerprint and duration to AcoustID.").font(
                        .caption)
                }
                HStack {
                    Button("Remove Key", role: .destructive) { save("") }
                    Spacer()
                    Button("Save in Keychain") { save(secret) }.disabled(secret.trimmed.isEmpty)
                }
                if !status.isEmpty { Text(status).font(.caption) }
            }
            Section {
                Text(
                    "Data from Wikidata, AniDB, TVmaze and the providers you select. This product uses the TMDB API but is not endorsed or certified by TMDB."
                ).font(.caption)
                HStack {
                    Link("TVmaze", destination: URL(string: "https://www.tvmaze.com/")!)
                    Link("TMDB", destination: URL(string: "https://www.themoviedb.org/settings/api")!)
                    Button("Third-party notices") {
                        if let file = Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "md") {
                            NSWorkspace.shared.open(file)
                        }
                    }
                }
            }
        }.formStyle(.grouped).frame(width: 500, height: 520)
    }

    func save(_ value: String) {
        do {
            try Credentials.save(value, for: provider)
            secret = ""
            status = value.isEmpty ? "Key removed." : "Saved in Keychain. Run a search to verify access."
            Task { await Metadata.shared.clear() }
        } catch { status = error.localizedDescription }
    }
}
