package main

import (
	"context"
	"encoding/json"
	"fmt"
	"log"
	"os"
	"runtime"
	"time"

	"launchdeck/internal/launchd"

	"github.com/egoist/mygo"
	"github.com/egoist/mygo/ui"
)

func main() {
	if len(os.Args) > 1 && os.Args[1] == "--check" {
		if runtime.GOOS != "darwin" {
			log.Fatal("LaunchDeck 仅支持 macOS")
		}
		jobs, warnings := launchd.New().List(context.Background())
		// This diagnostic reports counts only, never command arguments or environment secrets.
		result := struct {
			Jobs      int       `json:"jobs"`
			Warnings  []string  `json:"warnings"`
			CheckedAt time.Time `json:"checkedAt"`
		}{len(jobs), warnings, time.Now()}
		data, _ := json.MarshalIndent(result, "", "  ")
		fmt.Println(string(data))
		if len(warnings) > 0 {
			os.Exit(1)
		}
		return
	}
	mygo.App.SetName("LaunchDeck")
	a := newApplication(launchd.New())
	mygo.App.WhenReady(func() {
		a.win = mygo.NewWindow(mygo.WindowOptions{
			Title: "LaunchDeck", Width: 1180, Height: 760, MinWidth: 960, MinHeight: 600,
			StateKey: "main", Content: ui.View(a.view),
		})
		a.installMenu()
		a.refresh()
	})
	if err := mygo.App.Run(); err != nil {
		log.Fatal(err)
	}
}
