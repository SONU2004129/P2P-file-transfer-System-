package main

import (
	"fmt"
	"io/fs"
	"os"
	"path/filepath"

	"project/handlers"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/app"
	"fyne.io/fyne/v2/container"
	"fyne.io/fyne/v2/dialog"
	"fyne.io/fyne/v2/widget"
)

func main() {
	a := app.NewWithID("com.localp2p.sharer")
	w := a.NewWindow("P2P File Sharer")

	status := widget.NewLabel("Select files to share")
	urlLabel := widget.NewLabel("")
	sizeLabel := widget.NewLabel("")
	chooseFolderBtn := widget.NewButton("Choose Folder (recursive)", nil)
	chooseFilesBtn := widget.NewButton("Choose File", nil)
	stopBtn := widget.NewButton("Stop Server", nil)
	stopBtn.Disable()

	// helper to start server with given paths
	startWithPaths := func(paths []string) {
		if len(paths) == 0 {
			dialog.ShowError(fmt.Errorf("no files selected"), w)
			return
		}
		var total int64
		for _, p := range paths {
			info, _ := os.Stat(p)
			if info == nil || info.IsDir() {
				continue
			}
			total += info.Size()
		}
		status.SetText("Starting server...")
		url := handlers.StartFileServer(paths)
		status.SetText("Server running")
		urlLabel.SetText("URL: " + url)
		sizeLabel.SetText(fmt.Sprintf("Total: %.2f MB", float64(total)/(1024*1024)))
		stopBtn.Enable()
	}

	// Choose folder and walk recursively to collect files (includes Movies folder)
	chooseFolderBtn.OnTapped = func() {
		dialog.NewFolderOpen(func(uri fyne.ListableURI, err error) {
			if err != nil || uri == nil {
				return
			}
			root := uri.Path()
			var paths []string
			_ = filepath.WalkDir(root, func(path string, d fs.DirEntry, walkErr error) error {
				if walkErr != nil {
					// ignore individual errors while walking
					return nil
				}
				if !d.IsDir() {
					paths = append(paths, path)
				}
				return nil
			})
			startWithPaths(paths)
		}, w).Show()
	}

	// Choose a single file (use repeatedly if you want multiple files)
	chooseFilesBtn.OnTapped = func() {
		dialog.NewFileOpen(func(rc fyne.URIReadCloser, err error) {
			if err != nil || rc == nil {
				return
			}
			uri := rc.URI()
			_ = rc.Close()
			if uri == nil {
				dialog.ShowError(fmt.Errorf("couldn't resolve file URI"), w)
				return
			}
			path := uri.Path()
			if path == "" {
				dialog.ShowError(fmt.Errorf("cannot get file path on this platform"), w)
				return
			}
			startWithPaths([]string{path})
		}, w).Show()
	}

	stopBtn.OnTapped = func() {
		handlers.StopServer()
		stopBtn.Disable()
		status.SetText("Server stopped")
		urlLabel.SetText("")
		sizeLabel.SetText("")
	}

	w.SetContent(container.NewVBox(
		widget.NewLabel("P2P File Transfer"),
		status, urlLabel, sizeLabel,
		chooseFolderBtn, chooseFilesBtn, stopBtn,
	))
	w.Resize(fyne.NewSize(520, 380))
	w.ShowAndRun()
}
