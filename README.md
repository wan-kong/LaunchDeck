# LaunchDeck

使用 **Swift 6 + SwiftUI + AppKit** 构建的 macOS launchd 管理客户端。采用系统侧栏、可排序表格、工具栏、可收起的检查器、分组表单和设置窗口，跟随 macOS 的字体、强调色与浅色/深色外观。

当前实现位于 `feat/swiftui-native` 分支。原 Go + MyGO 原型保留在 `main`，Swift 版本没有 Go、WebView 或第三方运行时依赖。

## 环境与运行

需要 macOS 14 或更新版本，以及支持 Swift 6.2 的 Xcode/Command Line Tools。在 Xcode 中打开 `Package.swift`，选择 LaunchDeck scheme 即可运行。

```sh
make dev
```

## CLI 检查与打包

```sh
make check
make build
```

`make check` 包含 Swift 格式 lint、将警告视为错误的构建、Swift Testing 并行测试，以及真实系统的只读检查。不使用 Playwright 或其他浏览器自动化。

```sh
swift run LaunchDeck --check
build/swift/LaunchDeck.app/Contents/MacOS/LaunchDeck --check
```

只读检查输出任务总数、运行数、配置错误数和读取警告，不打开窗口、不执行服务写操作，也不打印任务参数或环境变量。已有损坏的 plist、失效的符号链接会计入配置错误；运行域无法读取时会单独警告。

`make build` 生成适用于本机 Apple Silicon 的应用：

- `build/swift/LaunchDeck.app`
- `build/swift/LaunchDeck-0.2.0-arm64.dmg`

应用包使用本地 ad hoc 签名，适合本机运行；尚未进行 Developer ID 签名及 Apple 公证。

## 功能

- 用户、共享及系统任务分组，显示真实任务数量。
- 搜索任务标识、执行命令和路径；按运行状态过滤；按表头排序。
- 读取真实 PID、加载状态及 launchctl 的禁用覆盖设置；读取失败时显示“状态未知”，禁用写操作。
- 用户 LaunchAgent 的加载、卸载、启动、停止、重启、启用与禁用；中断性操作显示确认。
- 新建任务、导入 XML 或二进制 plist、原生文本编辑、格式与必填字段校验、导出。
- 保存前备份为 `<原路径>.launchdeck-backup`，保留未知 plist 字段；检测并拒绝覆盖外部修改。
- 查看标准输出或标准错误的最后 64 KiB，读取任务的 `launchctl print` 诊断。
- Finder 定位、原生打开/保存对话框、系统撤销、复制粘贴、查找。
- 默认每 10 秒静默刷新，在设置中可关闭或调整；保留搜索、筛选与当前选择。

快捷键：⌘N 新建、⌘O 导入、⌘R 刷新、⌘E 编辑、⌘⇧R 在 Finder 中显示、⌥⌘I 切换检查器、⌘, 设置。在配置编辑器中可用 ⌘S 保存，Esc 取消；放弃未保存修改前会确认。

## 任务操作语义

创建和导入只写入 `~/Library/LaunchAgents`，**不会自动加载或执行**。模板中的 `ProgramArguments` 可替换为实际程序和参数，每个参数独立占一项，应用不会经过 shell 执行它们。launchd 不会展开 `~`，目录及日志路径需使用绝对路径。

加载将任务注册到当前用户的 GUI 域，启动运行已加载任务。停止发送 SIGTERM，KeepAlive 或其他触发条件可能使进程再次运行；卸载则将任务移出当前域并保留配置。禁用只影响后续加载，不会停止当前进程。

保存配置不会改变已加载服务，需要卸载并重新加载才能生效。备份保存的是上次修改前的原始文件，包括二进制 plist。

## 范围

当前只管理用户 LaunchAgents，系统和共享任务只读，并在服务层再次校验文件路径与权限。符号链接任务不可写。未实现提权 helper、系统任务编辑、删除任务、统一日志数据库或没有对应 plist 的动态服务。

测试仅向临时目录写文件；服务操作由命令替身验证，不会启动、停止或修改本机现有服务。界面采用系统组件，CLI 通过不代表完成了 GUI 交互验收。

## 结构

```text
Package.swift                 Swift Package，可直接由 Xcode 打开
Sources/LaunchDeck/           SwiftUI 界面、状态模型及 AppKit 文本编辑器
Sources/LaunchDeckCore/       launchctl、plist、文件与日志管理 actor
Tests/LaunchDeckCoreTests/    服务、配置和路径边界测试
resources/                   应用图标、Info.plist
scripts/build.sh             编译、应用包、签名及 DMG 打包
```
