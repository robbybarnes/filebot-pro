import MediaCore
import SwiftUI

struct ToolsView: View {
    @Bindable var store: Workspace
    @State private var query = ""
    @State private var digest = Digest.sha256
    @State private var output = ""
    @State private var format = "{i}. {fn}"
    @State private var filter = "All"
    @State private var first = 1
    @State private var last = 20
    @State private var sequencePattern = "Sequence - {i.pad(2)}"
    @State private var partSize = 4700

    var files: [URL] {
        store.items.map(\.id).filter { url in
            let ext = url.pathExtension.lowercased()
            if !query.isEmpty && !url.lastPathComponent.localizedCaseInsensitiveContains(query) { return false }
            switch filter {
            case "Video": return Discovery.video.contains(ext)
            case "Audio": return Discovery.audio.contains(ext)
            case "Subtitles": return Discovery.subtitles.contains(ext)
            case "Archives": return Discovery.archives.contains(ext)
            default: return true
            }
        }
    }
    var scope: [URL] { files.filter { store.selected.isEmpty || store.selected.contains($0) } }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField("Filter filenames", text: $query).textFieldStyle(.roundedBorder)
                Picker("Kind", selection: $filter) {
                    ForEach(["All", "Video", "Audio", "Subtitles", "Archives"], id: \.self) { Text($0) }
                }.labelsHidden().frame(width: 120)
                Button("Select Shown") { store.selected = Set(files) }.disabled(files.isEmpty)
                Button("Rename Selection") {
                    for i in store.items.indices {
                        store.items[i].included = store.selected.contains(store.items[i].id)
                    }
                    store.refresh()
                    store.section = .rename
                }.disabled(store.selected.isEmpty)
            }.padding()
            Divider()
            if store.section == .list {
                HStack {
                    TextField("Numbered sequence", text: $sequencePattern)
                    TextField("From", value: $first, format: .number.grouping(.never)).frame(width: 116)
                    TextField("To", value: $last, format: .number.grouping(.never)).frame(width: 96)
                    Button("Sequence") {
                        do {
                            output = try LibraryTools.sequence(from: first, to: last, pattern: sequencePattern).joined(
                                separator: "\n")
                        } catch { store.error = error.localizedDescription }
                    }
                }.textFieldStyle(.roundedBorder).padding(.horizontal).padding(.bottom, 10)
            }
            if files.isEmpty && store.items.isEmpty && store.section != .list {
                AddPrompt(store: store)
            } else {
                VSplitView {
                    List(files, id: \.self, selection: $store.selected) { file in
                        Label(file.path, systemImage: "doc").lineLimit(1).truncationMode(.middle).help(file.path)
                    }.frame(minHeight: 120)
                    ScrollView {
                        Text(output.isEmpty ? "Select files above or run a tool on all visible files." : output)
                            .font(.body.monospaced()).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading).padding()
                    }.frame(minHeight: 110)
                }
            }
            Divider()
            HStack {
                switch store.section {
                case .checksums:
                    Picker("Algorithm", selection: $digest) {
                        ForEach(Digest.allCases, id: \.self) { Text($0.rawValue.uppercased()) }
                    }.labelsHidden().frame(width: 112)
                    Button("Compute", action: compute).disabled(scope.isEmpty)
                    Button("Save Manifest…", action: manifest).disabled(scope.isEmpty)
                    Button("Verify Manifest…", action: verify)
                case .list:
                    TextField("Format", text: $format).textFieldStyle(.roundedBorder)
                    Button("Generate", action: generate).disabled(scope.isEmpty)
                    Button("Use Format") {
                        let selected = Set(scope)
                        for i in store.items.indices { store.items[i].included = selected.contains(store.items[i].id) }
                        store.recipe.pattern = format
                        store.recipe.layout = .custom
                        store.refresh()
                        store.section = .rename
                    }.disabled(scope.isEmpty)
                    Button("Export…") {
                        if let url = Panels.save("File List.txt") {
                            do { try Data(output.utf8).write(to: url, options: .withoutOverwriting) } catch {
                                store.error = error.localizedDescription
                            }
                        }
                    }.disabled(output.isEmpty)
                default:
                    Button("Media Info", action: details).disabled(scope.isEmpty)
                    Button("Find Duplicates", action: duplicates).disabled(scope.isEmpty)
                    Button("Extract Archive…", action: extract).disabled(scope.count != 1)
                    TextField("MB", value: $partSize, format: .number.grouping(.never)).textFieldStyle(.roundedBorder)
                        .frame(width: 98)
                    Button("Plan Parts", action: partition).disabled(scope.isEmpty)
                }
                Spacer()
                Button("Copy Results") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(output, forType: .string)
                }.disabled(output.isEmpty)
            }.padding()
        }
        .onChange(of: store.section) { _, _ in output = "" }
    }

    func details() {
        let paths = scope
        store.run("Inspecting media…") {
            var rows = [String]()
            for url in paths {
                try Task.checkCancellation()
                rows.append(try await MediaTools.details(url))
            }
            output = rows.joined(separator: "\n\n")
        }
    }

    func partition() {
        let paths = scope
        let size = partSize
        store.run("Planning volumes…") {
            guard (1...100_000_000).contains(size) else { throw MediaError("Enter a valid size in MB.") }
            let parts = try await Task.detached {
                try LibraryTools.partitions(paths, capacity: Int64(size) * 1_000_000)
            }.value
            output = parts.enumerated().map { i, files in
                "Part \(i + 1)\n" + files.map(\.path).joined(separator: "\n")
            }.joined(separator: "\n\n")
        }
    }

    func duplicates() {
        let paths = scope
        store.run("Comparing file contents…") {
            let groups = try await Task.detached { try MediaTools.duplicates(paths) }.value
            output =
                groups.isEmpty
                ? "No duplicate files."
                : groups.map { $0.map(\.path).joined(separator: "\n") }.joined(separator: "\n\n")
        }
    }

    func extract() {
        guard let file = scope.first, let folder = Panels.open("Extract into", files: false, many: false).first else {
            return
        }
        store.run("Extracting…") {
            let result = try await Task.detached { try MediaTools.extract(file, into: folder) }.value
            output = "Extracted to \(result.path)"
        }
    }

    func generate() {
        let paths = scope
        let pattern = format
        store.run("Generating list…") {
            output = try await Task.detached {
                try paths.enumerated().map { i, url in
                    try Naming.relative(url, Parser.parse(url), layout: .custom, pattern: pattern, index: i + 1)
                }.joined(separator: "\n")
            }.value
        }
    }

    func compute() {
        let paths = scope
        let hash = digest
        store.run("Calculating checksums…") {
            output = try await Task.detached { try paths.map(hash.line).joined(separator: "\n") }.value
        }
    }

    func manifest() {
        let paths = scope
        let hash = digest
        guard let folder = paths.first?.deletingLastPathComponent(),
            paths.allSatisfy({ $0.deletingLastPathComponent() == folder })
        else {
            store.error = "Select files from one folder per manifest."
            return
        }
        let save = NSSavePanel()
        save.directoryURL = folder
        save.nameFieldStringValue = "Checksums." + hash.rawValue
        guard save.runModal() == .OK, let file = save.url else { return }
        guard file.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path else {
            store.error = "Save the manifest beside the selected files."
            return
        }
        store.run("Writing checksums…") {
            output = try await Task.detached {
                let lines = try paths.map(hash.line).joined(separator: "\n") + "\n"
                try Data(lines.utf8).write(to: file, options: .withoutOverwriting)
                return lines
            }.value
        }
    }

    func verify() {
        guard let file = Panels.open("Verify manifest", folders: false, many: false).first else { return }
        let hash = Digest(rawValue: file.pathExtension.lowercased()) ?? digest
        store.run("Verifying files…") {
            output = try await Task.detached { try hash.verify(file).joined(separator: "\n") }.value
        }
    }
}
