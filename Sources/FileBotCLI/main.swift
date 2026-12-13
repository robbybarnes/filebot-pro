import Foundation
import MediaCore

private let help = """
    filebot-native [rename] FILE... [--output DIR] [--layout plex|id|flat|kodi|emby|jellyfin|original]
                   [--format TEMPLATE] [--action test|copy|clone|move|hardlink|symlink|duplicate|keeplink]
                   [--match | --db file|local|TVmaze|TheMovieDB|TheMovieDB::TV|TheTVDB|OMDb|AniDB|AcoustID]
                   [--q TITLE] [--order official|dvd|absolute|digital|story|production] [--language CODE] [--apply]
    filebot-native episodes (--q TITLE | --id SERIES_ID) [--db TVmaze] [--season N]
    filebot-native watch INBOX --output DIR [--interval SECONDS] [--match] [--apply]
    filebot-native info|duplicates FILE...
    filebot-native checksum FILE... [--hash sha256|sha384|sha512|sha3|md5|sha1|sfv]
    filebot-native verify MANIFEST
    filebot-native history
    filebot-native undo --id RECEIPT_UUID [--apply]

    Folders are recursive by default. Preview is the default and never writes media.
    --apply is required for writes. No overwrites. Use an existing destination root.
    Watch includes existing files and waits for two unchanged scans. Copy only.
    Use a completed-downloads folder. Stop with Control-C. Restart to retry skipped files.
    """

struct Command {
    var mode = "rename"
    var files = [URL]()
    var recipe = Recipe()
    var apply = false
    var match = false
    var test = false
    var query = ""
    var id = ""
    var season: Int?
    var hash = Digest.sha256
    var force: Kind?
    var recursive = true
    var interval = 30

    init(_ arguments: [String]) throws {
        var args = arguments[...]
        let modes = [
            "-rename": "rename", "rename": "rename", "watch": "watch", "episodes": "episodes", "-list": "episodes",
            "info": "info", "-mediainfo": "info", "checksum": "checksum", "verify": "verify",
            "duplicates": "duplicates",
            "history": "history", "undo": "undo", "-revert": "undo", "--help": "help", "-help": "help",
        ]
        if let first = args.first, let command = modes[first] {
            mode = command
            args = args.dropFirst()
        }
        if arguments.isEmpty { mode = "help" }
        var positional = false
        while let arg = args.popFirst() {
            func value() throws -> String {
                guard let next = args.popFirst(), !next.isEmpty else { throw MediaError("Missing value for \(arg)") }
                return next
            }
            if positional {
                files.append(URL(fileURLWithPath: arg))
                continue
            }
            switch arg {
            case "--": positional = true
            case "--output": recipe.root = URL(fileURLWithPath: try value(), isDirectory: true)
            case "--apply": apply = true
            case "--match": match = true
            case "--q": query = try value()
            case "--id": id = try value()
            case "--language", "--lang": recipe.language = try value()
            case "--season":
                guard let n = Int(try value()), n >= 0 else { throw MediaError("Invalid season.") }
                season = n
            case "--interval":
                guard mode == "watch", let n = Int(try value()), (2...86400).contains(n) else {
                    throw MediaError("Choose a watch interval of 2 to 86400 seconds.")
                }
                interval = n
            case "--order":
                guard let order = EpisodeOrder(rawValue: try value().lowercased()) else {
                    throw MediaError("Invalid episode order.")
                }
                recipe.order = order
            case "--hash":
                guard let digest = Digest(rawValue: try value().lowercased()) else {
                    throw MediaError("Unknown algorithm.")
                }
                hash = digest
            case "-r": recursive = true
            case "--no-recursion": recursive = false
            case "--format":
                recipe.pattern = try value()
                recipe.layout = .custom
            case "--layout":
                let layouts: [String: Layout] = [
                    "id": .plexID, "plex": .plex, "flat": .flat, "original": .original, "kodi": .kodi, "emby": .emby,
                    "jellyfin": .jellyfin,
                ]
                guard let layout = layouts[try value().lowercased()] else { throw MediaError("Unknown layout.") }
                recipe.layout = layout
            case "--action":
                let name = try value().lowercased()
                if name == "test" {
                    test = true
                    continue
                }
                let actions: [String: FileAction] = [
                    "move": .move, "copy": .copy, "hardlink": .hardlink, "symlink": .symlink,
                    "clone": .clone, "duplicate": .duplicate, "keeplink": .keeplink,
                ]
                guard let action = actions[name] else { throw MediaError("Unknown action.") }
                recipe.action = action
            case "--db":
                match = true
                switch try value().lowercased() {
                case "file": match = false
                case "local": force = .movie
                case "themoviedb", "tmdb":
                    if mode == "episodes" {
                        recipe.episodeProvider = .tmdb
                    } else {
                        recipe.movieProvider = .tmdb
                        force = .movie
                    }
                case "omdb":
                    recipe.movieProvider = .omdb
                    force = .movie
                case "themoviedb::tv":
                    recipe.episodeProvider = .tmdb
                    force = .episode
                case "tvmaze":
                    recipe.episodeProvider = .tvmaze
                    force = .episode
                case "thetvdb":
                    recipe.episodeProvider = .tvdb
                    force = .episode
                case "anidb": force = .anime
                case "acoustid":
                    force = .music
                    recipe.fingerprintMusic = true
                default: throw MediaError("Unknown database.")
                }
            default:
                if arg.hasPrefix("-") { throw MediaError("Unknown option \(arg). See --help.") }
                files.append(URL(fileURLWithPath: arg))
            }
        }
        if apply && test { throw MediaError("Cannot combine --apply and --action test.") }
        if !id.isEmpty && !["episodes", "undo", "rename"].contains(mode) {
            throw MediaError("Unsupported --id for \(mode).")
        }
        if mode == "rename", !id.isEmpty {
            guard let force, force != .music, match else { throw MediaError("Choose a movie or series --db for --id.") }
        }
    }

