import LaunchDeckCore
import SwiftUI

struct ContentView: View {
    @Bindable var model: AppModel
    @AppStorage("automaticallyRefresh") private var automaticallyRefresh = true
    @AppStorage("refreshInterval") private var refreshInterval = 10
    @Namespace private var sidebarNamespace

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 280)
        } detail: {
            workspace
                .navigationSplitViewColumnWidth(min: 420, ideal: 600)
        }
        .navigationSplitViewStyle(.balanced)
        .inspector(isPresented: $model.showInspector) {
            Group {
                if let job = model.selectedJob {
                    JobInspector(model: model, job: job).id(job.id)
                } else {
                    ContentUnavailableView("未选择任务", systemImage: "info.circle", description: Text("从列表中选择一个任务以查看详情。"))
                        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .inspectorColumnWidth(min: 300, ideal: 380, max: 900)
        }
        .searchable(text: $model.search, placement: .toolbar, prompt: "搜索任务")
        .toolbar { toolbar }
        .sheet(item: $model.editor) { draft in ConfigurationSheet(model: model, draft: draft) }
        .sheet(isPresented: $model.showWarnings) { warningsSheet }
        .confirmationDialog(
            model.pendingAction.map { "\($0.action.title)“\($0.job.label)”？" } ?? "确认操作",
            isPresented: Binding(get: { model.pendingAction != nil }, set: { if !$0 { model.pendingAction = nil } }),
            titleVisibility: .visible,
            presenting: model.pendingAction
        ) { pending in
            Button(pending.action.title, role: .destructive) {
                Task { await model.perform(pending.action, job: pending.job) }
            }
            Button("取消", role: .cancel) {}
        } message: { pending in
            Text(pending.action.explanation + "\n\n" + pending.job.url.path)
        }
        .alert("无法完成操作", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("好", role: .cancel) { model.error = nil }
        } message: {
            Text(model.error ?? "")
        }
        .task { await model.refresh() }
        .task(id: "\(automaticallyRefresh)-\(refreshInterval)") {
            guard automaticallyRefresh else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(max(5, refreshInterval))) } catch { return }
                guard !Task.isCancelled else { return }
                await model.refresh(silent: true)
            }
        }
        .onChange(of: model.scope) { _, _ in model.reconcileSelection() }
        .onChange(of: model.search) { _, _ in model.reconcileSelection() }
        .onChange(of: model.filter) { _, _ in model.reconcileSelection() }
    }

    private var sidebar: some View {
        GlassEffectContainer(spacing: 4) {
            List {
                Section("资料库") {
                    sourceRow("全部任务", symbol: "square.stack.3d.up", id: "all")
                    sourceRow("用户任务", symbol: "person.crop.circle", id: "user")
                }
                Section("共享") {
                    sourceRow("代理", symbol: "person.2", id: "agents")
                    sourceRow("守护进程", symbol: "gearshape.2", id: "daemons")
                }
                Section("macOS") {
                    sourceRow("系统代理", symbol: "apple.logo", id: "apple-agents")
                    sourceRow("系统守护进程", symbol: "desktopcomputer", id: "apple-daemons")
                }
            }
            .listStyle(.sidebar)
        }
        .navigationTitle("LaunchDeck")
        .safeAreaInset(edge: .bottom) {
            Label("系统与共享任务只读", systemImage: "lock")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassEffect(.regular, in: .capsule)
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
        }
    }

    private func sourceRow(_ title: String, symbol: String, id: String) -> some View {
        let selected = model.scope == id
        return Button {
            withAnimation(.snappy(duration: 0.22)) {
                model.scope = id
            }
        } label: {
            HStack(spacing: 8) {
                Label(title, systemImage: symbol)
                    .font(.body.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .primary : .secondary)
                Spacer(minLength: 4)
                Text("\(model.count(id))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(selected ? .primary : .secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .glassEffect(.regular, in: .capsule)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .background {
            if selected {
                Capsule()
                    .fill(Color.accentColor.opacity(0.14))
                    .glassEffect(.regular.tint(.accentColor.opacity(0.22)).interactive(), in: .capsule)
                    .glassEffectID("sidebar-selection", in: sidebarNamespace)
                    .matchedGeometryEffect(id: "sidebar-selection", in: sidebarNamespace)
            }
        }
        .listRowInsets(EdgeInsets(top: 2, leading: 6, bottom: 2, trailing: 6))
        .listRowBackground(Color.clear)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var workspace: some View {
        VStack(spacing: 0) {
            WorkspaceHeader(filter: $model.filter)
            Divider()
            taskTable
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
        .navigationTitle(model.scopeTitle)
        .navigationSubtitle("\(model.visibleJobs.count) 个任务")
        .safeAreaInset(edge: .bottom, spacing: 0) { statusBar }
    }

    @ViewBuilder private var taskTable: some View {
        if !model.hasLoaded {
            ProgressView("正在读取本机任务…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.visibleJobs.isEmpty {
            if !model.search.isEmpty {
                ContentUnavailableView.search(text: model.search)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView {
                    Label("没有任务", systemImage: "tray")
                } description: {
                    Text(model.filter == .all ? "此来源尚无 plist 任务。你可以新建或导入用户任务。" : "此来源没有符合当前状态的任务。")
                } actions: {
                    if model.scope == "user", model.filter == .all {
                        Button("新建任务…", action: model.newJob)
                            .buttonStyle(.glassProminent)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            Table(model.visibleJobs, selection: $model.selection, sortOrder: $model.sortOrder) {
                TableColumn("任务标识", value: \.label) { job in
                    Text(job.label).help(job.label + "\n" + job.url.path)
                }.width(min: 180, ideal: 300)
                TableColumn("状态", value: \.statusText) { job in
                    StatusLabel(job: job)
                }.width(min: 90, ideal: 105, max: 130)
                TableColumn("PID", value: \.pid) { job in
                    Text(job.pidDescription).monospacedDigit().foregroundStyle(.secondary)
                }.width(min: 58, ideal: 68, max: 90)
            }
            .tableStyle(.inset(alternatesRowBackgrounds: true))
            .contextMenu(forSelectionType: Job.ID.self) { ids in
                if let id = ids.first, let job = model.jobs.first(where: { $0.id == id }) {
                    ForEach(JobAction.allCases.filter { $0.isAvailable(for: job) }) { action in
                        Button(action.title, systemImage: action.symbol) { model.request(action, job: job) }.disabled(
                            model.busy)
                    }
                    Divider()
                    Button("编辑配置…", systemImage: "square.and.pencil") { model.edit(job) }.disabled(!job.writable)
                    Button("导出配置…", systemImage: "square.and.arrow.up") { model.export(job) }
                    Button("在 Finder 中显示", systemImage: "folder") { model.reveal(job) }
                }
            } primaryAction: { ids in
                if let id = ids.first, let job = model.jobs.first(where: { $0.id == id }) {
                    model.selection = id
                    model.showInspector = true
                    if job.writable { model.edit(job) }
                }
            }
        }
    }

    private var statusBar: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 8) {
                if model.busy { ProgressView().controlSize(.mini) }
                Text(model.notice.isEmpty ? "\(model.visibleJobs.count) 个任务" : model.notice).lineLimit(1)
                Spacer()
                if !model.warnings.isEmpty {
                    Button {
                        model.showWarnings = true
                    } label: {
                        Label("\(model.warnings.count) 项提示", systemImage: "exclamationmark.triangle")
                    }
                    .buttonStyle(.borderless).foregroundStyle(.orange)
                }
                if let updated = model.updated { Text(updated, style: .time).monospacedDigit().help("上次刷新时间") }
            }
            .font(.caption).foregroundStyle(.secondary).padding(.horizontal, WorkspaceLayout.leading).frame(height: 28)
            .background(.bar)
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                if let job = model.selectedJob { model.request(job.loaded ? .start : .load) }
            } label: {
                Label("启动任务", systemImage: "play")
            }
            .help("加载或启动选中的任务")
            .disabled(
                model.busy
                    || model.selectedJob.map { !($0.loaded ? JobAction.start : .load).isAvailable(for: $0) } ?? true)
            Button {
                model.request(.stop)
            } label: {
                Label("停止任务", systemImage: "stop")
            }
            .help("停止选中的任务").disabled(
                model.busy || model.selectedJob.map { !JobAction.stop.isAvailable(for: $0) } ?? true)
            Menu {
                ForEach(JobAction.allCases) { action in
                    Button(action.title, systemImage: action.symbol) { model.request(action) }
                        .disabled(model.busy || model.selectedJob.map { !action.isAvailable(for: $0) } ?? true)
                }
                Divider()
                Button("编辑配置…", systemImage: "square.and.pencil") { model.edit() }.disabled(
                    model.selectedJob?.writable != true)
                Button("导出配置…", systemImage: "square.and.arrow.up") {
                    if let job = model.selectedJob { model.export(job) }
                }.disabled(model.selectedJob == nil)
            } label: {
                Label("更多操作", systemImage: "ellipsis.circle")
            }.help("任务操作")
        }
        ToolbarSpacer(.fixed)
        ToolbarItemGroup {
            Button {
                Task { await model.refresh() }
            } label: {
                Label("刷新", systemImage: "arrow.clockwise")
            }.help("刷新（⌘R）").disabled(model.busy)
            Button(action: model.newJob) { Label("新建任务", systemImage: "plus") }.help("新建任务（⌘N）")
            Button {
                model.showInspector.toggle()
            } label: {
                Label("检查器", systemImage: "sidebar.right")
            }.help("显示或隐藏检查器（⌥⌘I）")
        }
    }

    private var warningsSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("部分数据未能读取").font(.headline)
            ScrollView {
                Text(model.warnings.joined(separator: "\n\n")).textSelection(.enabled).frame(
                    maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Spacer()
                Button("好") { model.showWarnings = false }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.glassProminent)
            }
        }.padding(24).frame(width: 520, height: 360)
    }
}

struct StatusLabel: View {
    let job: Job
    private var color: Color {
        switch job.status {
        case .running: .green
        case .invalid, .unknown: .orange
        default: .secondary
        }
    }
    var body: some View {
        Label {
            Text(job.statusText)
        } icon: {
            Image(systemName: job.status.symbol).foregroundStyle(color).imageScale(.small)
        }
        .help(job.disabled && job.pid > 0 ? "进程正在运行，但后续加载已被禁用。" : job.statusText)
    }
}
