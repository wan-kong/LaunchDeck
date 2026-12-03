package launchd

import (
	"context"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"

	"howett.net/plist"
)

func fixture(t *testing.T) (*Service, Job, string) {
	t.Helper()
	dir := t.TempDir()
	source, err := Encode(map[string]any{"Label": "dev.test.agent", "ProgramArguments": []any{"/bin/echo", "hello"}, "KeepAlive": map[string]any{"SuccessfulExit": false}, "EnvironmentVariables": map[string]any{"LANG": "zh_CN.UTF-8"}})
	if err != nil {
		t.Fatal(err)
	}
	s := &Service{Scopes: []Scope{{"user", "用户任务", dir, "gui/501", true}}, Run: func(context.Context, string, ...string) ([]byte, error) { return nil, nil }}
	path, err := s.Create(source)
	if err != nil {
		t.Fatal(err)
	}
	config, err := Decode([]byte(source))
	if err != nil {
		t.Fatal(err)
	}
	return s, Job{Label: "dev.test.agent", Path: path, Scope: "user", Domain: "gui/501", Writable: true, Config: config}, source
}
func TestDomainAndDisabledOverrides(t *testing.T) {
	s, j, _ := fixture(t)
	s.Run = func(_ context.Context, _ string, args ...string) ([]byte, error) {
		if args[0] == "print-disabled" {
			return []byte(`disabled services = { "ignored" => true
 "dev.test.agent" => false
}`), nil
		}
		return []byte("gui/501 = {\nservices = {\n 246 - dev.test.agent\n 0 (pe) dev.idle\n}\nother = {\n 9 - dev.fake\n}\n}"), nil
	}
	jobs, warnings := s.List(context.Background())
	if len(warnings) > 0 || len(jobs) != 1 {
		t.Fatalf("%+v %+v", jobs, warnings)
	}
	if jobs[0].PID != 246 || !jobs[0].Loaded || jobs[0].Disabled {
		t.Fatalf("incorrect runtime: %+v", jobs[0])
	}
	state := ParseDomain([]byte("services = {\n0 (pe) dev.idle\n}\n9 - dev.fake"))
	if !state["dev.idle"].Loaded || state["dev.fake"].Loaded {
		t.Fatal(state)
	}
	j.Config["Disabled"] = true
	source, _ := Encode(j.Config)
	if err := os.WriteFile(j.Path, []byte(source), 0600); err != nil {
		t.Fatal(err)
	}
	jobs, _ = s.List(context.Background())
	if jobs[0].Disabled {
		t.Fatal("explicit false must override plist Disabled=true")
	}
}
func TestActionsUseServiceTarget(t *testing.T) {
	s, j, _ := fixture(t)
	cases := map[string][]string{"load": {"bootstrap", "gui/501", j.Path}, "unload": {"bootout", j.ID()}, "start": {"kickstart", j.ID()}, "restart": {"kickstart", "-k", j.ID()}, "stop": {"kill", "SIGTERM", j.ID()}, "enable": {"enable", j.ID()}, "disable": {"disable", j.ID()}}
	for action, want := range cases {
		t.Run(action, func(t *testing.T) {
			var got []string
			s.Run = func(_ context.Context, name string, args ...string) ([]byte, error) {
				if name != "/bin/launchctl" {
					t.Fatal(name)
				}
				got = args
				return nil, nil
			}
			if err := s.Action(context.Background(), j, action); err != nil {
				t.Fatal(err)
			}
			if !reflect.DeepEqual(got, want) {
				t.Fatalf("got %v want %v", got, want)
			}
		})
	}
}
func TestSavePreservesUnknownFieldsAndBackup(t *testing.T) {
	s, j, original := fixture(t)
	j.Config["WorkingDirectory"] = "/tmp"
	source, _ := Encode(j.Config)
	if err := s.Save(j, source); err != nil {
		t.Fatal(err)
	}
	backup, err := os.ReadFile(j.Path + ".launchdeck-backup")
	if err != nil || string(backup) != original {
		t.Fatalf("backup: %v", err)
	}
	data, err := os.ReadFile(j.Path)
	if err != nil {
		t.Fatal(err)
	}
	config, err := Decode(data)
	if err != nil {
		t.Fatal(err)
	}
	if !reflect.DeepEqual(config, j.Config) {
		t.Fatalf("fields lost: %#v", config)
	}
	j.Config["Label"] = "another"
	source, _ = Encode(j.Config)
	if err := s.Save(j, source); err == nil {
		t.Fatal("renaming Label was accepted")
	}
}

func TestSaveRejectsExternalEdits(t *testing.T) {
	s, j, original := fixture(t)
	j.Config["WorkingDirectory"] = "/tmp/changed-externally"
	changed, _ := Encode(j.Config)
	if err := os.WriteFile(j.Path, []byte(changed), 0600); err != nil {
		t.Fatal(err)
	}
	if err := s.Save(j, original, original); err == nil {
		t.Fatal("overwrote an external change")
	}
	data, err := os.ReadFile(j.Path)
	if err != nil || string(data) != changed {
		t.Fatalf("external change lost: %v", err)
	}
}
func TestProtectReadOnlySymlinkAndDuplicate(t *testing.T) {
	s, j, source := fixture(t)
	if _, err := s.Create(source); err == nil {
		t.Fatal("overwrote existing job")
	}
	s.Scopes[0].Writable = false
	if err := s.Action(context.Background(), j, "stop"); err == nil {
		t.Fatal("read-only action accepted")
	}
	s.Scopes[0].Writable = true
	outside := filepath.Join(t.TempDir(), "outside.plist")
	if err := os.WriteFile(outside, []byte(source), 0600); err != nil {
		t.Fatal(err)
	}
	link := filepath.Join(s.Scopes[0].Directory, "link.plist")
	if err := os.Symlink(outside, link); err != nil {
		t.Fatal(err)
	}
	j.Path = link
	if err := s.Save(j, source); err == nil {
		t.Fatal("saved outside scope via symlink")
	}
	if err := s.Action(context.Background(), j, "stop"); err == nil {
		t.Fatal("action on outside symlink accepted")
	}
}
func TestBinaryPlistAndInvalidLabel(t *testing.T) {
	data, err := plist.Marshal(map[string]any{"Label": "dev.binary", "Program": "/bin/true"}, plist.BinaryFormat)
	if err != nil {
		t.Fatal(err)
	}
	config, err := Decode(data)
	if err != nil || config["Label"] != "dev.binary" {
		t.Fatalf("%v %v", config, err)
	}
	for _, label := range []string{"", "../outside", "bad\nlabel"} {
		source, _ := Encode(map[string]any{"Label": label})
		if _, err := Decode([]byte(source)); err == nil {
			t.Fatalf("accepted label %q", label)
		}
	}
}
func TestReadLogBounds(t *testing.T) {
	path := filepath.Join(t.TempDir(), "out.log")
	if err := os.WriteFile(path, []byte(strings.Repeat("a", 100000)+"end"), 0600); err != nil {
		t.Fatal(err)
	}
	text, err := ReadLog(path)
	if err != nil || len(text) != 65536 || !strings.HasSuffix(text, "end") {
		t.Fatalf("length=%d error=%v", len(text), err)
	}
}
