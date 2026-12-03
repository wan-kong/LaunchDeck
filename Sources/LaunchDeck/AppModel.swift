import AppKit
import LaunchDeckCore
import Observation
import SwiftUI
import UniformTypeIdentifiers

enum StatusFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case running = "运行中"
    case inactive = "未运行"
    case disabled = "已禁用"
    var id: Self { self }
    func includes(_ job: Job) -> Bool {
        switch self {
        case .all: true
        case .running: job.pid > 0
        case .inactive: job.pid == 0
        case .disabled: job.disabled
        }
    }
}

struct EditorDraft: Identifiable {
    let id = UUID()
    let job: Job?
    let source: String
    var title: String { job == nil ? "新建任务" : "编辑配置" }
}

struct PendingAction: Identifiable {
    let id = UUID()
    let job: Job
    let action: JobAction
}

@MainActor @Observable
final class AppModel {
    let service: LaunchdService
    let scopes = JobScope.standard()
    var jobs: [Job] = []
    var warnings: [String] = []
    var scope: String? = "user"
    var selection: Job.ID?
    var search = ""
    var filter = StatusFilter.all
    var sortOrder = [KeyPathComparator(\Job.label)]
    var showInspector = true
    var isRefreshing = false
    var isWorking = false
    var hasLoaded = false
    var updated: Date?
    var notice = ""
    var error: String?
    var editor: EditorDraft?
    var pendingAction: PendingAction?
    var showWarnings = false

    init(service: LaunchdService = LaunchdService()) { self.service = service }

    var selectedJob: Job? { jobs.first { $0.id == selection } }
    var visibleJobs: [Job] {
        jobs.filter { job in
            (scope == "all" || job.scope.id == scope)
                && filter.includes(job)
                && (search.isEmpty
                    || "\(job.label) \(job.command) \(job.url.path)".localizedCaseInsensitiveContains(search))
        }.sorted(using: sortOrder)
    }
    var scopeTitle: String { scopes.first { $0.id == scope }?.name ?? "全部任务" }
    var busy: Bool { isRefreshing || isWorking }
    func count(_ scope: String) -> Int { scope == "all" ? jobs.count : jobs.filter { $0.scope.id == scope }.count }

    func refresh(silent: Bool = false) async {
        guard !busy else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        let snapshot = await service.snapshot()
        jobs = snapshot.jobs
        warnings = snapshot.warnings
        updated = snapshot.date
        hasLoaded = true
        if !silent { notice = "已读取 \(jobs.count) 个任务" }
        reconcileSelection()
    }

    func reconcileSelection() {
        let filtered = visibleJobs
        if !filtered.contains(where: { $0.id == selection }) { selection = filtered.first?.id }
    }

    func request(_ action: JobAction, job: Job? = nil) {
        guard let job = job ?? selectedJob, !busy, action.isAvailable(for: job) else { return }
        if action.needsConfirmation {
            pendingAction = PendingAction(job: job, action: action)
        } else {
            Task { await perform(action, job: job) }
        }
    }

    func perform(_ action: JobAction, job: Job) async {
        guard !busy else { return }
        isWorking = true
        do {
            try await service.perform(action, on: job)
            notice = "已\(action.title)：\(job.label)"
            isWorking = false
            await refresh(silent: true)
        } catch {
            self.error = error.localizedDescription
            isWorking = false
        }
    }

    func newJob() { editor = EditorDraft(job: nil, source: LaunchdService.template) }
    func edit(_ job: Job? = nil) {
        guard let job = job ?? selectedJob, job.writable else { return }
        editor = EditorDraft(job: job, source: job.xml)
    }

    func importJob() {
        let panel = NSOpenPanel()
        panel.title = "导入 LaunchAgent"
        panel.allowedContentTypes = [.propertyList]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                do { editor = EditorDraft(job: nil, source: try await service.importSource(from: url)) } catch {
                    self.error = error.localizedDescription
                }
            }
        }
    }

    func export(_ job: Job) {
        let panel = NSSavePanel()
        panel.title = "导出任务配置"
        panel.allowedContentTypes = [.propertyList]
        panel.nameFieldStringValue = "\(job.label).plist"
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    try await service.export(job, to: url)
                    notice = "配置已导出"
                } catch { self.error = error.localizedDescription }
            }
        }
    }

    func reveal(_ job: Job? = nil) {
        if let job = job ?? selectedJob { NSWorkspace.shared.activateFileViewerSelecting([job.url]) }
    }
}
