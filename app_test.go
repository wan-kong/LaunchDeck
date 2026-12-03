package main

import (
	"testing"

	"github.com/egoist/mygo/ui"
	"launchdeck/internal/launchd"
)

func TestSearchAndSourceFiltering(t *testing.T) {
	a := newApplication(launchd.New())
	a.jobs = []launchd.Job{
		{Label: "dev.worker", Path: "/tmp/worker.plist", Scope: "user", Domain: "gui/501", Writable: true, Runtime: launchd.Runtime{PID: 123, Loaded: true}, Config: map[string]any{"Program": "/bin/echo"}},
		{Label: "dev.idle", Path: "/tmp/idle.plist", Scope: "user", Domain: "gui/501", Runtime: launchd.Runtime{Loaded: true}},
		{Label: "com.apple.example", Path: "/tmp/system.plist", Scope: "apple-agents", Domain: "gui/501"},
	}
	a.rebuild()
	tt := ui.NewTester(a.view, 1180, 720)
	if !tt.HasText("dev.worker") || !tt.HasText("dev.idle") || tt.HasText("com.apple.example") {
		t.Fatal("incorrect initial source")
	}
	if err := tt.Click("搜索任务"); err != nil {
		t.Fatal(err)
	}
	tt.Type("worker")
	if len(a.visible) != 1 || a.visible[0].Label != "dev.worker" {
		t.Fatalf("search failed: %+v", a.visible)
	}
	a.query = ""
	a.scope = "all"
	a.filter = 1
	a.rebuild()
	tt.Frame()
	if len(a.visible) != 1 || a.visible[0].Runtime.PID != 123 {
		t.Fatal("running filter failed")
	}
	a.scope = "apple-agents"
	a.filter = 0
	a.rebuild()
	tt.SetSize(960, 600)
	tt.Frame()
	if !tt.HasText("只读") {
		t.Fatal("system scope missing read-only marker")
	}
	for _, label := range []string{"加载", "禁用"} {
		control, ok := tt.AccessByRole(ui.RoleButton, label)
		if !ok || !control.Disabled {
			t.Fatalf("system action %s should be disabled", label)
		}
	}
	tt.SetDark(true)
	tt.Frame()
}
