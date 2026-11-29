import AppKit
import SwiftUI

@main
struct GuitarDownloaderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var manager = DownloadManager()
    @State private var tools = ToolsModel()

    var body: some Scene {
        Window("Guitar Downloader", id: "main") {
            ContentView()
                .environment(manager)
                .environment(tools)
        }
        .defaultSize(width: 980, height: 660)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Downloads") {
                Button("Download All") { manager.start() }
                    .keyboardShortcut("d", modifiers: [.command])
                    .disabled(manager.isRunning || !manager.hasPendingJobs)
                Button("Stop") { manager.stop() }
                    .keyboardShortcut(".", modifiers: [.command])
                    .disabled(!manager.isRunning)
                Divider()
                Button("Open Download Folder") {
                    let path = manager.options.outputPath
                    try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(URL(fileURLWithPath: path))
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                Button("Clear Finished") { manager.clearFinished() }
            }
        }

        Settings {
            SettingsView()
                .environment(tools)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        Tools.prepare()  // set up the self-updating copy of the built-in yt-dlp
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        // Don't leave yt-dlp running in the background after quitting.
        ProcessRegistry.shared.stopAll()
    }
}
