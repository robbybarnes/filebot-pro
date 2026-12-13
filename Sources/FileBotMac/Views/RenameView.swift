import MediaCore
import SwiftUI

struct RenameView: View {
    @Bindable var store: Workspace
    @State private var edit: BatchItem?
    @State private var review: ReviewBatch?
    @State private var save = false
    @State private var presetName = ""
    @Environment(\.colorScheme) private var colorScheme

    @ViewBuilder
    private func layoutLabel(_ title: String, _ layout: MediaCore.Layout?) -> some View {
        if let image = LayoutLogos.image(for: layout, appearance: colorScheme) {
            Label {
                Text(title)
            } icon: {
                Image(nsImage: image).renderingMode(.original)
            }.labelStyle(.titleAndIcon)
        } else {
            Text(title)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button {
                    store.organizeEpisodes()
                } label: {
                    layoutLabel("Organize Episodes for Plex", .plexID)
                }.buttonStyle(.borderedProminent)
                    .help("Match checked episodes, reuse your Plex series folders and prepare a Move for review.")
                Text("Match episodes and review before moving.").foregroundStyle(.secondary)
                Spacer()
            }.padding(.horizontal, 16).padding(.top, 14)
            HStack {
                Picker("Layout", selection: $store.recipe.layout) {
                    ForEach(Layout.allCases, id: \.self) { layoutLabel($0.rawValue, $0) }
                }.frame(width: 196)
                Menu("Presets") {
                    Button { store.organizeEpisodes() } label: {
                        layoutLabel("Organize Episodes for Plex", .plexID)
                    }
                    Divider()
                    ForEach(store.presets.keys.sorted(), id: \.self) { key in
                        Button {
                            if let value = store.presets[key] { store.recipe = value }
                        } label: {
                            layoutLabel(key, store.presets[key]?.layout)
                        }
                    }
                    Divider()
                    Button("Save Current Settings…") {
                        presetName = ""
                        save = true
                    }
                    if !store.presets.isEmpty {
                        Menu("Delete Preset") {
                            ForEach(store.presets.keys.sorted(), id: \.self) { key in
                                Button { store.savePreset(key, delete: true) } label: {
                                    layoutLabel(key, store.presets[key]?.layout)
                                }
                            }
                        }
                    }
                }.fixedSize()
                Spacer()
                Menu {
                    Picker("Movies", selection: $store.recipe.movieProvider) {
                        ForEach([Provider.catalog, .tmdb, .omdb], id: \.self) { Text($0.rawValue) }
                    }
                    Picker("Episodes", selection: $store.recipe.episodeProvider) {
                        ForEach([Provider.tvmaze, .tmdb, .tvdb], id: \.self) { Text($0.rawValue) }
                    }
                    Toggle(
                        "Identify music with AcoustID",
                        isOn: Binding(
                            get: { store.recipe.fingerprintMusic == true }, set: { store.recipe.fingerprintMusic = $0 }
                        ))
                    Picker("TV order", selection: $store.recipe.order) {
                        ForEach(EpisodeOrder.allCases, id: \.self) { Text($0.rawValue.capitalized) }
                    }.disabled(store.recipe.episodeProvider == .tvmaze)
                    Picker("TMDB language", selection: $store.recipe.language) {
                        ForEach(["en", "es", "de", "fr", "it", "ja", "ko", "pt", "zh"], id: \.self) { code in
                            Text(Locale.current.localizedString(forLanguageCode: code) ?? code).tag(code)
                        }
                    }
                } label: {
                    Text("\(store.recipe.movieProvider.rawValue) · \(store.recipe.episodeProvider.rawValue)")
                }.fixedSize()
                Button {
                    store.match()
                } label: {
                    Label(store.selected.isEmpty ? "Match All" : "Match Selected", systemImage: "magnifyingglass")
                }.disabled(store.items.isEmpty)
            }.padding(16)
            if store.recipe.layout == .custom {
                TextField("Relative path", text: $store.recipe.pattern).font(.body.monospaced()).textFieldStyle(
                    .roundedBorder
                )
                .padding(.horizontal)
                Text(Naming.tokens).font(.caption.monospaced()).foregroundStyle(.secondary)
                    .textSelection(.enabled).padding(.horizontal).padding(.vertical, 8)
            }
            Divider()
            if store.items.isEmpty { AddPrompt(store: store) } else { table }
            Divider()
            HStack {
                Image(systemName: "folder").foregroundStyle(.secondary)
                Button(
                    store.recipe.root?.path
                        ?? (store.recipe.layout == .flat || store.recipe.layout == .custom
                            ? "Alongside originals" : "Choose Destination…")
                ) {
                    if let folder = Panels.open("Choose the parent folder for the output", files: false, many: false)
                        .first
                    {
                        store.recipe.root = folder
                        if store.recipe.layout == .plexID || store.recipe.layout == .plex {
                            UserDefaults.standard.set(folder, forKey: "episodeRoot")
                        }
                    }
                }
                .buttonStyle(.link).lineLimit(1).truncationMode(.middle)
                .help("Choose the library root above Movies and TV Shows")
                if store.recipe.root != nil {
                    Button {
                        store.recipe.root = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                }
                Spacer()
                if !store.items.isEmpty {
                    Button("Edit Match…") { edit = store.selectedItems.first }.disabled(store.selected.count != 1)
                }
                Picker("Action", selection: $store.recipe.action) {
                    ForEach(FileAction.allCases, id: \.self) { Text($0.rawValue) }
                }.labelsHidden().frame(width: 143)
                Button("Review \(store.reviewCount)…") {
                    review = ReviewBatch(store.items, action: store.recipe.action)
                }
                .disabled(store.reviewCount == 0 || store.previewing).buttonStyle(.borderedProminent)
            }.padding(16)
        }
        .onChange(of: store.recipe.episodeProvider) { _, provider in
            if provider == .tvmaze { store.recipe.order = .official }
        }
        .sheet(item: $edit) { item in MatchEditor(store: store, item: item) }
        .alert("Save Preset", isPresented: $save) {
            TextField("Name", text: $presetName)
            Button("Cancel", role: .cancel) {}
            Button("Save") { store.savePreset(presetName) }.disabled(presetName.trimmed.isEmpty)
        }
        .sheet(item: $review) { batch in
            ReviewSheet(store: store, batch: batch)
        }
    }

