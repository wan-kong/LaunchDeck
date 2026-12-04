import AppKit
import SwiftUI

struct SettingsView: View {
    @AppStorage("automaticallyRefresh") private var automaticallyRefresh = true
    @AppStorage("refreshInterval") private var refreshInterval = 10

    var body: some View {
        Form {
            Section("刷新") {
                Toggle("自动刷新任务状态", isOn: $automaticallyRefresh)
                Picker("刷新间隔", selection: $refreshInterval) {
                    Text("5 秒").tag(5)
                    Text("10 秒").tag(10)
                    Text("30 秒").tag(30)
                    Text("1 分钟").tag(60)
                }.disabled(!automaticallyRefresh)
                Text("自动刷新在后台进行，会保留当前选择和搜索条件。").font(.caption).foregroundStyle(.secondary)
            }
            Section("任务目录") {
                LabeledContent("用户任务", value: "~/Library/LaunchAgents")
                Button("在 Finder 中打开", systemImage: "folder") {
                    let url = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/LaunchAgents")
                    NSWorkspace.shared.open(url)
                }
                .modernButtonStyle()
                Text("仅用户任务可修改。系统和共享任务保持只读。").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 340)
    }
}
