import Foundation

// Property-list objects stay local to the service actor. Only Data and typed Job metadata cross actors.
struct PlistDocument {
    let values: [String: Any]

    init(data: Data) throws {
        let object = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        guard let values = object as? [String: Any] else {
            throw LaunchDeckError("plist 的顶层必须是字典。")
        }
        self.values = values
    }

    var label: String {
        get throws {
            guard let label = values["Label"] as? String,
                !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                label != ".", label != "..",
                label.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:\0\r\n")) == nil
            else { throw LaunchDeckError("Label 必须是有效的非空任务标识，不能包含路径分隔符或换行。") }
            return label
        }
    }

    var xmlData: Data {
        get throws { try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0) }
    }
    var xml: String { get throws { String(decoding: try xmlData, as: UTF8.self) } }
    func string(_ key: String) -> String { values[key] as? String ?? "" }
    var command: String {
        let args = values["ProgramArguments"] as? [String] ?? []
        return args.isEmpty
            ? string("Program") : args.map { $0.contains(" ") ? String(reflecting: $0) : $0 }.joined(separator: " ")
    }
    var triggers: String {
        var result: [String] = []
        if values["RunAtLoad"] as? Bool == true { result.append("加载时运行") }
        if values["KeepAlive"] as? Bool == true || values["KeepAlive"] is [String: Any] { result.append("保持运行") }
        if let interval = values["StartInterval"] as? Int { result.append("每 \(interval) 秒") }
        if values["StartCalendarInterval"] != nil { result.append("日历计划") }
        if values["WatchPaths"] != nil { result.append("文件变化") }
        if values["QueueDirectories"] != nil { result.append("队列目录") }
        return result.isEmpty ? "按需运行" : result.joined(separator: "、")
    }
    func validateForSaving() throws {
        _ = try label
        if let args = values["ProgramArguments"], !(args is [String]) {
            throw LaunchDeckError("ProgramArguments 必须是字符串数组，每个参数单独占一项。")
        }
        let args = values["ProgramArguments"] as? [String] ?? []
        guard !string("Program").isEmpty || !string("BundleProgram").isEmpty || !(args.first ?? "").isEmpty else {
            throw LaunchDeckError("请设置 Program 或非空的 ProgramArguments。")
        }
        for key in ["WorkingDirectory", "StandardOutPath", "StandardErrorPath"] {
            if let value = values[key], !(value is String) { throw LaunchDeckError("\(key) 必须是字符串。") }
            let value = string(key)
            if !value.isEmpty, !value.hasPrefix("/") { throw LaunchDeckError("\(key) 必须使用绝对路径，launchd 不会展开 ~。") }
        }
    }
}
