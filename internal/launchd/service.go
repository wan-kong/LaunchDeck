package launchd

import (
	"bufio"
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"time"

	"howett.net/plist"
)

type Scope struct {
	ID, Name, Directory, Domain string
	Writable                    bool
}
type Runtime struct {
	PID              int
	Loaded, Disabled bool
}
type Job struct {
	Label, Path, Scope, Domain string
	Config                     map[string]any
	Runtime
	Writable bool
	Problem  string
}

func (j Job) ID() string { return j.Domain + "/" + j.Label }
func (j Job) Status() string {
	if j.Problem != "" {
		return "配置错误"
	}
	if j.PID > 0 {
		return "运行中"
	}
	if j.Disabled {
		return "已禁用"
	}
	if j.Loaded {
		return "等待触发"
	}
	return "未加载"
}
func (j Job) String(key string) string { s, _ := j.Config[key].(string); return s }
func (j Job) Command() string {
	if values, ok := j.Config["ProgramArguments"].([]any); ok {
		args := make([]string, 0, len(values))
		for _, v := range values {
			args = append(args, fmt.Sprint(v))
		}
		return strings.Join(args, " ")
	}
	return j.String("Program")
}
func (j Job) Trigger() string {
	var parts []string
	if j.Config["RunAtLoad"] == true {
		parts = append(parts, "加载时运行")
	}
	if v := j.Config["KeepAlive"]; v != nil && v != false {
		parts = append(parts, "保持运行")
	}
	if v := j.Config["StartInterval"]; v != nil {
		parts = append(parts, fmt.Sprintf("每 %v 秒", v))
	}
	if j.Config["StartCalendarInterval"] != nil {
		parts = append(parts, "日历计划")
	}
	if j.Config["WatchPaths"] != nil {
		parts = append(parts, "文件变化")
	}
	if len(parts) == 0 {
		return "按需运行"
	}
	return strings.Join(parts, " · ")
}

type Runner func(context.Context, string, ...string) ([]byte, error)
type Service struct {
	Scopes []Scope
	Run    Runner
}

func New() *Service {
	home, _ := os.UserHomeDir()
	gui := "gui/" + strconv.Itoa(os.Getuid())
	return &Service{Run: run, Scopes: []Scope{
		{"user", "用户任务", filepath.Join(home, "Library/LaunchAgents"), gui, true},
		{"agents", "共享代理", "/Library/LaunchAgents", gui, false},
		{"daemons", "后台守护进程", "/Library/LaunchDaemons", "system", false},
		{"apple-agents", "系统代理", "/System/Library/LaunchAgents", gui, false},
		{"apple-daemons", "系统守护进程", "/System/Library/LaunchDaemons", "system", false},
	}}
}
func run(ctx context.Context, name string, args ...string) ([]byte, error) {
	ctx, cancel := context.WithTimeout(ctx, 15*time.Second)
	defer cancel()
	b, err := exec.CommandContext(ctx, name, args...).CombinedOutput()
	if err != nil {
		return nil, fmt.Errorf("%s: %w\n%s", name, err, strings.TrimSpace(string(b)))
	}
	return b, nil
}

