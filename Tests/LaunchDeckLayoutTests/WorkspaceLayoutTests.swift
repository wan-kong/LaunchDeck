import AppKit
import SwiftUI
import Testing

@testable import LaunchDeck

#if DEBUG
    @Suite(.serialized)
    @MainActor
    struct WorkspaceLayoutTests {
        private final class Frames {
            var values: [String: CGRect] = [:]
            func record(_ values: [String: CGRect]) { self.values = values }
        }
        private struct Sample: Identifiable {
            let id = "sample"
            let label = "dev.sample.agent"
        }

        private struct Fixture: View {
            let frames: Frames
            var body: some View {
                VStack(spacing: 0) {
                    WorkspaceHeader(title: "用户任务", count: 10, filter: .constant(.all))
                    Divider()
                    Table([Sample()]) {
                        TableColumn("任务标识") { Text($0.label) }
                    }.tableStyle(.inset(alternatesRowBackgrounds: true))
                }.overlayPreferenceValue(WorkspaceAlignmentKey.self) { anchors in
                    GeometryReader { geometry in
                        let _ = frames.record(anchors.mapValues { geometry[$0] })
                        Color.clear.allowsHitTesting(false)
                    }
                }
            }
        }

        @Test(arguments: [480.0, 700.0, 1000.0])
        func headerAndFilterAlignWithNativeTable(width: Double) throws {
            // This CLI test lays out an offscreen window; it never opens a window or drives UI input.
            NSApplication.shared.setActivationPolicy(.prohibited)
            let frames = Frames()
            let controller = NSHostingController(rootView: Fixture(frames: frames))
            let window = NSWindow(contentViewController: controller)
            window.setContentSize(NSSize(width: width, height: 400))
            let root = try #require(window.contentView)
            root.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            defer { window.orderOut(nil) }

            func findTable(_ view: NSView) -> NSTableView? {
                if let table = view as? NSTableView { return table }
                return view.subviews.lazy.compactMap { findTable($0) }.first
            }
            let table = try #require(findTable(root))
            let cell = try #require(table.view(atColumn: 0, row: 0, makeIfNecessary: true))
            let firstColumnX = cell.convert(cell.bounds, to: nil).minX
            #expect(abs(firstColumnX - WorkspaceLayout.leading) < 0.5)

            for identifier in ["workspace-title", "workspace-count", "workspace-filter-label"] {
                let frame = try #require(frames.values[identifier])
                #expect(abs(frame.minX - firstColumnX) < 0.5, "\(identifier) must share the table's leading edge")
            }
        }
    }
#endif
