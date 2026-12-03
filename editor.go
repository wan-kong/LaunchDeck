package main

import (
	"fmt"
	"os"

	"launchdeck/internal/launchd"

	"github.com/egoist/mygo"
	"github.com/egoist/mygo/ui"
	"github.com/egoist/mygo/ui/editor"
)

type configurationEditor struct {
	owner             *application
	job               *launchd.Job
	win               *mygo.Window
	code              *editor.State
	original, failure string
	notice            string
	saving, closing   bool
	key               string
}

func (a *application) openEditor(j *launchd.Job, source string) {
	key := "new"
	title := "新建用户任务"
	if j != nil {
		key = j.Path
		title = "编辑 · " + j.Label
		if !j.Writable {
			return
		}
	}
	if w := a.editors[key]; w != nil {
		w.Show()
		w.Focus()
		return
	}
	e := &configurationEditor{owner: a, job: j, key: key}
	if j == nil {
		if source == "" {
			source, _ = launchd.Encode(map[string]any{"Label": "dev.launchdeck.example", "ProgramArguments": []any{"/usr/bin/say", "LaunchDeck is ready"}, "RunAtLoad": false})
		}
		e.setSource(source)
	} else {
		// Reading stays off the main thread; the editor opens immediately with its loading state.
		e.saving = true
	}
	e.win = mygo.NewWindow(mygo.WindowOptions{Title: title, Width: 820, Height: 660, MinWidth: 640, MinHeight: 480, Parent: a.win, Content: ui.View(e.view)})
	a.editors[key] = e.win
	e.win.OnClosed(func() { delete(a.editors, key) })
	e.win.OnClose(func(event *mygo.CloseEvent) {
		if e.closing {
			return
		}
		if e.saving {
			event.PreventDefault()
			return
		}
		if e.code != nil && e.code.Buffer.String() != e.original {
			event.PreventDefault()
			go func() {
				res, err := mygo.Dialog.Message(mygo.MessageOptions{Parent: e.win, Type: mygo.MessageWarning, Message: "放弃未保存的修改？", Buttons: []string{"继续编辑", "放弃修改"}, CancelButton: 0, DefaultButton: 0})
				if err == nil && res.Button == 1 {
					e.win.Update(func() { e.closing = true; e.win.Close() })
				}
			}()
		}
	})
	if j != nil {
		go func() {
			data, err := os.ReadFile(j.Path)
			var source string
			if err == nil {
				var config map[string]any
				config, err = launchd.Decode(data)
				if err == nil {
					source, err = launchd.Encode(config)
				}
			}
			e.win.Update(func() {
				e.saving = false
				if err != nil {
					e.failure = err.Error()
				} else {
					e.setSource(source)
				}
			})
		}()
	}
}
func (e *configurationEditor) setSource(source string) {
	b := editor.NewBuffer(source)
	b.SetLanguage(editor.LanguageFor("config.xml"))
	e.code = &editor.State{Buffer: b}
	e.original = source
}
func (e *configurationEditor) view(c *ui.Context) {
	if !e.saving && e.code != nil && c.Shortcut(ui.Cmd, ui.KeyS) {
		e.save()
	}
	ui.Column(c).Fill().Children(func() {
		ui.Column(c).Padding(16).Gap(6).Children(func() {
			title := "新建 LaunchAgent"
			detail := "保存到 ~/Library/LaunchAgents；保存后由你手动加载，不会立即执行。"
			if e.job != nil {
				title = e.job.Label
				detail = "保存前自动备份原文件。已加载的任务需卸载后重新加载，配置才会生效。"
			}
			ui.Text(c, title).FontSize(17).Bold()
			ui.Text(c, detail).FontSize(12).TextColor(c.Theme().TextMuted)
		})
		ui.Divider(c)
		if e.code != nil {
			editor.View(c, e.code).Grow(1).FillWidth().Disabled(e.saving).Label("plist 配置编辑器")
		} else {
			ui.Text(c, "正在读取配置…").Padding(16).Grow(1)
		}
		if e.failure != "" {
			ui.Text(c, e.failure).Padding(12).TextColor(c.Theme().Danger).MaxHeight(110)
		}
		if e.notice != "" {
			ui.Text(c, e.notice).Padding(12).TextColor(c.Theme().Success)
		}
		ui.Divider(c)
		ui.Row(c).Padding(12, 16).Gap(8).Children(func() {
			ui.Text(c, "XML Property List").FontSize(11).TextColor(c.Theme().TextMuted).Grow(1)
			ui.Button(c, "取消").Disabled(e.saving).OnClick(func() { e.win.Close() })
			ui.Button(c, "验证配置").Disabled(e.saving || e.code == nil).OnClick(e.validate)
			label := "保存配置"
			if e.job == nil {
				label = "创建任务"
			}
			ui.PrimaryButton(c, label).Disabled(e.saving || e.code == nil).OnClick(e.save)
		})
	})
}
func (e *configurationEditor) validate() {
	e.notice = ""
	_, err := launchd.Decode([]byte(e.code.Buffer.String()))
	if err != nil {
		e.failure = err.Error()
	} else {
		e.failure = ""
		e.notice = "plist 格式与任务标识验证通过。launchd 运行要求以加载时的诊断为准。"
	}
}
func (e *configurationEditor) save() {
	source := e.code.Buffer.String()
	if _, err := launchd.Decode([]byte(source)); err != nil {
		e.failure = err.Error()
		return
	}
	e.saving = true
	e.failure = ""
	e.notice = ""
	go func() {
		var err error
		var path string
		if e.job == nil {
			path, err = e.owner.service.Create(source)
		} else {
			err = e.owner.service.Save(*e.job, source, e.original)
			path = e.job.Path
		}
		e.win.Update(func() {
			e.saving = false
			if err != nil {
				e.failure = fmt.Sprint(err)
				return
			}
			e.original = source
			e.owner.selectedPath = path
			e.closing = true
			e.win.Close()
			e.owner.win.Update(func() { e.owner.scope = "user"; e.owner.query = ""; e.owner.filter = 0; e.owner.refresh() })
		})
	}()
}