// ParseDomain reads only the services block; other launchctl sections can contain labels too.
func ParseDomain(data []byte) map[string]Runtime {
	result := map[string]Runtime{}
	inside := false
	s := bufio.NewScanner(strings.NewReader(string(data)))
	for s.Scan() {
		line := strings.TrimSpace(s.Text())
		if line == "services = {" {
			inside = true
			continue
		}
		if !inside {
			continue
		}
		if line == "}" {
			break
		}
		f := strings.Fields(line)
		if len(f) != 3 {
			continue
		}
		pid, err := strconv.Atoi(f[0])
		if err != nil {
			continue
		}
		result[f[2]] = Runtime{PID: pid, Loaded: true}
	}
	return result
}
func parseDisabled(data []byte) map[string]bool {
	result := map[string]bool{}
	for _, line := range strings.Split(string(data), "\n") {
		left, right, ok := strings.Cut(strings.TrimSpace(line), " => ")
		if ok {
			result[strings.Trim(left, "\" ")] = strings.TrimSpace(right) == "true"
		}
	}
	return result
}
func Decode(data []byte) (map[string]any, error) {
	var config map[string]any
	_, err := plist.Unmarshal(data, &config)
	if err != nil {
		return nil, fmt.Errorf("无法解析 plist: %w", err)
	}
	label, ok := config["Label"].(string)
	if !ok || strings.TrimSpace(label) == "" || strings.ContainsAny(label, "/\x00\r\n") {
		return nil, errors.New("Label 必须是非空服务标识，且不能包含斜杠或换行")
	}
	return config, nil
}
func Encode(config map[string]any) (string, error) {
	data, err := plist.MarshalIndent(config, plist.XMLFormat, "  ")
	return string(data), err
}
func (s *Service) List(ctx context.Context) ([]Job, []string) {
	var warnings []string
	states := map[string]map[string]Runtime{}
	overrides := map[string]map[string]bool{}
	for _, scope := range s.Scopes {
		if _, ok := states[scope.Domain]; ok {
			continue
		}
		data, err := s.Run(ctx, "/bin/launchctl", "print", scope.Domain)
		states[scope.Domain] = ParseDomain(data)
		if err != nil {
			warnings = append(warnings, "无法读取 "+scope.Domain+" 的运行状态: "+err.Error())
		}
		data, err = s.Run(ctx, "/bin/launchctl", "print-disabled", scope.Domain)
		overrides[scope.Domain] = parseDisabled(data)
		if err != nil {
			warnings = append(warnings, "无法读取 "+scope.Domain+" 的禁用状态: "+err.Error())
		}
	}
	var jobs []Job
	for _, scope := range s.Scopes {
		entries, err := os.ReadDir(scope.Directory)
		if os.IsNotExist(err) {
			continue
		}
		if err != nil {
			warnings = append(warnings, scope.Directory+": "+err.Error())
			continue
		}
		for _, entry := range entries {
			if entry.IsDir() || filepath.Ext(entry.Name()) != ".plist" {
				continue
			}
			j := Job{Label: strings.TrimSuffix(entry.Name(), ".plist"), Path: filepath.Join(scope.Directory, entry.Name()), Scope: scope.ID, Domain: scope.Domain, Writable: scope.Writable}
			data, err := os.ReadFile(j.Path)
			if err == nil {
				j.Config, err = Decode(data)
			}
			if err != nil {
				j.Problem = err.Error()
			} else {
				j.Label = j.String("Label")
			}
			j.Runtime = states[scope.Domain][j.Label]
			j.Disabled, _ = j.Config["Disabled"].(bool)
			if disabled, ok := overrides[scope.Domain][j.Label]; ok {
				j.Disabled = disabled
			}
			jobs = append(jobs, j)
		}
	}
	sort.Slice(jobs, func(i, j int) bool {
		if jobs[i].Label == jobs[j].Label {
			return jobs[i].Path < jobs[j].Path
		}
		return jobs[i].Label < jobs[j].Label
	})
	return jobs, warnings
}

// authorize resolves symlinks so a user-directory link cannot modify a system plist.
func (s *Service) authorize(j Job) error {
	for _, scope := range s.Scopes {
		if !scope.Writable || j.Scope != scope.ID || j.Domain != scope.Domain {
			continue
		}
		root, err := filepath.EvalSymlinks(scope.Directory)
		if err != nil {
			continue
		}
		path, err := filepath.EvalSymlinks(j.Path)
		if err != nil {
			return err
		}
		if filepath.Dir(path) != root {
			return errors.New("只允许管理用户 LaunchAgents 目录中的普通任务文件")
		}
		data, err := os.ReadFile(path)
		if err != nil {
			return err
		}
		config, err := Decode(data)
		if err != nil {
			return err
		}
		if config["Label"] != j.Label {
			return errors.New("任务已发生变化，请刷新后重试")
		}
		return nil
	}
	return errors.New("系统任务为只读，当前版本仅管理用户 LaunchAgents")
}
func (s *Service) Action(ctx context.Context, j Job, action string) error {
	if err := s.authorize(j); err != nil {
		return err
	}
	var args []string
	switch action {
	case "load":
		args = []string{"bootstrap", j.Domain, j.Path}
	case "unload":
		args = []string{"bootout", j.ID()}
	case "start":
		args = []string{"kickstart", j.ID()}
	case "restart":
		args = []string{"kickstart", "-k", j.ID()}
	case "stop":
		args = []string{"kill", "SIGTERM", j.ID()}
	case "enable", "disable":
		args = []string{action, j.ID()}
	default:
		return errors.New("不支持的任务操作")
	}
	_, err := s.Run(ctx, "/bin/launchctl", args...)
	return err
}
func (s *Service) Inspect(ctx context.Context, j Job) (string, error) {
	data, err := s.Run(ctx, "/bin/launchctl", "print", j.ID())
	return string(data), err
}

