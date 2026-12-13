import MediaCore
import SwiftUI

struct EpisodesView: View {
    @Bindable var store: Workspace
    @State private var query = ""
    @State private var matches = [Media]()
    @State private var episodes = [Media]()
    @State private var season = ""
    @State private var chosen: Media?
    @State private var selected = Set<Media>()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField("Series name", text: $query).textFieldStyle(.roundedBorder).onSubmit(search)
                Picker("Source", selection: $store.recipe.episodeProvider) {
                    ForEach([Provider.tvmaze, .tmdb, .tvdb], id: \.self) { Text($0.rawValue) }
                }.labelsHidden().frame(width: 130)
                if store.recipe.episodeProvider != .tvmaze {
                    Picker("Order", selection: $store.recipe.order) {
                        ForEach(EpisodeOrder.allCases, id: \.self) { Text($0.rawValue.capitalized) }
                    }.labelsHidden().frame(width: 100)
                }
                TextField("All seasons", text: $season).textFieldStyle(.roundedBorder).frame(width: 96)
                Button("Search", action: search).disabled(query.trimmed.isEmpty).buttonStyle(.borderedProminent)
            }.padding()
            Divider()
            HSplitView {
                List(matches, id: \.self, selection: $chosen) { show in
                    Text(show.displayName).tag(show)
                }.frame(minWidth: 180, idealWidth: 245)
                VStack(spacing: 0) {
                    List(episodes, id: \.self, selection: $selected) { episode in
                        HStack {
                            Text(episode.code).monospacedDigit().foregroundStyle(.secondary)
                            Text(episode.title)
                        }.tag(episode)
                    }.overlay {
                        if episodes.isEmpty {
                            ContentUnavailableView(
                                "Episode guide", systemImage: "tv",
                                description: Text("Search for a series, then select it to load episodes."))
                        }
                    }
                    Divider()
                    HStack {
                        Button("Copy List") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(
                                episodes.map(\.displayName).joined(separator: "\n"), forType: .string)
                        }.disabled(episodes.isEmpty)
                        Spacer()
                        Text("\(selected.count) episodes · \(store.selected.count) files").foregroundStyle(.secondary)
                        Button("Assign in Order") {
                            store.assign(episodes.filter { selected.contains($0) })
                        }.disabled(selected.isEmpty || store.selected.count != selected.count)
                            .help(
                                "Select files in Rename, then the same number of episodes here. Review the matches in Rename."
                            )
                    }.padding()
                }.frame(minWidth: 350)
            }
        }
        .onChange(of: chosen) { _, value in if let value { load(value) } }
        .onChange(of: store.recipe.episodeProvider) { _, provider in
            chosen = nil
            selected = []
            matches = []
            episodes = []
            if provider == .tvmaze { store.recipe.order = .official }
        }
        .onChange(of: store.recipe.order) { _, _ in if let chosen { load(chosen) } }
        .onChange(of: season) { _, _ in
            chosen = nil
            selected = []
            episodes = []
        }
    }

    func search() {
        guard !query.trimmed.isEmpty else { return }
        store.run("Finding series…") {
            chosen = nil
            selected = []
            matches = []
            episodes = []
            matches = try await Metadata.shared.search(
                query, provider: store.recipe.episodeProvider, language: store.recipe.language)
            store.notice = "\(matches.count) series found"
        }
    }

    func load(_ show: Media) {
        store.run("Loading episodes…") {
            selected = []
            episodes = []
            guard season.isEmpty || Int(season) != nil else {
                throw MediaError("Enter a season number or leave it blank.")
            }
            episodes = try await Metadata.shared.episodes(
                show, season: Int(season), order: store.recipe.order, language: store.recipe.language)
            store.notice = "\(episodes.count) numbered episodes"
        }
    }
}
