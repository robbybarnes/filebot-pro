import MediaCore
import SwiftUI

struct ContentView: View {
    @Bindable var store: Workspace
    @State private var targeted = false

    var body: some View {
        NavigationSplitView {
            List(selection: $store.section) {
                Section("Organize") {
                    ForEach([SectionID.rename, .episodes, .subtitles]) { page in
                        Label(page.rawValue, systemImage: page.icon).tag(page)
                    }
                }
                Section("Tools") {
                    ForEach([SectionID.filter, .list, .checksums, .history]) { page in
                        Label(page.rawValue, systemImage: page.icon).tag(page)
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 156, ideal: 186, max: 240)
            .safeAreaInset(edge: .bottom) {
                SettingsLink { Label("Settings", systemImage: "gearshape") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding()
            }
        } detail: {
            VStack(spacing: 0) {
                Group {
                    switch store.section ?? .rename {
                    case .rename: RenameView(store: store)
                    case .episodes: EpisodesView(store: store)
                    case .subtitles: SubtitlesView(store: store)
                    case .history: HistoryView(store: store)
                    case .filter, .list, .checksums: ToolsView(store: store)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .disabled(store.busy)
                Divider()
                HStack(spacing: 10) {
                    if store.busy || store.previewing { ProgressView().controlSize(.small) }
                    Text(store.busy ? store.progress : store.previewing ? "Checking destinations…" : store.notice)
                        .lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if store.busy {
                        Button("Stop after current file") { store.active?.cancel() }
                    } else {
                        if !store.lastOutputs.isEmpty {
                            Button("Show in Finder") {
                                NSWorkspace.shared.activateFileViewerSelecting(store.lastOutputs)
                            }
                            .buttonStyle(.link).help(store.lastOutputs.map(\.path).joined(separator: "\n"))
                        }
                        Text("\(store.items.count) in queue").monospacedDigit()
                    }
                }
                .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 16).frame(height: 36)
            }
            .navigationTitle((store.section ?? .rename).rawValue)
            .toolbar {
                ToolbarItemGroup {
                    Button {
                        store.add(Panels.open("Add files or folders"))
                    } label: {
                        Label("Add Files", systemImage: "plus")
                    }.disabled(store.busy).help("Add files or folders (⌘O)")
                    Button {
                        store.removeSelected()
                    } label: {
                        Label("Remove", systemImage: "minus")
                    }
                    .disabled(store.selected.isEmpty || store.busy).help("Remove from queue")
                    Button {
                        store.items = []
                        store.selected = []
                        store.refresh()
                        store.notice = ""
                    } label: {
                        Label("Clear Queue", systemImage: "clear")
                    }.disabled(store.items.isEmpty || store.busy).help("Clear the queue and keep the files")
                }
            }
            .toolbarRole(.automatic)
            .dropDestination(for: URL.self) { urls, _ in
                let files = urls.filter(\.isFileURL)
                guard !files.isEmpty else { return false }
                if store.section == .history || store.section == .episodes { store.section = .rename }
                store.add(files)
                return true
            } isTargeted: {
                targeted = $0
            }
            .overlay {
                if targeted {
                    RoundedRectangle(cornerRadius: 14).strokeBorder(
                        Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8, 5])
                    ).padding(8)
                }
            }
        }
        .alert(
            "FileBot Native", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })
        ) {
            Button("OK") { store.error = nil }
        } message: {
            Text(store.error ?? "")
        }
    }
}

struct AddPrompt: View {
    var store: Workspace
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "folder.badge.plus").font(.system(size: 54, weight: .light))
                .symbolRenderingMode(.hierarchical).foregroundStyle(.orange)
            Text("Drop files or folders here").font(.title2.bold())
            Text("Review every name and destination before writing files.")
                .foregroundStyle(.secondary)
            Button("Choose Files or Folders…") { store.add(Panels.open("Add files or folders")) }
                .controlSize(.large).buttonStyle(.borderedProminent).padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
