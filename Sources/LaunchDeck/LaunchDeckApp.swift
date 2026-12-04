import AppKit
import LaunchDeckCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct LaunchDeckApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel()

    var body: some Scene {
        Window("LaunchDeck", id: "main") {
            ContentView(model: model)
                .frame(minWidth: 880, minHeight: 540)
        }
        .defaultSize(width: 1180, height: 740)
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unified)
        .commands {
            SaveConfigurationCommands()
            CommandGroup(replacing: .newItem) {
                Button("新建任务…", action: model.newJob).keyboardShortcut("n")
                Button("导入任务…", action: model.importJob).keyboardShortcut("o")
            }
            CommandMenu("任务") {
                Button("刷新") { Task { await model.refresh() } }.keyboardShortcut("r").disabled(model.busy)
                Divider()
                ForEach(JobAction.allCases) { action in
                    Button(action.title) { model.request(action) }
                        .disabled(model.busy || model.selectedJob.map { !action.isAvailable(for: $0) } ?? true)
                }
                Divider()
                Button("编辑配置…") { model.edit() }.keyboardShortcut("e")
                    .disabled(model.selectedJob?.writable != true)
                Button("在 Finder 中显示") { model.reveal() }.keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(model.selectedJob == nil)
            }
            CommandGroup(after: .sidebar) {
                Toggle("显示检查器", isOn: $model.showInspector)
                    .keyboardShortcut("i", modifiers: [.command, .option])
            }
        }
        Settings { SettingsView() }
    }
}
