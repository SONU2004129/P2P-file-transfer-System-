package main

import (
	"fmt"
	"io/fs"
	"os"
	"path/filepath"

	"project/handlers"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/app"
	"fyne.io/fyne/v2/canvas"
	"fyne.io/fyne/v2/container"
	"fyne.io/fyne/v2/dialog"
	"fyne.io/fyne/v2/widget"
	"github.com/skip2/go-qrcode"
)

var currentServer *handlers.P2PServer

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

	// QR Code UI components
	qrImage := canvas.NewImageFromResource(nil)
	qrImage.FillMode = canvas.ImageFillContain
	qrImage.SetMinSize(fyne.NewSize(200, 200))
	qrImage.Hide() // Hidden initially

	copyLinkBtn := widget.NewButton("Copy Link", func() {
		if currentServer != nil {
			w.Clipboard().SetContent(currentServer.BaseURL())
			dialog.ShowInformation("Copied", "Link copied to clipboard", w)
		}
	})
	copyLinkBtn.Hide()

	refreshQrBtn := widget.NewButton("Refresh QR", func() {
		if currentServer != nil {
			// Re-evaluate IP (port remains same)
			// Actually the simplest way is to ask the server for its updated base URL
			// But BaseURL is evaluated once on NewP2PServer. 
			// We can regenerate BaseURL on the fly.
			updatedURL := currentServer.RefreshBaseURL()
			qrBytes, err := qrcode.Encode(updatedURL, qrcode.Medium, 256)
			if err == nil {
				qrImage.Resource = fyne.NewStaticResource("qr.png", qrBytes)
				qrImage.Refresh()
				urlLabel.SetText("URL: " + updatedURL)
			}
		}
	})
	refreshQrBtn.Hide()

	qrContainer := container.NewCenter(qrImage)
	qrButtons := container.NewHBox(copyLinkBtn, refreshQrBtn)
	qrArea := container.NewVBox(qrContainer, container.NewCenter(qrButtons))

	// helper to start server with given paths
	startWithPaths := func(paths []string) {
		if len(paths) == 0 {
			fyne.Do(func() {
				dialog.ShowError(fmt.Errorf("no files selected"), w)
			})
			return
		}

		fyne.Do(func() {
			chooseFolderBtn.Disable()
			chooseFilesBtn.Disable()
			stopBtn.Disable()
			status.SetText("Scanning and analyzing files...")
			urlLabel.SetText("")
			sizeLabel.SetText("")
			qrImage.Hide()
			copyLinkBtn.Hide()
			refreshQrBtn.Hide()
		})

		go func() {
			defer func() {
				if r := recover(); r != nil {
					fmt.Printf("Panic in startWithPaths: %v\n", r)
					fyne.Do(func() {
						dialog.ShowError(fmt.Errorf("Server startup crash: %v", r), w)
						chooseFolderBtn.Enable()
						chooseFilesBtn.Enable()
						status.SetText("Error starting server")
					})
				}
			}()
			
			var total int64
			for _, p := range paths {
				info, err := os.Stat(p)
				if err != nil || info.IsDir() {
					continue
				}
				total += info.Size()
			}

			if currentServer != nil {
				currentServer.Stop()
				currentServer = nil
			}

			server, err := handlers.NewP2PServer(paths, embeddedAssets)

			if err != nil {
				fyne.Do(func() {
					status.SetText("Failed to start")
					chooseFolderBtn.Enable()
					chooseFilesBtn.Enable()
				})
				return
			}

			currentServer = server
			baseURL := server.BaseURL()

			// Generate QR Code
			qrBytes, err := qrcode.Encode(baseURL, qrcode.Medium, 256)
			if err == nil {
				res := fyne.NewStaticResource("qr.png", qrBytes)
				fyne.Do(func() {
					qrImage.Resource = res
					qrImage.Refresh()
					qrImage.Show()
					copyLinkBtn.Show()
					refreshQrBtn.Show()
				})
			}

			fyne.Do(func() {
				status.SetText("Server running")
				urlLabel.SetText("URL: " + baseURL)
				sizeLabel.SetText(fmt.Sprintf("Total: %.2f MB", float64(total)/(1024*1024)))
				
				chooseFolderBtn.Enable()
				chooseFilesBtn.Enable()
				stopBtn.Enable()
			})
		}()
	}

	chooseFolderBtn.OnTapped = func() {
		dialog.NewFolderOpen(func(uri fyne.ListableURI, err error) {
			if err != nil || uri == nil {
				return
			}
			
			status.SetText("Collecting folder contents...")
			chooseFolderBtn.Disable()
			chooseFilesBtn.Disable()

			go func() {
				defer func() {
					if r := recover(); r != nil {
						fmt.Printf("Panic in file scanner: %v\n", r)
						fyne.Do(func() {
							dialog.ShowError(fmt.Errorf("Scanner crash: %v", r), w)
							chooseFolderBtn.Enable()
							chooseFilesBtn.Enable()
						})
					}
				}()
				
				root := uri.Path()
				var paths []string
				fmt.Printf("Starting recursive scan of folder: %s\n", root)
				
				err = filepath.WalkDir(root, func(path string, d fs.DirEntry, walkErr error) error {
					if walkErr != nil {
						fmt.Printf("Warning: cannot access %s: %v\n", path, walkErr)
						return nil // skip unreadable files/folders but continue
					}
					if !d.IsDir() {
						paths = append(paths, path)
					}
					return nil
				})
				
				if err != nil {
					fmt.Printf("Error during folder scan: %v\n", err)
				}
				
				fmt.Printf("Folder scan complete. Found %d files.\n", len(paths))
				startWithPaths(paths)
			}()
		}, w).Show()
	}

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
		if currentServer != nil {
			currentServer.Stop()
			currentServer = nil
		}
		stopBtn.Disable()
		status.SetText("Server stopped")
		urlLabel.SetText("")
		sizeLabel.SetText("")
		qrImage.Hide()
		copyLinkBtn.Hide()
		refreshQrBtn.Hide()
	}

	w.SetContent(container.NewVBox(
		widget.NewLabel("P2P File Transfer (Optimized)"),
		status, urlLabel, sizeLabel,
		chooseFolderBtn, chooseFilesBtn, stopBtn,
		widget.NewSeparator(),
		qrArea,
	))
	w.Resize(fyne.NewSize(520, 580))
	w.ShowAndRun()
}
