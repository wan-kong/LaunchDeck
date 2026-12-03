import Darwin
import Foundation

public actor LaunchdService {
    public let scopes: [JobScope]
    private let runner: any CommandRunning

    public init(scopes: [JobScope] = JobScope.standard(), runner: any CommandRunning = LaunchctlRunner()) {
        self.scopes = scopes
        self.runner = runner
    }

    public func snapshot() -> Snapshot {
        var warnings: [String] = []
        var states: [String: [String: RuntimeEntry]] = [:]
        var overrides: [String: [String: Bool]] = [:]
        var known: [String: Bool] = [:]
        for scope in scopes where states[scope.domain] == nil {
            do {
                states[scope.domain] = LaunchctlParser.services(try checked(["print", scope.domain]))
                known[scope.domain] = true
            } catch {
                states[scope.domain] = [:]
                known[scope.domain] = false
                warnings.append("无法读取 \(scope.domain) 的运行状态：\(error.localizedDescription)")
            }
            do {
                overrides[scope.domain] = LaunchctlParser.disabled(try checked(["print-disabled", scope.domain]))
            } catch {
                // The disabled override is required before enabling an operation.
                known[scope.domain] = false
                warnings.append("无法读取 \(scope.domain) 的启用设置：\(error.localizedDescription)")
            }
        }
        var jobs: [Job] = []
        for scope in scopes {
            do {
                guard FileManager.default.fileExists(atPath: scope.directory.path) else { continue }
                let files = try FileManager.default.contentsOfDirectory(
                    at: scope.directory, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                for url in files where url.pathExtension == "plist" {
                    var label = url.deletingPathExtension().lastPathComponent
                    var data = Data()
                    var document: PlistDocument?
                    var problem: String?
                    do {
                        data = try Data(contentsOf: url)
                        let parsed = try PlistDocument(data: data)
                        document = parsed
                        label = try parsed.label
                    } catch { problem = error.localizedDescription }
                    let state = states[scope.domain]?[label]
                    let isLink = (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) ?? true
                    let xml = (try? document?.xml) ?? String(data: data, encoding: .utf8) ?? ""
                    jobs.append(
                        Job(
                            label: label, url: url, scope: scope, pid: state?.pid ?? 0,
                            loaded: state?.loaded ?? false,
                            disabled: overrides[scope.domain]?[label] ?? document?.values["Disabled"] as? Bool ?? false,
                            runtimeKnown: known[scope.domain] ?? false,
                            writable: scope.writable && !isLink,
                            command: document?.command ?? "", triggers: document?.triggers ?? "",
                            workingDirectory: document?.string("WorkingDirectory") ?? "",
                            standardOutPath: document?.string("StandardOutPath") ?? "",
                            standardErrorPath: document?.string("StandardErrorPath") ?? "",
                            xml: xml, originalData: data, problem: problem
                        ))
                }
            } catch { warnings.append("无法读取 \(scope.directory.path)：\(error.localizedDescription)") }
        }
        jobs.sort {
            $0.label == $1.label ? $0.id < $1.id : $0.label.localizedStandardCompare($1.label) == .orderedAscending
        }
        return Snapshot(jobs: jobs, warnings: warnings, date: .now)
    }

    @discardableResult
    private func checked(_ arguments: [String]) throws -> String {
        let result = try runner.run(arguments)
        guard result.status == 0 else {
            let output = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
            throw LaunchDeckError(output.isEmpty ? "launchctl 返回错误 \(result.status)。" : output)
        }
        return result.output
    }

    private func authorize(_ job: Job, requireValidLabel: Bool = true) throws {
        guard let scope = scopes.first(where: { $0.id == job.scope.id }), scope.writable,
            scope.domain == job.scope.domain, job.writable
        else {
            throw LaunchDeckError("系统和共享任务为只读。仅支持管理当前用户的 LaunchAgents。")
        }
        let root = scope.directory.resolvingSymlinksInPath().standardizedFileURL
        let path = job.url.resolvingSymlinksInPath().standardizedFileURL
        let info = try job.url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
        guard info.isSymbolicLink != true, info.isRegularFile == true, path.deletingLastPathComponent() == root,
            job.url.pathExtension == "plist"
        else {
            throw LaunchDeckError("任务文件必须直接位于用户 LaunchAgents 目录中，且不能是符号链接。")
        }
        if requireValidLabel {
            let document = try PlistDocument(data: Data(contentsOf: path))
            guard try document.label == job.label else { throw LaunchDeckError("任务标识已改变，请刷新后重试。") }
        }
    }

    public func perform(_ action: JobAction, on job: Job) throws {
        try authorize(job)
        guard action.isAvailable(for: job) else { throw LaunchDeckError("此任务当前不能执行“\(action.title)”，请刷新后重试。") }
        try checked(action.arguments(for: job))
    }

    public func inspect(_ job: Job) throws -> String { try checked(["print", job.serviceTarget]) }

    public func importSource(from url: URL) throws -> String {
        let document = try PlistDocument(data: Data(contentsOf: url))
        _ = try document.label
        return try document.xml
    }

    public func validate(source: String) throws -> String {
        let document = try PlistDocument(data: Data(source.utf8))
        try document.validateForSaving()
        return try document.xml
    }

    public func save(_ job: Job, source: String) throws {
        try authorize(job, requireValidLabel: false)
        let document = try PlistDocument(data: Data(source.utf8))
        try document.validateForSaving()
        guard try document.label == job.label else { throw LaunchDeckError("编辑时不能更改 Label，请新建任务以使用新的标识。") }
        let current = try Data(contentsOf: job.url)
        guard current == job.originalData else { throw LaunchDeckError("配置已被其他程序修改。请重新打开编辑器，避免覆盖最新内容。") }
        let attributes = try FileManager.default.attributesOfItem(atPath: job.url.path)
        let mode = attributes[.posixPermissions] as? NSNumber ?? 0o644
        let backup = URL(filePath: job.url.path + ".launchdeck-backup")
        try current.write(to: backup, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
        try document.xmlData.write(to: job.url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: job.url.path)
    }

    public func create(source: String) throws -> URL {
        let document = try PlistDocument(data: Data(source.utf8))
        try document.validateForSaving()
        guard let scope = scopes.first(where: { $0.id == "user" && $0.writable }) else {
            throw LaunchDeckError("没有可写的用户任务目录。")
        }
        try FileManager.default.createDirectory(at: scope.directory, withIntermediateDirectories: true)
        let url = scope.directory.appendingPathComponent(try document.label).appendingPathExtension("plist")
        let data = try document.xmlData
        let descriptor = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o644)
        guard descriptor >= 0 else {
            if errno == EEXIST { throw LaunchDeckError("已有相同 Label 的任务，请使用不同的任务标识。") }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        do {
            try handle.write(contentsOf: data)
            try handle.synchronize()
            try handle.close()
        } catch {
            try? handle.close()
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        return url
    }

    public func export(_ job: Job, to target: URL) throws {
        let source = job.url.resolvingSymlinksInPath().standardizedFileURL
        guard target.resolvingSymlinksInPath().standardizedFileURL != source else {
            throw LaunchDeckError("请使用编辑配置功能修改原文件。")
        }
        try Data(contentsOf: job.url).write(to: target, options: .atomic)
    }

    public func readLog(path: String) throws -> String {
        guard !path.isEmpty else { return "尚未设置日志路径。可在配置中添加 StandardOutPath 或 StandardErrorPath。" }
        let url = URL(filePath: path)
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular else { throw LaunchDeckError("日志路径不是普通文件。") }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let size = try file.seekToEnd()
        let limit: UInt64 = 64 * 1024
        try file.seek(toOffset: size > limit ? size - limit : 0)
        let data = try file.read(upToCount: Int(limit)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    public nonisolated static let template = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>dev.launchdeck.example</string>
            <key>ProgramArguments</key>
            <array>
                <string>/usr/bin/say</string>
                <string>LaunchDeck is ready</string>
            </array>
            <key>RunAtLoad</key>
            <false/>
        </dict>
        </plist>
        """
}