    func execute() async throws {
        let journal = Journal()
        switch mode {
        case "help":
            print(help)
            return
        case "watch":
            guard files.count == 1, let source = files.first, let output = recipe.root, recipe.action == .copy else {
                throw MediaError("Watch accepts one folder, --output and only the Copy action.")
            }
            var watcher = try WatchFolder(source: source, output: output)
            print("Watching \(source.path) every \(interval)s · \(apply ? "Copy" : "Preview only")")
            while true {
                let ready = try watcher.poll(recursive: recursive)
                if !ready.isEmpty {
                    let rows = try await preview(ready)
                    if apply {
                        for plan in rows.compactMap(\.plan) {
                            try watcher.validate(plan)
                            let receipt = try journal.apply(plan, operation: .copy)
                            print("[Copy] \(receipt.destination.path)  \(receipt.id)")
                        }
                    }
                }
                try await Task.sleep(for: .seconds(interval))
            }
        case "history":
            for r in try journal.entries() {
                let state = r.undone ? "undone" : r.complete ? "complete" : "inspect"
                print("\(r.id)  \(state)  \(r.operation.rawValue)  \(r.source.path) → \(r.destination.path)")
            }
            return
        case "undo":
            guard let uuid = UUID(uuidString: id), let record = try journal.entries().first(where: { $0.id == uuid })
            else {
                throw MediaError("Specify an existing receipt UUID with --id.")
            }
            print(
                "\(apply ? "Undo" : "Preview undo") \(record.operation.rawValue)  \(record.destination.path) → \(record.source.path)"
            )
            if apply { try journal.undo(record) }
            return
        case "episodes":
            let service = Metadata.shared
            let shows: [Media]
            if id.isEmpty {
                shows = try await service.search(query, provider: recipe.episodeProvider, language: recipe.language)
            } else {
                shows = [
                    try await service.lookup(
                        id: id, provider: recipe.episodeProvider, kind: .episode, language: recipe.language)
                ]
            }
            let exact = shows.filter { id.isEmpty ? $0.name.lookupKey == query.lookupKey : $0.providerID == id }
            guard exact.count == 1, let show = exact.first else {
                for show in shows { print("\(show.providerID)  \(show.displayName)") }
                throw MediaError("Select a single result with --id.")
            }
            let entries = try await service.episodes(
                show, season: season, order: recipe.order, language: recipe.language)
            for entry in entries { print(entry.displayName) }
            guard !entries.isEmpty else { throw MediaError("No numbered episodes.") }
            return
        default: break
        }
        let urls = try Discovery.scan(files, recursive: recursive, all: mode != "rename")
        guard !urls.isEmpty else { throw MediaError("No input files.") }
        switch mode {
        case "info":
            for file in urls { print(try await MediaTools.details(file)) }
        case "checksum":
            for file in urls { print(try hash.line(file)) }
        case "verify":
            for file in urls {
                let lines = try (Digest(rawValue: file.pathExtension) ?? hash).verify(file)
                for line in lines { print(line) }
                if lines.contains(where: { $0.hasPrefix("MISMATCH") }) { throw MediaError("Checksum mismatch.") }
            }
        case "duplicates":
            for group in try MediaTools.duplicates(urls) { print(group.map(\.path).joined(separator: "\n") + "\n") }
        default:
            let rows = try await preview(urls)
            guard rows.allSatisfy(\.ready) else { throw MediaError("Resolve all skipped rows. No files changed.") }
            if apply {
                for plan in rows.compactMap(\.plan) { try plan.validate() }
                for plan in rows.compactMap(\.plan) {
                    let record = try journal.apply(plan, operation: recipe.action)
                    print("[\(record.operation.rawValue)] \(record.destination.path)  \(record.id)")
                }
            }
        }
    }

    private func preview(_ urls: [URL]) async throws -> [BatchItem] {
        var items = urls.map(BatchItem.init)
        let companions = BatchItem.companions(items)
        for i in items.indices where companions[items[i].id] == nil {
            var row = items[i]
            if let force { row.media.kind = force }
            if !query.isEmpty { row.media.name = query }
            if !id.isEmpty {
                row.media.providerID = id
                row.media.provider = recipe.provider(for: row.media)
            }
            if match { row = await recipe.match(row) }
            items[i] = row
        }
        let rows = try await recipe.preview(items)
        for row in rows {
            let result = row.problem ?? row.plan?.destination.path ?? "No destination"
            print("[\(row.ready ? "PREVIEW" : "SKIP")] \(row.id.path) → \(result)")
        }
        return rows
    }
}

do {
    try await Command(Array(CommandLine.arguments.dropFirst())).execute()
} catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(1)
}
