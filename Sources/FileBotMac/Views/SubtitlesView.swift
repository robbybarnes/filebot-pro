import MediaCore
import SwiftUI

struct SubtitlesView: View {
    @Bindable var store: Workspace
    @State private var query = ""
    @State private var language = "en"
    @State private var matches = [Subtitle]()
    @State private var selected: Int?
    @State private var offset = 0.0
    @State private var format = "srt"

    private var video: URL? {
        let selected = store.focused.map(\.id).filter { Discovery.video.contains($0.pathExtension.lowercased()) }
        return selected.count == 1 ? selected.first : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("Movie or series title", text: $query).textFieldStyle(.roundedBorder).onSubmit(search)
                TextField("Language", text: $language).frame(width: 68).textFieldStyle(.roundedBorder)
                Button("Search OpenSubtitles", action: search).buttonStyle(.borderedProminent)
                    .disabled(query.trimmed.isEmpty || language.trimmed.isEmpty)
            }
            if let video {
                Label("Include video hash for " + video.lastPathComponent, systemImage: "film").lineLimit(1)
            }
            Table(matches, selection: $selected) {
                TableColumn("Subtitle", value: \.name)
                TableColumn("Language", value: \.language).width(86)
                TableColumn("Downloads") { result in Text(result.downloads.formatted()) }.width(90)
                TableColumn("SDH") { result in if result.hearingImpaired { Image(systemName: "checkmark") } }.width(42)
            }.overlay {
                if matches.isEmpty {
                    ContentUnavailableView(
                        "Find subtitles", systemImage: "captions.bubble",
                        description: Text(
                            "Add an OpenSubtitles API key in Settings to search and download. Local conversion works offline."
                        ))
                }
            }
            HStack {
                Spacer()
                Button("Download SRT…") {
                    guard let result = matches.first(where: { $0.id == selected }) else { return }
                    let name =
                        (video?.deletingPathExtension().lastPathComponent ?? "Subtitle") + "." + result.language
                        + ".srt"
                    guard let output = Panels.save(name) else { return }
                    store.run("Downloading…") {
                        try await Metadata.shared.download(result, to: output)
                        store.notice = "Saved \(output.lastPathComponent)"
                    }
                }.disabled(selected == nil)
            }
            Divider()
            Text("Convert a local subtitle").font(.headline)
            HStack {
                Picker("Output", selection: $format) {
                    Text("SRT").tag("srt")
                    Text("WebVTT").tag("vtt")
                }.frame(width: 168)
                TextField("Offset in seconds", value: $offset, format: .number).frame(width: 200)
                Spacer()
                Button("Choose SRT or VTT…", action: convert)
            }
        }.padding()
            .onAppear { if let video { query = Parser.parse(video).name } }
    }

    func search() {
        store.run("Finding subtitles…") {
            matches = []
            selected = nil
            matches = try await Metadata.shared.subtitles(query, language: language, video: video)
            store.notice = "\(matches.count) subtitles found"
        }
    }

    func convert() {
        guard let file = Panels.open("Choose a subtitle", folders: false, many: false).first,
            let output = Panels.save(file.deletingPathExtension().lastPathComponent + ".converted." + format)
        else { return }
        let shift = offset
        let vtt = format == "vtt"
        store.run("Converting subtitle…") {
            try await Task.detached {
                let source = try String(contentsOf: file, encoding: .utf8)
                let text = try SubtitleTools.convert(source, toVTT: vtt, shift: shift)
                try Data(text.utf8).write(to: output, options: .withoutOverwriting)
            }.value
            store.notice = "Saved \(output.lastPathComponent)"
        }
    }
}
