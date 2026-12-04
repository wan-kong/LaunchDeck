import LaunchDeckCore
import SwiftUI

struct ConfigurationSheet: View {
    @Environment(\.dismiss) private var dismiss
    let model: AppModel
    let draft: EditorDraft
    @State private var source: String
    @State private var working = false
    @State private var error: String?
    @State private var validationMessage: String?
    @State private var discard = false

    init(model: AppModel, draft: EditorDraft) {
        self.model = model
        self.draft = draft
        _source = State(initialValue: draft.source)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(draft.title).font(.headline)
                Text(draft.job?.label ?? "创建一个用户 LaunchAgent").foregroundStyle(.secondary).textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .background(.bar)
            Divider()
            NativeTextEditor(text: $source, editable: !working).accessibilityLabel("plist 配置编辑器")
                .frame(minHeight: 300)
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red).textSelection(.enabled)
                }
                if let validationMessage {
                    Label(validationMessage, systemImage: "checkmark.circle").foregroundStyle(.secondary)
                }
                Text(
                    draft.job == nil
                        ? "保存到 ~/Library/LaunchAgents，不会自动加载或运行。"
                        : "保存前备份原文件。已加载的任务需卸载并重新加载，新配置才会生效。"
                )
                .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("验证配置") { Task { await validate() } }
                        .buttonStyle(.glass)
                        .disabled(working)
                    if working { ProgressView().controlSize(.small) }
                    Spacer()
                    Button("取消", action: cancel)
                        .keyboardShortcut(.cancelAction)
                        .buttonStyle(.glass)
                        .disabled(working)
                    Button(draft.job == nil ? "创建任务" : "保存", action: { Task { await save() } })
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.glassProminent)
                        .disabled(working || source.isEmpty)
                }
            }
            .padding(16)
            .background(.bar)
        }
        .frame(minWidth: 680, idealWidth: 780, minHeight: 520, idealHeight: 600)
        .interactiveDismissDisabled(source != draft.source || working)
        .focusedSceneValue(\.saveConfiguration, working ? nil : { Task { await save() } })
        .confirmationDialog("放弃未保存的修改？", isPresented: $discard, titleVisibility: .visible) {
            Button("放弃修改", role: .destructive) { dismiss() }
            Button("继续编辑", role: .cancel) {}
        }
        .onChange(of: source) { _, _ in
            validationMessage = nil
            error = nil
        }
    }

    private func cancel() {
        if source != draft.source { discard = true } else { dismiss() }
    }
    private func validate() async {
        working = true
        defer { working = false }
        do {
            _ = try await model.service.validate(source: source)
            error = nil
            validationMessage = "plist 格式与必填字段验证通过。实际运行要求以 launchd 诊断为准。"
        } catch {
            self.error = error.localizedDescription
            validationMessage = nil
        }
    }
    private func save() async {
        guard !working else { return }
        working = true
        defer { working = false }
        do {
            let url: URL
            if let job = draft.job {
                try await model.service.save(job, source: source)
                url = job.url
            } else {
                url = try await model.service.create(source: source)
            }
            model.scope = "user"
            model.search = ""
            model.filter = .all
            model.selection = url.path
            model.notice = "配置已保存，尚未重新加载"
            dismiss()
            await model.refresh(silent: true)
        } catch { self.error = error.localizedDescription }
    }
}
