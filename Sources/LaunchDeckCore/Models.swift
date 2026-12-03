import Foundation

public struct JobScope: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let directory: URL
    public let domain: String
    public let writable: Bool

    public init(id: String, name: String, directory: URL, domain: String, writable: Bool) {
        self.id = id
        self.name = name
        self.directory = directory
        self.domain = domain
        self.writable = writable
    }

    public static func standard(home: URL = FileManager.default.homeDirectoryForCurrentUser, uid: UInt32 = getuid())
        -> [Self]
    {
        let gui = "gui/\(uid)"
        return [
            .init(
                id: "user", name: "用户任务", directory: home.appending(path: "Library/LaunchAgents"), domain: gui,
                writable: true),
            .init(
                id: "agents", name: "共享代理", directory: URL(filePath: "/Library/LaunchAgents"), domain: gui,
                writable: false),
            .init(
                id: "daemons", name: "共享守护进程", directory: URL(filePath: "/Library/LaunchDaemons"), domain: "system",
                writable: false),
            .init(
                id: "apple-agents", name: "系统代理", directory: URL(filePath: "/System/Library/LaunchAgents"), domain: gui,
                writable: false),
            .init(
                id: "apple-daemons", name: "系统守护进程", directory: URL(filePath: "/System/Library/LaunchDaemons"),
                domain: "system", writable: false),
        ]
    }
}

public enum JobStatus: String, Sendable, CaseIterable {
    case running = "运行中"
    case waiting = "等待触发"
    case unloaded = "未加载"
    case disabled = "已禁用"
    case invalid = "配置错误"
    case unknown = "状态未知"

    public var symbol: String {
        switch self {
        case .running: "circle.fill"
        case .waiting: "clock"
        case .unloaded: "circle"
        case .disabled: "pause.circle"
        case .invalid: "exclamationmark.triangle"
        case .unknown: "questionmark.circle"
        }
    }
}

public struct Job: Identifiable, Hashable, Sendable {
    public var id: String { url.path }
    public let label: String
    public let url: URL
    public let scope: JobScope
    public var pid: Int
    public var loaded: Bool
    public var disabled: Bool
    public var runtimeKnown: Bool
    public let writable: Bool
    public let command: String
    public let triggers: String
    public let workingDirectory: String
    public let standardOutPath: String
    public let standardErrorPath: String
    public let xml: String
    public let originalData: Data
    public let problem: String?

    public var serviceTarget: String { "\(scope.domain)/\(label)" }
    public var pidDescription: String { pid > 0 ? String(pid) : "–" }
    public var status: JobStatus {
        if problem != nil { return .invalid }
        if !runtimeKnown { return .unknown }
        if pid > 0 { return .running }
        if disabled { return .disabled }
        return loaded ? .waiting : .unloaded
    }
    public var statusText: String { status.rawValue }
}

public struct Snapshot: Sendable {
    public let jobs: [Job]
    public let warnings: [String]
    public let date: Date
}

public enum JobAction: String, CaseIterable, Sendable, Identifiable {
    case load, unload, start, stop, restart, enable, disable
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .load: "加载"
        case .unload: "卸载"
        case .start: "启动"
        case .stop: "停止"
        case .restart: "重新启动"
        case .enable: "启用"
        case .disable: "禁用"
        }
    }
    public var symbol: String {
        switch self {
        case .load: "tray.and.arrow.down"
        case .unload: "eject"
        case .start: "play"
        case .stop: "stop"
        case .restart: "arrow.clockwise"
        case .enable: "checkmark.circle"
        case .disable: "pause.circle"
        }
    }
    public var needsConfirmation: Bool { [.stop, .restart, .unload, .disable].contains(self) }
    public var explanation: String {
        switch self {
        case .stop: "发送 SIGTERM 停止进程。KeepAlive 或其他触发条件可能使任务再次运行。"
        case .restart: "当前进程会终止并重新启动，正在进行的工作可能中断。"
        case .unload: "从当前用户的运行域卸载任务，并停止它的进程。配置文件会保留。"
        case .disable: "禁止后续加载此任务，当前运行的进程不会因此停止。"
        default: ""
        }
    }
    public func isAvailable(for job: Job) -> Bool {
        guard job.writable, job.problem == nil, job.runtimeKnown else { return false }
        switch self {
        case .load: return !job.loaded && !job.disabled
        case .unload: return job.loaded
        case .start: return job.loaded && job.pid == 0 && !job.disabled
        case .stop: return job.loaded && job.pid > 0
        case .restart: return job.loaded && !job.disabled
        case .enable: return job.disabled
        case .disable: return !job.disabled
        }
    }
    public func arguments(for job: Job) -> [String] {
        switch self {
        case .load: ["bootstrap", job.scope.domain, job.url.path]
        case .unload: ["bootout", job.serviceTarget]
        case .start: ["kickstart", job.serviceTarget]
        case .stop: ["kill", "SIGTERM", job.serviceTarget]
        case .restart: ["kickstart", "-k", job.serviceTarget]
        case .enable, .disable: [rawValue, job.serviceTarget]
        }
    }
}

public struct LaunchDeckError: LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}
