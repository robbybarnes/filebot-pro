import MediaCore
import SwiftUI

struct HistoryView: View {
    @Bindable var store: Workspace
    @State private var pending: Receipt?

    var body: some View {
        List(store.history) { entry in
            HStack(spacing: 14) {
                Image(
                    systemName: entry.undone
                        ? "arrow.uturn.backward" : entry.complete ? "checkmark.circle" : "exclamationmark.triangle"
                )
                .foregroundStyle(entry.complete ? Color.secondary : .orange)
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(entry.operation.rawValue) · \(entry.date.formatted())").font(.headline)
                    Text(entry.source.path).foregroundStyle(.secondary)
                    Text(entry.destination.path).textSelection(.enabled)
                    if let backup = entry.backup, !entry.undone {
                        Text("Previous version · \(backup.path)").font(.caption).foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
                Spacer()
                if entry.undone {
                    Text("Undone").foregroundStyle(.secondary)
                } else if entry.complete {
                    Button("Reveal") { NSWorkspace.shared.activateFileViewerSelecting([entry.destination]) }
                    Button("Undo…") { pending = entry }
                } else {
                    Text("Check both paths").foregroundStyle(.orange)
                }
            }.padding(.vertical, 6)
        }
        .overlay {
            if store.history.isEmpty {
                ContentUnavailableView(
                    "No operations yet", systemImage: "clock.arrow.circlepath",
                    description: Text("Completed and interrupted file operations appear here."))
            }
        }
        .onAppear { store.reloadHistory() }
        .toolbar { Button("Refresh", systemImage: "arrow.clockwise") { store.reloadHistory() } }
        .alert(
            "Undo this operation?", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            presenting: pending
        ) { record in
            Button("Cancel", role: .cancel) {}
            Button("Undo") { store.undo(record) }
        } message: { record in
            Text(
                (record.operation == .move || record.operation == .keeplink
                    ? "Move back to " + record.source.path
                    : "Move the verified copy or link to Trash at " + record.destination.path)
                    + (record.backup == nil ? "" : "\nThe previous version will also be restored."))
        }
    }
}
