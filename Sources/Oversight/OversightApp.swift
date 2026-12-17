import SwiftUI

/// `Oversight --api <command> ...` answers one API question on the command line and exits, without a window.
@main
enum Main {
    static func main() {
        if let i = CommandLine.arguments.firstIndex(of: "--api") {
            exit(Api.commandLine(Array(CommandLine.arguments[(i + 1)...])))
        }
        OversightApp.main()
    }
}

struct OversightApp: App {
    @StateObject private var store = Store()

    var body: some Scene {
        Window("Oversight", id: "main") {
            ContentView()
                .environmentObject(store)
                .frame(minWidth: 1180, minHeight: 620)
        }
        .defaultSize(width: 1440, height: 880)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .toolbar) {
                Button("Refresh") { store.reload() }.keyboardShortcut("r")
            }
            // ⌘F searches everything (in place of the text Find items, which this app has no use for)
            CommandGroup(replacing: .textEditing) {
                Button("Search Everything") {
                    NSApp.windows.first { $0.title == "Oversight" }?.makeKeyAndOrderFront(nil)
                    NotificationCenter.default.post(name: ContentView.focusSearch, object: nil)
                }
                .keyboardShortcut("f")
            }
        }

        // One result in a window of its own, with its numbers and its report laid out in tables.
        WindowGroup("Result", id: "result", for: String.self) { $id in
            ResultWindow(resultId: id ?? "")
                .environmentObject(store)
                .frame(minWidth: 760, minHeight: 480)
        }
        .defaultSize(width: 1180, height: 860)
    }
}
