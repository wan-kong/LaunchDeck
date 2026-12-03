import SwiftUI

private struct SaveConfigurationKey: FocusedValueKey {
    typealias Value = () -> Void
}

extension FocusedValues {
    var saveConfiguration: (() -> Void)? {
        get { self[SaveConfigurationKey.self] }
        set { self[SaveConfigurationKey.self] = newValue }
    }
}

struct SaveConfigurationCommands: Commands {
    @FocusedValue(\.saveConfiguration) private var save

    var body: some Commands {
        CommandGroup(replacing: .saveItem) {
            Button("保存配置") { save?() }
                .keyboardShortcut("s")
                .disabled(save == nil)
        }
    }
}
