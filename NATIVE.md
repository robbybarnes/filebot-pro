# FileBot Native for macOS

This is a standalone, personal Swift and SwiftUI replacement for the common FileBot tasks on a Mac. Both the app and `filebot-native` run without Java. Version 0.2.1 implements all seven workspaces. The [compatibility notes](#compatibility-and-next-stages) list the differences from the original project.

## Organize Episodes for Plex

Drop one or more release folders on **Rename** and click **Organize Episodes for Plex**. With an empty queue the same button opens a file picker. It matches checked TV videos, prepares a **Move**, and leaves the final decision to you. Check the destination at the bottom of the window. It uses your selected root, last Plex destination or the root of a prior successful TV operation. Choose either the library root or its TV Shows folder.

Folder import omits Sample subfolders and typical sample clip filenames. Explicitly opening a sample or inspecting the folder in Filter still works. A matching NFO, SRR or subtitle follows its video. A skipped video also skips its companions. The Plex layouts look for a matching series folder, retaining its punctuation and provider ID. If multiple tagged shows match, use Edit Match to supply a specific year or ID.

**Review** lists full paths. Existing destinations default to **Skip**. For Move and Copy, select **Overwrite** per file then confirm. If an episode in that season already has the same episode code and video extension, the original destination name is retained for review even when the episode title differs. Ambiguous versions stay blocked. A different incoming file targeting the same name is a batch conflict. Exclude one version or change its name.

**Overwrite** retains the old file in a hidden backup in its existing directory. History shows the backup path. Undo restores it after reversing the new operation. Backups use storage until restored or removed manually. The command line continues to refuse occupied destinations. **Show in Finder** reveals completed outputs.

## First use

1. Open **FileBot Native** from your user Applications folder. Drop a small folder of completed media onto **Rename**. Use a copy of your inputs for a first run.
2. Leave **Plex + IDs** and **Copy** selected. Choose an existing destination **above** `Movies` and `TV Shows`. Start with a new, empty test library. **Names only** and **Custom** can operate beside the originals when the root is blank.
3. Click **Match All**. The movie and anime title indexes are local. The default TV lookup sends series titles to TVmaze without a key. For a completely offline preview, skip Match All or match just selected movies. A row marked **Filename** has only been parsed.
4. Double-click a row to correct a title, year, provider ID or episode range. Check specials and multi-episode files carefully. Select files in queue order, right-click **Choose Episodes**, select the same number of episodes and use **Assign in Order** to handle ambiguous disc rips. Option–Up and Option–Down reorder the queue.
5. **Review** shows the paths and the number of skipped files. Only included, valid rows will run. Confirm **Copy**. Compare the result with the expected layout, then save the destination, providers, action and format as a preset.
6. **History** shows per-file results and offers guarded undo. Files with no unique match require manual review. An existing destination requires explicit confirmation before replacement. There is no automated cleanup of your source library.

## Build and install

Use a Swift 6 toolchain with the macOS SDK, Xcode command-line tools, and `xz` on PATH for build-time expansion of the two repository catalogs. The app targets macOS 14 or newer. The release was built for Apple silicon on macOS 27.2.1 with Swift 6.4.2. SHA3-384 requires macOS 26 and the matching SDK or newer. There are no SwiftPM package downloads. Run commands from the repository root.

~~~sh
./script/build_and_run.sh                # build and open a development copy
./script/test_native.sh                  # release tests, signature, offline CLI checks
CONFIGURATION=release ./script/build_and_run.sh --verify
./script/install_native.sh               # first personal installation and launch
./script/install_native.sh --update      # explicit update after quitting the installed app
~~~

The bundle is produced at `dist/FileBot Native.app`. The installer uses `~/Applications/FileBot Native.app` and links `~/.local/bin/filebot-native`. Existing FileBot commands, settings, licenses and history remain separate. The bundle is ad hoc signed for local use. It has no notarization or automatic updates. The build script can also run with `--build`, `--debug` or `--logs`. Use the bundled executable for local catalogs. A bare `swift run` does not stage resources.

For removal, quit the app and remove the new bundle and its command symlink. The app keeps history and prior update backups under `~/Library/Application Support/FileBot Native`. Presets are in the `local.filebot.native` defaults domain. Remove saved provider keys through Settings before removal if desired.

## Workflows

| Workspace | What the Swift app does |
| --- | --- |
| Rename | Drop files and folders, match or manually edit metadata, save presets, review full paths, copy, move, clone, hardlink, symlink, hardlink with copy fallback or move and leave a symlink. Right-click a matched file for NFO or JPEG poster export. |
| Episodes | Search TVmaze, TMDB or TheTVDB, choose an episode order where available, filter by season, copy a list or assign selected episodes to files. |
| Subtitles | Search OpenSubtitles by title and optional video hash, save SRT, convert local UTF-8 SRT and WebVTT cues, shift timing. Conversion handles text and timestamps. Styling and positioning may be lost. |
| Filter | Filter the queue, inspect media, find exact duplicate contents, extract supported archives into new folders with macOS tar, plan volume sizes. |
| List | Generate sequences or a file list, copy or save the results and reuse a file format in Rename. |
| Checksums | Create and verify single-directory SFV, MD5, SHA-1, SHA-256, SHA-384, SHA-512 and SHA3-384 manifests. |
| History | Inspect completed and interrupted operations, reveal results in Finder and undo individual operations when the recorded files still match. |

Movies default to the repository movie index, with TMDB IDs when available. The anime index resolves titles and retains episode numbers parsed from filenames. These snapshots can be stale. TVmaze supplies numbered episodes and lacks a Plex-compatible ID in this integration. For TV series ID tags, select TMDB or TheTVDB in Rename and run matching again. TheTVDB uses the original app's order mapping. Missing alternate orders are reported rather than silently substituted.

**Settings** stores optional TMDB, TheTVDB, OMDb, AcoustID and OpenSubtitles keys in the macOS Keychain. The TMDB field accepts a read token or API key. Online matching sends search terms or identifiers to the selected provider. Subtitle search can send the selected video hash. Music defaults to local AVFoundation tags. Opt-in AcoustID matching also needs `fpcalc` and sends a fingerprint and duration. Optional `ffprobe` extends the Media Info output. Helpers are looked up in `/opt/homebrew/bin` and `/usr/local/bin`.

## Formats and automation

Custom formats produce relative paths. The extension is appended automatically. Drop a sidecar with the same base name as a single video or song to follow its match. Subtitle language and flags are preserved. Unknown expressions, absolute paths, parent traversal and empty path segments fail preview.

~~~text
{plex.id}
TV Shows/{n}/Season {s.pad(2)}/{n} - {s00e00} - {t}{subt}
Movies/{n} ({y})/{n} ({y}) [{vf} {vc}]
Anime/{n}/{n} - {absolute.pad(3)}
Music/{artist}/{album}/{track.pad(2)} - {t}
{i.pad(3)} - {fn}
~~~

The formatter also understands `{plex}`, `{kodi}`, `{jellyfin}`, `{emby}`, `{kodi.id}`, `{jellyfin.id}`, `{s}`, `{e}`, `{s00}`, `{e00}`, `{id}`, `{albumArtist}` and `{pi}`. Resolution and codec tokens come from filenames. The formatter is deliberately limited to named fields and numeric padding. It never executes arbitrary code.

~~~sh
filebot-native --help
filebot-native rename "$HOME/Downloads/Complete" --output "$HOME/Movies/Test Library" --match
filebot-native episodes --q "Breaking Bad" --season 1
filebot-native watch "$HOME/Downloads/Complete" --output "$HOME/Movies/Test Library" --match --interval 30
filebot-native history
filebot-native undo --id RECEIPT_UUID
~~~

Rename, watch and undo default to previews. Add `--apply` only when ready to write. A one-off CLI rename requires **every** row to pass preflight. The command re-evaluates the current inputs, so a preview and a later invocation can differ. The GUI and CLI use the same journal. The optional watcher includes existing video, audio and subtitle files, waits for two unchanged scans and reports each version once per session. With `--apply` it copies valid rows and skips blocked rows. An unchanged interval cannot prove a download is complete. Point it only at completed downloads in a separate tree. Stop with Control-C. No background service is installed.

## File handling

- Preview records the identities of the source file and destination root. The engine checks again before writing and refuses unexpected destinations and symbolic links, including dangling links. It rejects conflicting destinations in the same batch, including case and Unicode aliases.
- A normal copy checks SHA-256 against the source. Allow time for both reads. Verification covers the file contents. Do not rely on Finder tags, ACLs, resource forks or timestamps being preserved by ordinary copies. Hardlinks share subsequent file edits with the original.
- Move uses the native exclusive rename on supported volumes. On network shares that reject it, the app reserves a new destination with exclusive creation, checks the open file’s identity and size, renames over that reservation, and verifies the moved file and disappearance of its original name. The reservation and rename are separate operations. Avoid concurrent writers to the same paths. An interruption can leave an empty reservation or a backup to review in History. Cross-volume moves return an error. Use Copy to a separate volume and verify it. Clone requires filesystem support.
- Operations have individual intent and completion records. A batch can stop partway through. Check both paths for incomplete records or a partial copy. Undo refuses changed or reused paths. Undo for a verified copy or link uses Trash and may be unavailable on a network share. Exported files, extracted archives and newly created directories are outside file-operation undo.
- The app does not migrate old FileBot history, modify existing automation or write to a volume just because it is mounted. Test on disposable files on each actual share before relying on move or undo.

## Rebuild plan

Keep the original project as the compatibility reference. The Mac app and Terminal executable share one Swift package. Neither target calls the old FileBot, Gradle, a JVM or a script engine.

1. Establish a Swift 6 and macOS 14 build, a standalone application bundle, and an independent Application Support directory.
2. Separate discovery, filename parsing and candidate lookup from the proposed paths. Preserve explicit episode order and require review for ambiguous results. Use the existing data assets for offline matching.
3. Pass immutable plans to one file engine. Test missing sources, collisions, duplicate names, disconnected storage, interruption, verified copies and guarded undo on disposable files.
4. Rebuild the Rename, Episodes, Subtitles, List, Filter, Checksums and History workflows as SwiftUI views. Keep preferences in Settings and command-line use independent of the UI.
5. Validate the release bundle and CLI on Apple silicon. Compare keyless and configured lookups separately. Keep the existing FileBot until representative batches have been checked on the target filesystem.

## Reference review

The starting revision was fe7aa74 on develop. Its roughly 73,400 lines of Java include about 24,400 UI lines. The distribution also carries 15 Groovy files. The native replacement needs to preserve what those workflows accomplish. A general-purpose Groovy interpreter, Swing integration and installers for other operating systems are separate compatibility projects.

The original Mac bundle built on this machine, but its default TV match required a TheTVDB key and a valid local movie match was discarded without a TMDB key. Explicit TVmaze matching worked. The original Gradle check had no Java test sources. Disposable regressions reproduced replacement of late destinations, unsafe undo when the original path was reused, loss of a previous recovery file, replacement of a dangling link and execution of a follow-up command in preview mode. The Swift design uses collision checks, explicit overwrite confirmation and recoverable backups. It keeps the original settings and history separate.

## Verification and next stages

The release tests cover parsing and companion files, provider fixtures, ordering, planning, file changes between preview and apply, late collisions across all seven actions, guarded undo, checksums, subtitle timing, archive extraction and stable folder scans. A live TVmaze query and the bundled movie index resolved a sample batch. A SwiftUI copy of one movie, one episode and one subtitle produced byte-identical results. A second local APFS volume accepted a verified copy and rejected a cross-volume move. Disposable SMB files were moved, replaced and restored. A real release was previewed read-only. To run the optional mounted-volume test, set FILEBOT_NATIVE_TEST_VOLUME to an existing test volume when running swift test. The test creates and removes its own temporary directory.

### Compatibility and next stages

1. **Before daily use**, compare representative library examples against your required filenames. Confirm provider IDs, specials, alternate orders and subtitle suffixes. Run a disposable copy, collision and undo on each intended share. Live key-based providers, OpenSubtitles downloads, external fingerprint extraction, poster downloads and older macOS versions still need validation. Provider tests currently use local responses.
2. **Extend matching** with live AniDB episode titles, TheDiscDB disc and extras identification, more language and order options, alternate release names and additional audio tag formats. Current anime lookup is offline and disc assignments are manual.
3. **Extend automation** by porting needed Groovy expressions and `fn:` recipes to explicit Swift operations with fixture tests. The CLI has its own argument model. Full script compatibility, archive pipelines, torrent parsing, login agents, scheduled jobs, metadata writes to containers, Finder tagging and automatic artwork sets remain outside this build.
4. **Before retiring the original**, verify the personal presets and workflows end-to-end, including recovery after an interrupted operation. The original code and packaging remain in this repository for reference. No Java build is part of the native targets.