func atomicWrite(path string, data []byte, mode os.FileMode) error {
	f, err := os.CreateTemp(filepath.Dir(path), ".launchdeck-*")
	if err != nil {
		return err
	}
	name := f.Name()
	defer os.Remove(name)
	if err = f.Chmod(mode); err == nil {
		_, err = f.Write(data)
	}
	if err == nil {
		err = f.Sync()
	}
	closeErr := f.Close()
	if err != nil {
		return err
	}
	if closeErr != nil {
		return closeErr
	}
	return os.Rename(name, path)
}
func (s *Service) Save(j Job, source string, expected ...string) error {
	if err := s.authorize(j); err != nil {
		return err
	}
	config, err := Decode([]byte(source))
	if err != nil {
		return err
	}
	if config["Label"] != j.Label {
		return errors.New("编辑时不能修改 Label，请新建任务以使用新的标识")
	}
	info, err := os.Stat(j.Path)
	if err != nil {
		return err
	}
	original, err := os.ReadFile(j.Path)
	if err != nil {
		return err
	}
	if len(expected) > 0 {
		current, err := Decode(original)
		if err != nil {
			return err
		}
		canonical, err := Encode(current)
		if err != nil {
			return err
		}
		if canonical != expected[0] {
			return errors.New("磁盘上的配置已被其他程序修改，请关闭编辑窗口并重新打开，避免覆盖最新内容")
		}
	}
	if err := atomicWrite(j.Path+".launchdeck-backup", original, 0600); err != nil {
		return fmt.Errorf("备份失败: %w", err)
	}
	xml, err := Encode(config)
	if err != nil {
		return err
	}
	return atomicWrite(j.Path, []byte(xml), info.Mode().Perm())
}
func (s *Service) Create(source string) (string, error) {
	config, err := Decode([]byte(source))
	if err != nil {
		return "", err
	}
	label := config["Label"].(string)
	if label == "." || label == ".." || strings.ContainsAny(label, "\\:") {
		return "", errors.New("任务标识包含无效字符")
	}
	var root string
	for _, scope := range s.Scopes {
		if scope.ID == "user" && scope.Writable {
			root = scope.Directory
			break
		}
	}
	if root == "" {
		return "", errors.New("没有可写的用户任务目录")
	}
	if err := os.MkdirAll(root, 0755); err != nil {
		return "", err
	}
	path := filepath.Join(root, label+".plist")
	data, err := Encode(config)
	if err != nil {
		return "", err
	}
	f, err := os.OpenFile(path, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0644)
	if err != nil {
		return "", err
	}
	_, err = f.WriteString(data)
	if err == nil {
		err = f.Sync()
	}
	closeErr := f.Close()
	if err != nil {
		os.Remove(path)
		return "", err
	}
	return path, closeErr
}
func ReadLog(path string) (string, error) {
	if path == "" {
		return "未配置日志路径。可在 plist 中设置 StandardOutPath 或 StandardErrorPath。", nil
	}
	f, err := os.Open(path)
	if err != nil {
		return "", err
	}
	defer f.Close()
	info, err := f.Stat()
	if err != nil {
		return "", err
	}
	if !info.Mode().IsRegular() {
		return "", errors.New("日志路径不是普通文件")
	}
	const limit = 64 * 1024
	if info.Size() > limit {
		if _, err := f.Seek(-limit, io.SeekEnd); err != nil {
			return "", err
		}
	}
	data, err := io.ReadAll(io.LimitReader(f, limit))
	return string(data), err
}
