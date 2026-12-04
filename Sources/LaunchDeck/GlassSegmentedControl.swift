import SwiftUI

struct GlassSegmentedControl<Option: Hashable & Identifiable>: View {
    enum Size {
        case regular
        case small
    }

    let label: String
    let options: [Option]
    @Binding var selection: Option
    var size: Size = .regular
    var fillWidth = false
    let title: (Option) -> String

    @Namespace private var namespace

    var body: some View {
        GlassEffectContainer(spacing: 2) {
            HStack(spacing: 2) {
                ForEach(options) { option in
                    let selected = selection == option
                    Button {
                        withAnimation(.snappy(duration: 0.22)) {
                            selection = option
                        }
                    } label: {
                        Text(title(option))
                            .font(font(selected: selected))
                            .foregroundStyle(selected ? .primary : .secondary)
                            .lineLimit(1)
                            .frame(maxWidth: fillWidth ? .infinity : nil)
                            .padding(.horizontal, size == .small ? 10 : 12)
                            .padding(.vertical, size == .small ? 4 : 5)
                            .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .background {
                        if selected {
                            Capsule()
                                .fill(Color.accentColor.opacity(0.14))
                                .glassEffect(.regular.tint(.accentColor.opacity(0.22)).interactive(), in: .capsule)
                                .glassEffectID("selection", in: namespace)
                                .matchedGeometryEffect(id: "selection", in: namespace)
                        }
                    }
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(3)
            .glassEffect(.regular, in: .capsule)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }

    private func font(selected: Bool) -> Font {
        switch size {
        case .regular:
            .subheadline.weight(selected ? .semibold : .regular)
        case .small:
            .caption.weight(selected ? .semibold : .regular)
        }
    }
}
