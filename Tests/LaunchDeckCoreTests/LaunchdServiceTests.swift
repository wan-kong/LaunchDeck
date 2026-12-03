import Foundation
import Testing

@testable import LaunchDeckCore

private final class MockRunner: CommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var captured: [[String]] = []
    let failing: Bool
    init(failing: Bool = false) { self.failing = failing }
    var calls: [[String]] { lock.withLock { captured } }

    func run(_ arguments: [String]) throws -> CommandResult {
        lock.withLock { captured.append(arguments) }
        if failing { return CommandResult(status: 1, output: "domain unavailable") }
        if arguments.first == "print-disabled" {
            return CommandResult(status: 0, output: "disabled services = {\n\"dev.test.agent\" => false\n}")
        }
        if arguments == ["print", "gui/501"] {
            return CommandResult(
                status: 0, output: "gui/501 = {\nservices = {\n 246 - dev.test.agent\n 0 (pe) dev.test.idle\n}\n}")
        }
        return CommandResult(status: 0, output: "")
    }
}

private struct Fixture {
    let directory: URL
    let service: LaunchdService
    let runner: MockRunner

    init(failing: Bool = false, writable: Bool = true) throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "LaunchDeckTests-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        runner = MockRunner(failing: failing)
        service = LaunchdService(
            scopes: [JobScope(id: "user", name: "用户任务", directory: directory, domain: "gui/501", writable: writable)],
            runner: runner)
    }
    func clean() { try? FileManager.default.removeItem(at: directory) }
    func create() async throws -> Job {
        let source = LaunchdService.template.replacingOccurrences(of: "dev.launchdeck.example", with: "dev.test.agent")
        _ = try await service.create(source: source)
        return try #require(await service.snapshot().jobs.first)
    }
}

@Test func domainParserIgnoresOtherSections() {
    let text = """
        gui/501 = {
            services = {
                246 - dev.running
                0 (pe) dev.idle
            }
            endpoints = {
                5 - dev.fake
            }
        }
        """
    let entries = LaunchctlParser.services(text)
    #expect(entries["dev.running"]?.pid == 246)
    #expect(entries["dev.idle"]?.loaded == true)
    #expect(entries["dev.fake"] == nil)
}

@Test func disabledOverrideFalseIsPreserved() async throws {
    let fixture = try Fixture()
    defer { fixture.clean() }
    let job = try await fixture.create()
    let document = try PlistDocument(data: job.originalData)
    var values = document.values
    values["Disabled"] = true
    try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0).write(to: job.url)
    let snapshot = await fixture.service.snapshot()
    let updated = try #require(snapshot.jobs.first)
    #expect(updated.pid == 246)
    #expect(updated.loaded)
    #expect(!updated.disabled)
    #expect(updated.status == .running)
    #expect(snapshot.warnings.isEmpty)
}

@Test func actionArgumentsArePassedWithoutShell() async throws {
    let fixture = try Fixture()
    defer { fixture.clean() }
    let job = try await fixture.create()
    #expect(JobAction.load.arguments(for: job) == ["bootstrap", "gui/501", job.url.path])
    #expect(JobAction.start.arguments(for: job) == ["kickstart", job.serviceTarget])
    #expect(JobAction.restart.arguments(for: job) == ["kickstart", "-k", job.serviceTarget])
    #expect(JobAction.stop.arguments(for: job) == ["kill", "SIGTERM", job.serviceTarget])
    #expect(JobAction.unload.arguments(for: job) == ["bootout", job.serviceTarget])
    #expect(JobAction.enable.arguments(for: job) == ["enable", job.serviceTarget])
    #expect(JobAction.disable.arguments(for: job) == ["disable", job.serviceTarget])
    try await fixture.service.perform(.stop, on: job)
    #expect(fixture.runner.calls.last == ["kill", "SIGTERM", "gui/501/dev.test.agent"])
}

