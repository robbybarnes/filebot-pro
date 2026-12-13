import MediaCore
import SwiftUI

@main
struct FileBotMacApp: App {
    @State private var store = Workspace()
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate
    @AppStorage("appearance") var appearance = "System"

    var body: some Scene {
        Window("FileBot Native", id: "workspace") {
            ContentView(store: store)
                .frame(minWidth: 900, minHeight: 570)
                .preferredColorScheme(appearance == "System" ? nil : appearance == "Dark" ? .dark : .light)
                .onOpenURL { url in
                    guard url.isFileURL else { return }
                    store.section = .rename
                    store.add([url])
                }
        }
        .defaultSize(width: 1160, height: 730)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add Files or Folders…") { store.add(Panels.open("Add files or folders")) }
                    .keyboardShortcut("o").disabled(store.busy)
                Button("Remove Selected Files") { store.removeSelected() }
                    .keyboardShortcut(.delete, modifiers: []).disabled(store.selected.isEmpty || store.busy)
            }
            CommandMenu("Workspace") {
                ForEach(SectionID.allCases) { page in
                    Button(page.rawValue) { store.section = page }
                }
                Divider()
                Button("Match Metadata") { store.match() }
                    .keyboardShortcut("m", modifiers: [.command, .shift])
                    .disabled(store.busy || store.items.isEmpty || store.section != .rename)
                Button("Refresh Preview") { store.refresh() }.keyboardShortcut("r").disabled(store.busy)
                Button("Move Up in Queue") { store.shiftSelection(up: true) }
                    .keyboardShortcut(.upArrow, modifiers: .option)
                    .disabled(store.busy || store.selected.isEmpty || store.section != .rename)
                Button("Move Down in Queue") { store.shiftSelection(up: false) }
                    .keyboardShortcut(.downArrow, modifiers: .option)
                    .disabled(store.busy || store.selected.isEmpty || store.section != .rename)
            }
        }
        Settings { SettingsView() }
    }
}

@MainActor final class Delegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
