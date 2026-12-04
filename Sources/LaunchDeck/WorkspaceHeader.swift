import SwiftUI

enum WorkspaceLayout {
    // Matches the native inset table's first-column content edge.
    static let leading: CGFloat = 16
}

struct WorkspaceHeader: View {
    @Binding var filter: StatusFilter

    var body: some View {
        HStack(spacing: 10) {
            Text("任务状态").workspaceAlignmentAnchor("workspace-filter-label")
            Picker("任务状态", selection: $filter) {
                ForEach(StatusFilter.allCases) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(maxWidth: 340)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, WorkspaceLayout.leading)
        .padding(.vertical, 10)
        .background(.bar)
    }
}

#if DEBUG
    struct WorkspaceAlignmentKey: PreferenceKey {
        static var defaultValue: [String: Anchor<CGRect>] { [:] }
        static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
            value.merge(nextValue(), uniquingKeysWith: { _, new in new })
        }
    }
#endif

extension View {
    @ViewBuilder fileprivate func workspaceAlignmentAnchor(_ identifier: String) -> some View {
        #if DEBUG
            anchorPreference(key: WorkspaceAlignmentKey.self, value: .bounds) { [identifier: $0] }
        #else
            self
        #endif
    }
}
