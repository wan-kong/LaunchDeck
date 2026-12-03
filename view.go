package main

import (
	"fmt"
	"strings"

	"launchdeck/internal/launchd"

	"github.com/egoist/mygo"
	"github.com/egoist/mygo/ui"
)

func (a *application) view(c *ui.Context) {
	t := *c.Theme()
	t.FontSize = 13
	t.Spacing = 4
	t.Radius = 6
	c.SetTheme(&t)
	ui.Column(c).Fill().Children(func() {
		ui.Row(c).Grow(1).MinHeight(0).AlignItems(ui.Stretch).Children(func() {
			a.sidebar(c)
			ui.Divider(c)
			ui.Column(c).Grow(1).MinWidth(0).Children(func() {
				a.toolbar(c)
				ui.Divider(c)
				ui.Split(c, &a.split, func() { a.taskList(c) }, func() { a.detail(c) }).Grow(1).FillWidth().SplitLimits(ui.SplitLimits{FirstMin: 350, SecondMin: 330})
			})
		})
		ui.Divider(c)
		ui.Row(c).Height(30).PaddingX(14).Gap(8).Background(t.Surface).Children(func() {
			if a.busy {
				ui.Spinner(c).Size(12, 12)
			}
			ui.Text(c, a.message).FontSize(11).Grow(1).SingleLine()
			if !a.updated.IsZero() {
				ui.Text(c, "更新于 "+a.updated.Format("15:04:05")).FontSize(11).TextColor(t.TextMuted)
			}
		})
	})
}
func (a *application) sidebar(c *ui.Context) {
	t := c.Theme()
	ui.Column(c).Width(184).Background(t.Surface).Children(func() {
		ui.Column(c).Padding(18, 16).Gap(5).Children(func() {
			ui.Text(c, "LaunchDeck").FontSize(19).Bold()
			ui.Text(c, "本机服务管理").FontSize(11).TextColor(t.TextMuted)
		})
		if ui.Sidebar(c, &a.scope, func() {
			ui.SidebarSection(c, "资料库", nil, func() { a.sourceItem(c, "all", "全部任务"); a.sourceItem(c, "user", "用户任务") })
			ui.SidebarSection(c, "共享", nil, func() { a.sourceItem(c, "agents", "共享代理"); a.sourceItem(c, "daemons", "后台守护进程") })
			ui.SidebarSection(c, "macOS", nil, func() {
				a.sourceItem(c, "apple-agents", "系统代理")
				a.sourceItem(c, "apple-daemons", "系统守护进程")
			})
		}).FillWidth().Grow(1).Changed() {
			a.rebuild()
		}
		ui.Column(c).Padding(16).Gap(6).Children(func() {
			ui.Text(c, "用户任务可管理").FontSize(11).TextColor(t.TextMuted)
			ui.Text(c, "系统与共享任务只读").FontSize(11).TextColor(t.TextMuted)
			ui.Button(c, "导入 plist…").FillWidth().OnClick(a.importJob)
		})
	})
}
func (a *application) sourceItem(c *ui.Context, id, label string) {
	count := 0
	for _, j := range a.jobs {
		if id == "all" || j.Scope == id {
			count++
		}
	}
	ui.SidebarItem(c, id, nil, label).Children(func() { ui.Badge(c, fmt.Sprint(count)) })
}
func (a *application) toolbar(c *ui.Context) {
	title := "全部任务"
	for _, s := range a.service.Scopes {
		if s.ID == a.scope {
			title = s.Name
		}
	}
	ui.Row(c).Padding(14, 16).Gap(10).Children(func() {
		ui.Text(c, title).FontSize(17).Bold().Grow(1)
		ui.Button(c, "刷新").Disabled(a.busy).Tooltip("⌘R").OnClick(a.refresh)
		ui.PrimaryButton(c, "新建任务…").Tooltip("⌘N").OnClick(func() { a.openEditor(nil, "") })
	})
	if a.failure != "" {
		ui.Row(c).Padding(10, 16).Gap(8).Background(c.Theme().Danger.Alpha(.08)).Children(func() {
			ui.Text(c, a.failure).TextColor(c.Theme().Danger).Grow(1).MaxHeight(100)
			ui.Button(c, "关闭").OnClick(func() { a.failure = "" })
		})
	}
	if len(a.warnings) > 0 {
		ui.Button(c, fmt.Sprintf("%d 项读取提示 · 查看详情", len(a.warnings))).Margin(0, 16, 10, 16).OnClick(func() {
			go mygo.Dialog.Message(mygo.MessageOptions{Parent: a.win, Type: mygo.MessageWarning, Message: "部分数据未能读取", Detail: strings.Join(a.warnings, "\n\n"), Buttons: []string{"好"}})
		})
	}
}
func (a *application) taskList(c *ui.Context) {
	ui.Column(c).Fill().Children(func() {
		ui.Column(c).Padding(12).Gap(10).Children(func() {
			if ui.SearchField(c, &a.query).Placeholder("搜索任务、命令或路径").Label("搜索任务").FillWidth().Changed() {
				a.rebuild()
			}
			if ui.Segmented(c, &a.filter, "全部", "运行中", "未运行", "已禁用").FillWidth().Changed() {
				a.rebuild()
			}
		})
		if len(a.visible) == 0 {
			ui.Column(c).Grow(1).FillWidth().Center().Padding(24).Gap(10).Children(func() {
				title, desc := "没有匹配的任务", "试试其他关键词或状态筛选。"
				if a.busy {
					title, desc = "正在读取任务…", "从本机 LaunchAgents 与 LaunchDaemons 目录读取。"
				} else if a.query == "" && a.filter == 0 {
					title, desc = "这里还没有任务", "新建任务，或导入已有的 plist 配置。"
				}
				ui.Text(c, title).FontSize(16).Bold()
				ui.Text(c, desc).TextColor(c.Theme().TextMuted)
			})
		} else {
			a.list.Selected = &a.selected
			a.list.Key = func(i int) any { return a.visible[i].Path }
			a.list.Label = func(i int) string { return a.visible[i].Label }
			cols := []ui.TableColumn{{Title: "任务标识", MinWidth: 200}, {Title: "状态", Width: 88}, {Title: "PID", Width: 60, Align: ui.End}}
			ui.Table(c, &a.list, cols, len(a.visible), func(row, col int) {
				j := a.visible[row]
				switch col {
				case 0:
					ui.Text(c, j.Label).SingleLine().Tooltip(j.Label + "\n" + j.Path)
				case 1:
					ui.Text(c, j.Status()).SingleLine()
				case 2:
					pid := "–"
					if j.PID > 0 {
						pid = fmt.Sprint(j.PID)
					}
					ui.Text(c, pid).FontFeatures("tnum").SingleLine()
				}
			}).Grow(1).FillWidth().Label("任务列表")
			if j, ok := a.current(); ok {
				a.selectedPath = j.Path
			}
		}
		ui.Row(c).Padding(10, 12).Children(func() {
			ui.Text(c, fmt.Sprintf("%d 个任务", len(a.visible))).FontSize(11).TextColor(c.Theme().TextMuted)
		})
	})
}
func (a *application) detail(c *ui.Context) {
	ui.Column(c).Fill().Background(c.Theme().Background).Children(func() {
		j, ok := a.current()
		if !ok {
			ui.Column(c).Fill().Center().Children(func() { ui.Text(c, "选择任务以查看详情").TextColor(c.Theme().TextMuted) })
			return
		}
		ui.Column(c).Padding(18).Gap(9).Children(func() {
			ui.Text(c, j.Label).FontSize(17).Bold()
			ui.Row(c).Gap(8).Children(func() {
				color := c.Theme().TextMuted
				if j.PID > 0 {
					color = c.Theme().Success
				}
				if j.Problem != "" {
					color = c.Theme().Danger
				}
				ui.Text(c, "● "+j.Status()).TextColor(color)
				ui.Spacer(c)
				if !j.Writable {
					ui.Badge(c, "只读")
				}
			})
			ui.Row(c).Gap(6).Wrap().Children(func() {
				disabled := a.busy || !j.Writable || j.Problem != ""
				if !j.Loaded {
					ui.PrimaryButton(c, "加载").Disabled(disabled || j.Disabled).OnClick(func() { a.operate(j, "load") })
				} else {
					ui.PrimaryButton(c, "启动").Disabled(disabled || j.PID > 0 || j.Disabled).OnClick(func() { a.operate(j, "start") })
					ui.Button(c, "停止").Disabled(disabled || j.PID == 0).OnClick(func() { a.operate(j, "stop") })
					ui.Button(c, "重启").Disabled(disabled || j.Disabled).OnClick(func() { a.operate(j, "restart") })
					ui.Button(c, "卸载").Disabled(disabled).OnClick(func() { a.operate(j, "unload") })
				}
				label, action := "禁用", "disable"
				if j.Disabled {
					label, action = "启用", "enable"
				}
				ui.Button(c, label).Disabled(disabled).OnClick(func() { a.operate(j, action) })
			})
		})
		ui.Tabs(c, &a.tab, "概览", "配置", "日志", "诊断").FillWidth()
		if a.tab == 0 {
			a.overview(c, j)
		} else {
			if a.win != nil {
				a.readDetail(j)
			}
			ui.Row(c).Padding(10, 14).Gap(6).Wrap().Children(func() {
				if a.tab == 1 {
					ui.Button(c, "编辑配置…").Disabled(!j.Writable || a.busy).OnClick(func() { a.openEditor(&j, "") })
					ui.Button(c, "导出…").OnClick(func() { a.exportJob(j) })
				} else if a.tab == 2 {
					ui.Segmented(c, &a.logKind, "标准输出", "标准错误")
				}
				ui.Spacer(c)
				ui.Button(c, "重新读取").Disabled(a.detailLoading).OnClick(func() { a.detailPath = "" })
			})
			if a.detailLoading {
				ui.Text(c, "正在读取…").Padding(14)
			} else {
				ui.TextArea(c.Key(a.detailPath), &a.detailText).ReadOnly(true).Font("Menlo").FontSize(11).Grow(1).FillWidth().Label("详情内容")
			}
		}
	})
}
func (a *application) overview(c *ui.Context, j launchd.Job) {
	ui.Scroll(c).Grow(1).FillWidth().Children(func() {
		ui.Column(c).Padding(18).Gap(18).Children(func() {
			if j.Problem != "" {
				ui.Text(c, j.Problem).TextColor(c.Theme().Danger)
			}
			field(c, "执行命令", j.Command())
			field(c, "触发条件", j.Trigger())
			field(c, "运行域", j.Domain)
			if j.Disabled {
				field(c, "加载设置", "已禁用；当前运行的进程不会因此停止")
			}
			field(c, "配置文件", j.Path)
			ui.Button(c, "在 Finder 中显示").OnClick(func() { mygo.Shell.ShowItemInFolder(j.Path) })
			if path := j.String("WorkingDirectory"); path != "" {
				field(c, "工作目录", path)
			}
			if path := j.String("StandardOutPath"); path != "" {
				field(c, "标准输出", path)
			}
			if path := j.String("StandardErrorPath"); path != "" {
				field(c, "标准错误", path)
			}
			ui.Divider(c)
			ui.Text(c, "等待触发表示任务已加载，但当前没有运行进程。禁用只影响后续加载，停止操作不会清除 KeepAlive 或定时触发条件。").FontSize(11).TextColor(c.Theme().TextMuted)
		})
	})
}
func field(c *ui.Context, label, value string) {
	if value == "" {
		value = "未配置"
	}
	ui.Column(c).Gap(5).Children(func() { ui.Text(c, label).FontSize(11).TextColor(c.Theme().TextMuted); ui.Text(c, value).Selectable() })
}
