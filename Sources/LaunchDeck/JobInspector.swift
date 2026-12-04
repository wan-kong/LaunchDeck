import LaunchDeckCore
import SwiftUI

private enum InspectorTab: String, CaseIterable, Identifiable {
    case overview = "概览"
    case configuration = "配置"
    case logs = "日志"
    case diagnostics = "诊断"
    var id: Self { self }
}

private enum LogKind: Int, CaseIterable, Identifiable {
    case standardOut = 0
    case standardError = 1
    var id: Self { self }
    var title: String { self == .standardOut ? "标准输出" : "标准错误" }
}

struct JobInspector: View {
    @Bindable var model: AppModel
    let job: Job
    @State private var tab = InspectorTab.overview
    @State private var logKind = LogKind.standardOut
    @State private var detail = ""
    @State private var loading = false
    @State private var detailError: String?
    @State private var reload = 0

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    Text(job.label).font(.headline).textSelection(.enabled).lineLimit(2)
                    Spacer(minLength: 4)
                    if !job.writable { Image(systemName: "lock").foregroundStyle(.secondary).help("此任务为只读") }
                }
                StatusLabel(job: job).font(.callout)
                GlassSegmentedControl(
                    label: "详情",
                    options: InspectorTab.allCases,
                    selection: $tab,
                    fillWidth: true
                ) { $0.rawValue }
            }.padding(16)
            Divider()
            switch tab {
            case .overview: overview
            case .configuration: configuration
            case .logs, .diagnostics: diagnosticContent
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
        .task(id: "\(tab)-\(logKind)-\(reload)-\(model.updated?.timeIntervalSince1970 ?? 0)") {
            await readDetail()
        }
    }

    private var overview: some View {
        Form {
            if let problem = job.problem {
                Section {
                    Label("无法解析任务配置", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    Text(problem).font(.caption).textSelection(.enabled)
                }
            }
            Section("运行状态") {
                LabeledContent("运行域", value: job.scope.domain)
                LabeledContent("已加载", value: job.runtimeKnown ? (job.loaded ? "是" : "否") : "未知")
                if job.pid > 0 {
                    LabeledContent("进程 ID") { Text(job.pidDescription).monospacedDigit().textSelection(.enabled) }
                }
                LabeledContent("允许加载", value: job.runtimeKnown ? (job.disabled ? "已禁用" : "已启用") : "未知")
                if job.disabled && job.pid > 0 { Text("禁用不会停止已经运行的进程。").font(.caption).foregroundStyle(.secondary) }
            }
            Section("执行") {
                detailField("命令", value: job.command)
                LabeledContent("触发条件", value: job.triggers.isEmpty ? "未知" : job.triggers)
                if !job.workingDirectory.isEmpty { detailField("工作目录", value: job.workingDirectory) }
            }
            Section("配置文件") {
                Text(job.url.path).font(.callout).textSelection(.enabled)
                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        Button("在 Finder 中显示", systemImage: "folder") { model.reveal(job) }
                            .buttonStyle(.glass)
                        if job.writable {
                            Button("编辑配置…", systemImage: "square.and.pencil") { model.edit(job) }
                                .buttonStyle(.glassProminent)
                        }
                    }
                    .controlSize(.small)
                }
            }
            if !job.standardOutPath.isEmpty || !job.standardErrorPath.isEmpty {
                Section("日志文件") {
                    if !job.standardOutPath.isEmpty { detailField("标准输出", value: job.standardOutPath) }
                    if !job.standardErrorPath.isEmpty { detailField("标准错误", value: job.standardErrorPath) }
                }
            }
            Section {
                Text("等待触发表示已加载但当前没有运行进程。停止后，KeepAlive 或其他触发条件可能使任务再次运行。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.formStyle(.grouped)
    }

    private func detailField(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value.isEmpty ? "未配置" : value).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }.padding(.vertical, 2)
    }

    private var configuration: some View {
        VStack(spacing: 0) {
            HStack {
                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        if job.writable {
                            Button("编辑…") { model.edit(job) }
                                .buttonStyle(.glassProminent)
                        }
                        Button("导出…") { model.export(job) }
                            .buttonStyle(.glass)
                    }
                }
                Spacer()
                Text("Property List").font(.caption).foregroundStyle(.secondary)
            }.controlSize(.small).padding(12).background(.bar)
            Divider()
            NativeTextEditor(text: .constant(job.xml), editable: false).accessibilityLabel("任务配置")
        }
    }

    private var diagnosticContent: some View {
        VStack(spacing: 0) {
            HStack {
                if tab == .logs {
                    GlassSegmentedControl(
                        label: "日志类型",
                        options: LogKind.allCases,
                        selection: $logKind,
                        size: .small
                    ) { $0.title }
                }
                Spacer(minLength: 4)
                Button {
                    reload += 1
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.glass)
                .help("重新读取").disabled(loading)
            }.controlSize(.small).padding(12).background(.bar)
            Divider()
            if loading {
                ProgressView("正在读取…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let detailError {
                ContentUnavailableView {
                    Label("无法读取", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(detailError).textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                NativeTextEditor(text: .constant(detail.isEmpty ? "暂无输出" : detail), editable: false)
                    .accessibilityLabel(tab == .logs ? "日志内容" : "launchctl 诊断")
            }
            if tab == .logs {
                Divider()
                Text("仅显示文件末尾 64 KiB").font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(8).background(.bar)
            }
        }
    }

    private func readDetail() async {
        guard tab == .logs || tab == .diagnostics else { return }
        loading = true
        detailError = nil
        do {
            let result: String
            if tab == .logs {
                result = try await model.service.readLog(
                    path: logKind == .standardOut ? job.standardOutPath : job.standardErrorPath)
            } else {
                result = try await model.service.inspect(job)
            }
            guard !Task.isCancelled else { return }
            detail = result
            loading = false
        } catch {
            guard !Task.isCancelled else { return }
            detailError = error.localizedDescription
            loading = false
        }
    }
}
