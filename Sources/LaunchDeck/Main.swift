import Foundation
import LaunchDeckCore
import SwiftUI

@main
enum LaunchDeckMain {
    @MainActor static func main() {
        if CommandLine.arguments.contains("--check") {
            Task {
                let snapshot = await LaunchdService().snapshot()
                struct Report: Encodable {
                    let implementation = "Swift / SwiftUI"
                    let jobs: Int
                    let running: Int
                    let invalidConfigurations: Int
                    let warnings: [String]
                    let checkedAt: Date
                }
                let report = Report(
                    jobs: snapshot.jobs.count,
                    running: snapshot.jobs.filter { $0.pid > 0 }.count,
                    invalidConfigurations: snapshot.jobs.filter { $0.problem != nil }.count,
                    warnings: snapshot.warnings, checkedAt: snapshot.date
                )
                do {
                    let encoder = JSONEncoder()
                    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                    encoder.dateEncodingStrategy = .iso8601
                    print(String(decoding: try encoder.encode(report), as: UTF8.self))
                    exit(snapshot.warnings.isEmpty ? 0 : 1)
                } catch {
                    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                    exit(1)
                }
            }
            dispatchMain()
        } else {
            LaunchDeckApp.main()
        }
    }
}
