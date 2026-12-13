import MediaCore
import SwiftUI

struct ReviewSheet: View {
    let store: Workspace
    @State var batch: ReviewBatch
    @State private var confirm = false
    @Environment(\.dismiss) private var dismiss

    private func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func submit() {
        dismiss()
        store.apply(batch)
    }

    var body: some View {
        let approved = batch.approved
        let replacing = approved.filter(\.requiresOverwrite).count
        let videoCount = approved.filter { Discovery.video.contains($0.source.pathExtension.lowercased()) }.count
        VStack(alignment: .leading, spacing: 14) {
            Text("Review \(batch.action.rawValue)").font(.title2.bold())
            Text(
                "\(approved.count) \(approved.count == 1 ? "file" : "files") · \(videoCount) \(videoCount == 1 ? "video" : "videos") · \(replacing) \(replacing == 1 ? "overwrite" : "overwrites") · \(batch.total - approved.count) skipped"
            )
            .monospacedDigit()
            if batch.action == .move || batch.action == .keeplink {
                Label("Approved files will leave their current location.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            if batch.rows.contains(where: \.requiresOverwrite) {
                Text(
                    "Existing files default to Skip. Skipping a video also skips its companion files. Overwrite keeps a backup for Undo."
                )
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            List(batch.rows) { plan in
                let skip = batch.skippingParent(plan)
                VStack(alignment: .leading, spacing: 5) {
                    Text(plan.source.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    Text(plan.destination.path).fontWeight(.medium).textSelection(.enabled)
                    HStack {
                        if skip {
                            Label("Skipped with video", systemImage: "forward.end").foregroundStyle(.secondary)
                        } else if let existing = plan.existingSize {
                            Text("Existing \(size(existing)) · Incoming \(size(plan.size))")
                            Spacer()
                            Picker(
                                "Conflict",
                                selection: Binding(
                                    get: { batch.overwrite.contains(plan.source) },
                                    set: { replace in
                                        if replace {
                                            batch.overwrite.insert(plan.source)
                                        } else {
                                            batch.overwrite.remove(plan.source)
                                        }
                                    }
                                )
                            ) {
                                Text("Skip").tag(false)
                                Text("Overwrite").tag(true)
                            }.labelsHidden().pickerStyle(.segmented).frame(width: 180)
                        } else {
                            Text(size(plan.size)).foregroundStyle(.secondary)
                        }
                    }.font(.callout)
                }.padding(.vertical, 6)
            }.border(.quaternary)
            HStack {
                Text(size(approved.reduce(0) { $0 + $1.size }))
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(approved.isEmpty ? "Skip All" : "\(batch.action.rawValue) \(approved.count)") {
                    if replacing > 0 { confirm = true } else { submit() }
                }.disabled(store.busy || store.previewing).buttonStyle(.borderedProminent)
            }
        }
        .padding(22).frame(width: 740, height: 510)
        .alert("Overwrite \(replacing) existing \(replacing == 1 ? "file" : "files")?", isPresented: $confirm) {
            Button("Cancel", role: .cancel) {}
            Button("Overwrite", role: .destructive) { submit() }
        } message: {
            Text("Previous files will be kept as hidden backups beside the replacements. Use History to undo.")
        }
    }
}
