import Darwin
import Foundation

public struct CommandResult: Sendable {
    public let status: Int32
    public let output: String
    public init(status: Int32, output: String) {
        self.status = status
        self.output = output
    }
}

public protocol CommandRunning: Sendable {
    func run(_ arguments: [String]) throws -> CommandResult
}

public struct LaunchctlRunner: CommandRunning {
    public init() {}
    public func run(_ arguments: [String]) throws -> CommandResult {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/launchctl")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        // Read before waiting, so a full pipe cannot deadlock launchctl.
        let timeout = DispatchWorkItem {
            if process.isRunning { process.terminate() }
        }
        let forceTimeout = DispatchWorkItem {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 15, execute: timeout)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 16, execute: forceTimeout)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timeout.cancel()
        forceTimeout.cancel()
        return CommandResult(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self))
    }
}

struct RuntimeEntry: Equatable, Sendable {
    var pid: Int
    var loaded: Bool
}

enum LaunchctlParser {
    static func services(_ text: String) -> [String: RuntimeEntry] {
        var inside = false
        var result: [String: RuntimeEntry] = [:]
        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line == "services = {" {
                inside = true
                continue
            }
            guard inside else { continue }
            if line == "}" { break }
            let fields = line.split(whereSeparator: \.isWhitespace)
            if fields.count == 3, let pid = Int(fields[0]) {
                result[String(fields[2])] = RuntimeEntry(pid: pid, loaded: true)
            }
        }
        return result
    }
    static func disabled(_ text: String) -> [String: Bool] {
        var result: [String: Bool] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.components(separatedBy: " => ")
            guard parts.count == 2 else { continue }
            let value = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
            guard value == "true" || value == "false" else { continue }
            result[parts[0].trimmingCharacters(in: CharacterSet(charactersIn: "\" \t"))] = value == "true"
        }
        return result
    }
}
