# LaunchDeck

使用 Go + [MyGO Native UI](https://mygo.egoist.dev/docs/ui) 构建的 macOS launchd 管理客户端。界面由 MyGO 直接绘制，原生菜单栏、文件选择器、保存对话框和确认 sheet 使用系统 API，不依赖 WebView 或前端工具链。

## 开发与运行

需要 macOS、Go 1.27.3 或更新版本。MyGO 固定为 v0.11.1。

```sh
go mod download
make dev
```

也可以使用 `go run .` 直接启动。`make dev` 会生成开发用 .app，并在 Go 文件修改后重新构建。

## 检查与打包

```sh
make check         # gofmt、go vet、MyGO 生命周期检查、带 race 检查的 Go 测试
go run . --check   # 只读扫描本机，输出任务数与读取警告，不打开窗口
make build         # 生成 build/darwin-arm64/LaunchDeck.app 与 DMG
```

验证全部通过 CLI 执行，不使用浏览器自动化。测试的任务写入只发生在临时目录，launchctl 写操作使用替身校验参数，不操作已有服务。`--check` 会真实读取本机的 plist 和 launchctl 状态，只输出汇总，不输出环境变量与命令内容。

## 已实现

- 按来源查看用户、共享及 macOS 系统任务。
- 按标识、执行命令和路径搜索，筛选运行中、未运行、已禁用任务。
- 读取真实 PID、加载状态和 launchctl 的禁用覆盖设置。
- 用户 LaunchAgent 的加载、卸载、启动、停止、重启、启用与禁用。
- 创建或导入 XML、二进制 plist，以 XML 代码编辑器查看和编辑配置；保留未知字段。
- 保存时备份为原路径加 `.launchdeck-backup`，并检测编辑期间的外部配置变更。
- 导出配置、在 Finder 中定位文件。
- 查看标准输出、标准错误的最后 64 KiB，读取完整任务的 `launchctl print` 诊断。
- 原生菜单和快捷键：⌘N 新建、⌘O 导入、⌘R 刷新、⌘E 编辑、⌘⇧R 定位，编辑窗口支持 ⌘S 保存。
- 跟随系统浅色/深色主题，列表支持键盘选择，窗口大小由系统保存。

## 操作语义

新建或导入只写入 `~/Library/LaunchAgents`，不会自动加载或执行。新建模板使用 `/usr/bin/say`，可将 `ProgramArguments` 改成实际程序和参数，每个参数独立放在数组中，不经过 shell。

**加载**将配置注册到当前用户的 GUI 域；**启动**运行已加载的任务；**重启**终止当前进程并再次运行；**停止**发送 SIGTERM，KeepAlive 或其他触发条件可能使它再次运行。要移出当前域，使用**卸载**。**禁用**影响后续加载，不会停止当前进程。

配置保存不会改变已加载服务，需卸载后重新加载才能使用新配置。停止、重启、卸载、禁用有系统确认对话框。

当前版本仅允许管理当前用户目录内的 LaunchAgents。`/Library` 和 `/System/Library` 下的任务只读，未实现提权 helper、系统任务编辑、删除任务、自动刷新及开机启动。列表基于 plist 文件，不包含没有对应 plist 的动态注册服务。日志只读取配置的文件路径，不包含统一日志数据库。

## 项目结构

```text
main.go                   应用入口与只读检查
app.go                    界面状态、后台工作、原生菜单和对话框
view.go                   来源侧栏、任务列表、详情与状态栏
editor.go                 独立配置编辑窗口、备份保存
internal/launchd/          plist、launchctl、作用域和日志读取
mygo.json                 应用打包配置
resources/                应用图标
```
