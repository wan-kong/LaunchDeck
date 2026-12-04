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
                    WorkspaceHeader(filter: .constant(.all))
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

            let frame = try #require(frames.values["workspace-filter-picker"])
            let expectedTrailing = width - WorkspaceLayout.leading
            #expect(
                abs(frame.maxX - expectedTrailing) < 0.5,
                "workspace-filter-picker must align with the trailing edge (\(expectedTrailing), got \(frame.maxX))"
            )
        }
        private struct SplitFixture: View {
            @State var selection: String? = "user"
            @State var showInspector: Bool
            @State var search = ""

            var body: some View {
                NavigationSplitView {
                    List(selection: $selection) {
                        Text("用户任务").tag("user")
                    }
                    .listStyle(.sidebar)
                    .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 280)
                } detail: {
                    VStack(spacing: 0) {
                        WorkspaceHeader(filter: .constant(.all))
                        Divider()
                        Table([Sample()]) {
                            TableColumn("任务标识") { Text($0.label) }
                        }.tableStyle(.inset(alternatesRowBackgrounds: true))
                    }
                    .navigationTitle("用户任务")
                    .navigationSubtitle("10 个任务")
                    .navigationSplitViewColumnWidth(min: 420, ideal: 600)
                }
                .navigationSplitViewStyle(.balanced)
                .inspector(isPresented: $showInspector) {
                    Text("检查器")
                        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                        .inspectorColumnWidth(min: 300, ideal: 380, max: 900)
                }
                .searchable(text: $search, placement: .toolbar)
                .toolbar {
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button("启动") {}
                    }
                }
            }
        }

        @Test(arguments: [false, true])
        func sidebarDividerAlignsWithTitlebar(showInspector: Bool) throws {
            NSApplication.shared.setActivationPolicy(.prohibited)
            let controller = NSHostingController(rootView: SplitFixture(showInspector: showInspector))
            let window = NSWindow(contentViewController: controller)
            window.styleMask.insert(.fullSizeContentView)
            window.setContentSize(NSSize(width: 1000, height: 600))
            window.toolbarStyle = .unified
            window.isReleasedWhenClosed = false
            window.layoutIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
            defer {
                window.toolbar = nil
                window.orderOut(nil)
            }

            let root = try #require(window.contentView?.superview)
            func collect(_ view: NSView, matching name: String) -> [NSView] {
                var results: [NSView] = []
                if String(describing: type(of: view)) == name, !view.isHidden {
                    results.append(view)
                }
                for subview in view.subviews {
                    results.append(contentsOf: collect(subview, matching: name))
                }
                return results
            }

            let sidebarList = try #require(
                collect(root, matching: "SwiftUIOutlineListView").first
            )
            let sidebarRightEdge = sidebarList.convert(sidebarList.bounds, to: nil).maxX

            let detailTitlebarBackground = try #require(
                collect(root, matching: "NSTitlebarBackgroundView")
                    .filter { view in
                        let frame = view.convert(view.bounds, to: nil)
                        return frame.minX > 100 && frame.width > 100
                    }
                    .min {
                        $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX
                    }
            )
            let titlebarLeadingEdge = detailTitlebarBackground.convert(detailTitlebarBackground.bounds, to: nil).minX

            #expect(
                abs(titlebarLeadingEdge - sidebarRightEdge) < 0.5,
                "Detail titlebar background (\(titlebarLeadingEdge)) must align with sidebar right edge (\(sidebarRightEdge))"
            )

            let toolbarTitle = try #require(collect(root, matching: "NSToolbarTitleView").first)
            let toolbarTitleFrame = toolbarTitle.convert(toolbarTitle.bounds, to: nil)
            #expect(
                toolbarTitleFrame.minX >= sidebarRightEdge,
                "Group title (\(toolbarTitleFrame.minX)) must sit on the left of the detail toolbar after sidebar (\(sidebarRightEdge))"
            )

            if showInspector {
                func findSplitViews(_ view: NSView) -> [NSSplitView] {
                    var results: [NSSplitView] = []
                    if let splitView = view as? NSSplitView { results.append(splitView) }
                    for subview in view.subviews { results.append(contentsOf: findSplitViews(subview)) }
                    return results
                }
                let inspectorItem = try #require(
                    findSplitViews(root)
                        .compactMap { $0.delegate as? NSSplitViewController }
                        .flatMap(\.splitViewItems)
                        .first { $0.behavior == .inspector }
                )
                #expect(inspectorItem.minimumThickness == 300)
                #expect(inspectorItem.maximumThickness == 900)

                // Sweep the inspector divider across its full range to ensure no display-cycle constraint loop.
                if let inspectorSplitView = findSplitViews(root).first(where: {
                    ($0.delegate as? NSSplitViewController)?.splitViewItems.contains(where: {
                        $0.behavior == .inspector
                    })
                        == true
                }) {
                    for width in stride(from: 300.0, through: 900.0, by: 60.0) {
                        inspectorSplitView.setPosition(1000.0 - width, ofDividerAt: 0)
                        window.layoutIfNeeded()
                    }
                }
            }
        }
        private struct EmptyWorkspaceFixture: View {
            let frames: Frames
            let search: String

            var body: some View {
                VStack(spacing: 0) {
                    WorkspaceHeader(filter: .constant(.all))
                    Divider()
                    if !search.isEmpty {
                        ContentUnavailableView.search(text: search)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ContentUnavailableView {
                            Label("没有任务", systemImage: "tray")
                        } description: {
                            Text("此来源尚无 plist 任务。")
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    VStack(spacing: 0) {
                        Divider()
                        HStack {
                            Text("0 个任务")
                            Spacer()
                        }
                        .font(.caption)
                        .padding(.horizontal, WorkspaceLayout.leading)
                        .frame(height: 28)
                        .background(.bar)
                    }
                    .anchorPreference(key: WorkspaceAlignmentKey.self, value: .bounds) { ["status-bar": $0] }
                }
                .overlayPreferenceValue(WorkspaceAlignmentKey.self) { anchors in
                    GeometryReader { geometry in
                        let _ = frames.record(anchors.mapValues { geometry[$0] })
                        Color.clear.allowsHitTesting(false)
                    }
                }
            }
        }

        @Test(arguments: ["asds", ""])
        func emptyWorkspacePinsHeaderToTopAndStatusBarToBottom(search: String) throws {
            NSApplication.shared.setActivationPolicy(.prohibited)
            let frames = Frames()
            let controller = NSHostingController(rootView: EmptyWorkspaceFixture(frames: frames, search: search))
            let window = NSWindow(contentViewController: controller)
            let height: Double = 600
            window.setContentSize(NSSize(width: 800, height: height))
            let root = try #require(window.contentView)
            root.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            defer { window.orderOut(nil) }

            let filterFrame = try #require(frames.values["workspace-filter-picker"])
            let statusBarFrame = try #require(frames.values["status-bar"])
            #expect(
                filterFrame.minY < 30, "Filter header must stay pinned to top when empty (got y=\(filterFrame.minY))")
            #expect(
                abs(statusBarFrame.maxY - height) < 1.0,
                "Status bar must stay pinned to bottom when empty (got maxY=\(statusBarFrame.maxY), height=\(height))"
            )
        }
    }
#endif
