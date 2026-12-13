import MediaCore
import SwiftUI

struct MatchEditor: View {
    let store: Workspace
    let item: BatchItem
    @State private var media: Media
    @State private var results = [Media]()
    @State private var note = ""
    @State private var searching = false
    @Environment(\.dismiss) private var dismiss

    init(store: Workspace, item: BatchItem) {
        self.store = store
        self.item = item
        _media = State(initialValue: item.media)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Edit Match").font(.title2.bold())
            Text(item.id.lastPathComponent).foregroundStyle(.secondary).lineLimit(1)
            Form {
                Picker("Type", selection: $media.kind) {
                    ForEach(Kind.allCases, id: \.self) { Text($0.rawValue) }
                }.pickerStyle(.segmented)
                TextField("Name", text: $media.name)
                if media.kind == .music {
                    TextField("Artist", text: $media.artist)
                    TextField("Album", text: $media.album)
                    TextField("Track", value: $media.track, format: .number.grouping(.never))
                }
                if media.kind == .episode || media.kind == .anime {
                    HStack {
                        TextField("Season", value: $media.season, format: .number.grouping(.never))
                        TextField("Episode", value: $media.episode, format: .number.grouping(.never))
                        TextField("Through", value: $media.lastEpisode, format: .number.grouping(.never))
                    }
                    TextField("Episode title", text: $media.title)
                }
                if let provider = store.recipe.provider(for: media) {
                    HStack {
                        TextField("Year", value: $media.year, format: .number.grouping(.never)).frame(width: 146)
                        Spacer()
                        Button("Search \(provider.rawValue)") { search(provider) }
                    }
                    HStack {
                        Picker("ID source", selection: $media.provider) {
                            Text("None").tag(Provider?.none)
                            ForEach(Provider.allCases.filter { $0 != .subtitles && $0 != .acoustID }, id: \.self) {
                                Text($0.rawValue).tag(Optional($0))
                            }
                        }
                        TextField("ID", text: $media.providerID)
                        Button("Look Up") { search(media.provider ?? provider, byID: true) }
                            .disabled(media.providerID.isEmpty || searching)
                            .help("Look up this ID using \((media.provider ?? provider).rawValue)")
                    }
                }
            }.textFieldStyle(.roundedBorder)
            if searching { ProgressView().controlSize(.small) }
            if !note.isEmpty { Text(note).foregroundStyle(.secondary) }
            if !results.isEmpty {
                List(results, id: \.self) { candidate in
                    Button(candidate.displayName + "   ·   " + candidate.providerID) {
                        searching = true
                        Task {
                            defer { searching = false }
                            do {
                                media = try await Metadata.shared.applying(
                                    candidate, to: media, order: store.recipe.order, language: store.recipe.language)
                                note = ""
                                results = []
                            } catch { note = error.localizedDescription }
                        }
                    }.buttonStyle(.link)
                }.frame(height: 152)
            }
            Divider()
            HStack {
                Button("Reset") {
                    media = Parser.parse(item.id)
                    results = []
                    note = ""
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Use Match") {
                    store.update(item.id, media)
                    dismiss()
                }
                .disabled(media.name.trimmed.isEmpty || searching).buttonStyle(.borderedProminent)
            }
        }.padding(24).frame(width: 550)
    }

    func search(_ provider: Provider, byID: Bool = false) {
        searching = true
        note = ""
        Task {
            defer { searching = false }
            do {
                if byID {
                    results = [
                        try await Metadata.shared.lookup(
                            id: media.providerID, provider: provider, kind: media.kind, language: store.recipe.language)
                    ]
                } else {
                    results = try await Metadata.shared.search(
                        media.name, provider: provider, kind: media.kind, year: media.year,
                        language: store.recipe.language)
                }
                if results.isEmpty { note = "No results. Try another title or remove the year." }
            } catch { note = error.localizedDescription }
        }
    }
}
