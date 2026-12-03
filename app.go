package main

import (
	"context"
	"fmt"
	"os"
	"strings"
	"time"

	"launchdeck/internal/launchd"

	"github.com/egoist/mygo"
	"github.com/egoist/mygo/ui"
)

type application struct {
	service                        *launchd.Service
	win                            *mygo.Window
	jobs, visible                  []launchd.Job
	scope, query, selectedPath     string
	selected, filter, tab, logKind int
	list                           ui.ListState
	split                          float32
	busy                           bool
	message, failure               string
	warnings                       []string
	updated                        time.Time
	detailPath, detailText         string
	detailLoading                  bool
	detailVersion                  uint64
	editors                        map[string]*mygo.Window
}

func newApplication(s *launchd.Service) *application {
	return &application{service: s, scope: "user", selected: -1, split: 530, message: "正在读取本机任务…", editors: map[string]*mygo.Window{}}
}
func (a *application) refresh() {
	if a.busy {
		return
	}
	a.busy = true
	a.failure = ""
	a.message = "正在刷新任务…"
	go func() {
		jobs, warnings := a.service.List(context.Background())
		a.win.Update(func() {
			a.jobs, a.warnings, a.busy, a.updated = jobs, warnings, false, time.Now()
			a.message = fmt.Sprintf("已读取 %d 个任务", len(jobs))
			if len(warnings) > 0 {
				a.message += fmt.Sprintf(" · %d 项读取提示", len(warnings))
			}
			a.detailPath = ""
			a.rebuild()
		})
	}()
}
func (a *application) rebuild() {
	a.visible = nil
	q := strings.ToLower(strings.TrimSpace(a.query))
	for _, j := range a.jobs {
		if a.scope != "all" && j.Scope != a.scope {
			continue
		}
		if a.filter == 1 && j.PID == 0 {
			continue
		}
		if a.filter == 2 && j.PID > 0 {
			continue
		}
		if a.filter == 3 && !j.Disabled {
			continue
		}
		if q != "" && !strings.Contains(strings.ToLower(j.Label+" "+j.Command()+" "+j.Path), q) {
			continue
		}
		a.visible = append(a.visible, j)
	}
	a.selected = -1
	for i, j := range a.visible {
		if j.Path == a.selectedPath {
			a.selected = i
			break
		}
	}
	if a.selected < 0 && len(a.visible) > 0 {
		a.selected = 0
		a.selectedPath = a.visible[0].Path
	}
	// A new source/filter is a new table identity; selection is restored by the file path.
	a.list = ui.ListState{Selected: &a.selected, RowHeight: 42}
}
func (a *application) current() (launchd.Job, bool) {
	if a.selected < 0 || a.selected >= len(a.visible) {
		return launchd.Job{}, false
	}
	return a.visible[a.selected], true
}
func (a *application) operate(j launchd.Job, action string) {
	if a.busy {
		return
	}
	a.busy = true
	a.failure = ""
	a.message = "正在执行任务操作…"
	go func() {
		if action == "unload" || action == "stop" || action == "restart" || action == "disable" {
			labels := map[string]string{"unload": "卸载", "stop": "停止", "restart": "重新启动", "disable": "禁用"}
			res, err := mygo.Dialog.Message(mygo.MessageOptions{Parent: a.win, Type: mygo.MessageWarning, Message: labels[action] + "此任务？", Detail: j.Label + "\n" + j.Path + "\n\n停止后，KeepAlive 或其他触发条件可能使任务再次运行。禁用不会停止当前进程。", Buttons: []string{"取消", labels[action]}, CancelButton: 0, DefaultButton: 0})
			if err != nil || res.Button != 1 {
				a.win.Update(func() {
					a.busy = false
					a.message = "操作已取消"
					if err != nil {
						a.failure = err.Error()
					}
				})
				return
			}
		}
		err := a.service.Action(context.Background(), j, action)
		a.win.Update(func() {
			a.busy = false
			if err != nil {
				a.failure = err.Error()
				a.message = "操作失败"
				return
			}
			a.refresh()
		})
	}()
}
func (a *application) readDetail(j launchd.Job) {
	key := fmt.Sprintf("%s:%d:%d", j.Path, a.tab, a.logKind)
	if a.detailPath == key {
		return
	}
	a.detailPath = key
	a.detailText = ""
	a.detailLoading = true
	a.detailVersion++
	version := a.detailVersion
	tab, kind := a.tab, a.logKind
	go func() {
		var source string
		var err error
		if tab == 2 {
			path := j.String("StandardOutPath")
			if kind == 1 {
				path = j.String("StandardErrorPath")
			}
			source, err = launchd.ReadLog(path)
		} else if tab == 3 {
			source, err = a.service.Inspect(context.Background(), j)
		} else {
			data, e := os.ReadFile(j.Path)
			err = e
			if e == nil {
				config, e := launchd.Decode(data)
				err = e
				if e == nil {
					source, err = launchd.Encode(config)
				}
			}
		}
		if err != nil {
			source = err.Error()
		}
		a.win.Update(func() {
			if a.detailVersion == version {
				a.detailText = source
				a.detailLoading = false
			}
		})
	}()
}
func (a *application) importJob() {
	go func() {
		paths, err := mygo.Dialog.Open(mygo.OpenDialogOptions{Parent: a.win, Title: "导入 LaunchAgent", Filters: []mygo.FileFilter{{Name: "Property list", Extensions: []string{"plist"}}}})
		if err != nil {
			a.win.Update(func() { a.failure = err.Error() })
			return
		}
		if len(paths) == 0 {
			return
		}
		data, err := os.ReadFile(paths[0])
		var source string
		if err == nil {
			var config map[string]any
			config, err = launchd.Decode(data)
			if err == nil {
				source, err = launchd.Encode(config)
			}
		}
		if err != nil {
			a.win.Update(func() { a.failure = err.Error() })
			return
		}
		a.win.Update(func() { a.openEditor(nil, source) })
	}()
}
func (a *application) exportJob(j launchd.Job) {
	go func() {
		path, err := mygo.Dialog.Save(mygo.SaveDialogOptions{Parent: a.win, Title: "导出任务配置", DefaultPath: j.Label + ".plist"})
		if err == nil && path != "" {
			same := path == j.Path
			if sourceInfo, statErr := os.Stat(j.Path); statErr == nil {
				if targetInfo, statErr := os.Stat(path); statErr == nil {
					same = same || os.SameFile(sourceInfo, targetInfo)
				}
			}
			if same {
				err = fmt.Errorf("请使用配置编辑功能修改原文件")
			} else {
				var data []byte
				data, err = os.ReadFile(j.Path)
				if err == nil {
					err = os.WriteFile(path, data, 0600)
				}
			}
		}
		a.win.Update(func() {
			if err != nil {
				a.failure = err.Error()
			} else if path != "" {
				a.message = "配置已导出"
			}
		})
	}()
}
func (a *application) installMenu() {
	mygo.App.SetMenu(mygo.NewMenu([]*mygo.MenuItem{
		{Role: mygo.RoleAppMenu},
		{Label: "文件", Submenu: []*mygo.MenuItem{
			{Label: "新建任务…", Accelerator: "Cmd+N", Click: func(*mygo.MenuItem, *mygo.Window) { a.openEditor(nil, "") }},
			{Label: "导入任务…", Accelerator: "Cmd+O", Click: func(*mygo.MenuItem, *mygo.Window) { a.importJob() }},
			mygo.Separator(), {Role: mygo.RoleClose},
		}},
		{Role: mygo.RoleEditMenu},
		{Label: "任务", Submenu: []*mygo.MenuItem{
			{Label: "刷新", Accelerator: "Cmd+R", Click: func(*mygo.MenuItem, *mygo.Window) { a.refresh() }},
			{Label: "编辑配置…", Accelerator: "Cmd+E", Click: func(*mygo.MenuItem, *mygo.Window) {
				if j, ok := a.current(); ok && j.Writable {
					a.openEditor(&j, "")
				}
			}},
			{Label: "在 Finder 中显示", Accelerator: "Cmd+Shift+R", Click: func(*mygo.MenuItem, *mygo.Window) {
				if j, ok := a.current(); ok {
					mygo.Shell.ShowItemInFolder(j.Path)
				}
			}},
		}},
		{Role: mygo.RoleWindowMenu},
	}))
}