@Test func savesPreserveFieldsAndBackupOriginal() async throws {
    let fixture = try Fixture()
    defer { fixture.clean() }
    var values = try PlistDocument(data: Data(LaunchdService.template.utf8)).values
    values["Label"] = "dev.test.agent"
    values["KeepAlive"] = ["SuccessfulExit": false]
    values["EnvironmentVariables"] = ["LANG": "zh_CN.UTF-8"]
    values["UnknownData"] = Data([0, 1, 2, 255])
    values["UnknownDate"] = Date(timeIntervalSince1970: 1_700_000_000)
    let original = try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
    let url = fixture.directory.appending(path: "dev.test.agent.plist")
    try original.write(to: url)
    let job = try #require(await fixture.service.snapshot().jobs.first)
    values["WorkingDirectory"] = "/tmp"
    let edited = try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)
    try await fixture.service.save(job, source: String(decoding: edited, as: UTF8.self))
    let backup = try Data(contentsOf: URL(filePath: url.path + ".launchdeck-backup"))
    #expect(backup == original)
    let saved = try PlistDocument(data: Data(contentsOf: url))
    #expect(NSDictionary(dictionary: saved.values).isEqual(to: values))
}

@Test func duplicateAndLabelTraversalAreRejected() async throws {
    let fixture = try Fixture()
    defer { fixture.clean() }
    let job = try await fixture.create()
    await #expect(throws: (any Error).self) { try await fixture.service.create(source: job.xml) }
    for label in ["", "../outside", "bad/label", "bad\nlabel", ".", ".."] {
        let source = LaunchdService.template.replacingOccurrences(of: "dev.launchdeck.example", with: label)
        await #expect(throws: (any Error).self) { try await fixture.service.create(source: source) }
    }
    #expect(try Data(contentsOf: job.url) == job.originalData)
}

@Test func externalChangesAreNeverOverwritten() async throws {
    let fixture = try Fixture()
    defer { fixture.clean() }
    let job = try await fixture.create()
    let changed = Data(job.xml.replacingOccurrences(of: "LaunchDeck is ready", with: "external change").utf8)
    try changed.write(to: job.url)
    await #expect(throws: (any Error).self) { try await fixture.service.save(job, source: job.xml) }
    #expect(try Data(contentsOf: job.url) == changed)
}

@Test func readOnlyTasksAndSymlinksCannotBeChanged() async throws {
    let fixture = try Fixture()
    defer { fixture.clean() }
    let job = try await fixture.create()
    let readOnly = LaunchdService(
        scopes: [JobScope(id: "user", name: "只读", directory: fixture.directory, domain: "gui/501", writable: false)],
        runner: fixture.runner)
    await #expect(throws: (any Error).self) { try await readOnly.perform(.stop, on: job) }
    await #expect(throws: (any Error).self) { try await readOnly.save(job, source: job.xml) }
    let link = fixture.directory.appending(path: "link.plist")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: job.url)
    let linkedSnapshot = await fixture.service.snapshot()
    let linked = try #require(linkedSnapshot.jobs.first { $0.url.lastPathComponent == link.lastPathComponent })
    #expect(!linked.writable)
    await #expect(throws: (any Error).self) { try await fixture.service.save(linked, source: job.xml) }
    await #expect(throws: (any Error).self) { try await fixture.service.perform(.stop, on: linked) }
}

@Test func unknownRuntimeDoesNotPretendTaskIsUnloaded() async throws {
    let fixture = try Fixture(failing: true)
    defer { fixture.clean() }
    let job = try await fixture.create()
    #expect(job.status == .unknown)
    #expect(!JobAction.load.isAvailable(for: job))
    #expect(!JobAction.disable.isAvailable(for: job))
    let snapshot = await fixture.service.snapshot()
    #expect(snapshot.warnings.count == 2)
}

@Test func logReaderOnlyReadsFileTail() async throws {
    let fixture = try Fixture()
    defer { fixture.clean() }
    let url = fixture.directory.appending(path: "output.log")
    try Data((String(repeating: "a", count: 100000) + "end").utf8).write(to: url)
    let text = try await fixture.service.readLog(path: url.path)
    #expect(text.utf8.count == 65536)
    #expect(text.hasSuffix("end"))
    await #expect(throws: (any Error).self) { try await fixture.service.readLog(path: fixture.directory.path) }
}

@Test func validationCatchesMissingProgramAndRelativeLogPaths() async throws {
    let service = LaunchdService()
    for values: [String: Any] in [
        ["Label": "dev.invalid"],
        ["Label": "dev.invalid", "ProgramArguments": "not an array"],
        ["Label": "dev.invalid", "Program": "/bin/true", "StandardOutPath": "~/out.log"],
    ] {
        let data = try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)
        let source = String(decoding: data, as: UTF8.self)
        await #expect(throws: (any Error).self) { try await service.validate(source: source) }
    }
}