    private var table: some View {
        Table(store.items, selection: $store.selected) {
            TableColumn("Use") { item in
                Toggle(
                    "Include",
                    isOn: Binding(
                        get: { item.included },
                        set: { value in
                            if let index = store.items.firstIndex(where: { $0.id == item.id }) {
                                store.items[index].included = value
                                store.refresh()
                            }
                        })
                ).labelsHidden()
            }.width(36)
            TableColumn("Original files") { item in
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.id.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    Text(item.media.kind.rawValue + " · " + (item.media.provider?.rawValue ?? "Filename"))
                        .font(.caption).foregroundStyle(.secondary)
                }.help(item.id.path).padding(.vertical, 5)
            }
            TableColumn("Proposed names") { item in
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.destination).lineLimit(2).truncationMode(.middle).help(item.destination)
                    if item.plan?.requiresOverwrite == true {
                        Label("Already exists · choose Skip or Overwrite in Review", systemImage: "doc.on.doc")
                            .foregroundStyle(.orange).font(.caption)
                    } else if let message = item.problem {
                        Label(message, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                            .lineLimit(1).help(message)
                    } else {
                        Text(item.included ? "Ready" : "Excluded").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .contextMenu(forSelectionType: URL.self) { urls in
            Button("Edit Match…") { edit = store.items.first { urls.contains($0.id) } }.disabled(urls.count != 1)
            Button("Move Up in Queue") {
                store.selected = urls
                store.shiftSelection(up: true)
            }
            Button("Move Down in Queue") {
                store.selected = urls
                store.shiftSelection(up: false)
            }
            Button("Choose Episodes…") {
                store.selected = urls
                store.section = .episodes
            }
            Divider()
            Button("Export NFO…") { export(urls, poster: false) }.disabled(urls.count != 1)
            Button("Download Poster…") { export(urls, poster: true) }.disabled(urls.count != 1)
            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting(Array(urls)) }
            Button("Remove from Queue") {
                store.selected = urls
                store.removeSelected()
            }
        } primaryAction: { urls in
            edit = store.items.first { urls.contains($0.id) }
        }
    }

    private func export(_ urls: Set<URL>, poster: Bool) {
        guard let file = store.items.first(where: { urls.contains($0.id) }),
            let url = Panels.save(poster ? "poster.jpg" : file.id.deletingPathExtension().lastPathComponent + ".nfo")
        else { return }
        store.run(poster ? "Downloading poster…" : "Exporting NFO…") {
            let data: Data
            if poster {
                data = try await Metadata.shared.poster(for: file.media)
            } else {
                data = try LibraryTools.nfo(file.media)
            }
            try data.write(to: url, options: .withoutOverwriting)
            store.notice = "Saved \(url.lastPathComponent)"
        }
    }
}

@MainActor
private enum LayoutLogos {
    static let plexLight = load("plex-light")
    static let plexDark = load("plex")
    static let jellyfin = load("jellyfin")
    static let kodi = load("kodi")
    static let emby = load("emby")

    static func image(for layout: MediaCore.Layout?, appearance: ColorScheme) -> NSImage? {
        switch layout {
        case .plex, .plexID: appearance == .dark ? plexDark : plexLight
        case .jellyfin: jellyfin
        case .kodi: kodi
        case .emby: emby
        default: nil
        }
    }

    private static func load(_ name: String) -> NSImage? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "svg", subdirectory: "Logos"),
              let image = NSImage(contentsOf: url) else { return nil }
        // AppKit uses the image's intrinsic size in native menus.
        image.size = NSSize(width: 16, height: 16)
        image.isTemplate = false
        return image
    }
}
