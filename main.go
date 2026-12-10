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
	qrImage.Hide()

	copyLinkBtn := widget.NewButton("Copy Link", func() {
		if currentServer != nil {
			w.Clipboard().SetContent(currentServer.BaseURL())
			dialog.ShowInformation("Copied", "Link copied to clipboard", w)
		}
	})
	copyLinkBtn.Hide()

	refreshQrBtn := widget.NewButton("Refresh QR", func() {
		if currentServer != nil {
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

	// helper to start server with pre-scanned files (eliminates duplicate os.Stat calls)
	startWithFiles := func(files []handlers.FileInput) {
		if len(files) == 0 {
			fyne.Do(func() {
				dialog.ShowError(fmt.Errorf("no files selected"), w)
				chooseFolderBtn.Enable()
				chooseFilesBtn.Enable()
				status.SetText("Select files to share")
			})
			return
		}

		fyne.Do(func() {
			chooseFolderBtn.Disable()
			chooseFilesBtn.Disable()
			stopBtn.Disable()
			status.SetText("Starting server...")
			urlLabel.SetText("")
			sizeLabel.SetText("")
			qrImage.Hide()
			copyLinkBtn.Hide()
			refreshQrBtn.Hide()
		})

		go func() {
			defer func() {
				if r := recover(); r != nil {
					fmt.Printf("Panic in startWithFiles: %v\n", r)
					fyne.Do(func() {
						dialog.ShowError(fmt.Errorf("Server startup crash: %v", r), w)
						chooseFolderBtn.Enable()
						chooseFilesBtn.Enable()
						status.SetText("Error starting server")
					})
				}
			}()

			if currentServer != nil {
				currentServer.Stop()
				currentServer = nil
			}

			server, err := handlers.NewP2PServerFromFiles(files, embeddedAssets)
			if err != nil {
				fyne.Do(func() {
					status.SetText("Failed to start: " + err.Error())
					chooseFolderBtn.Enable()
					chooseFilesBtn.Enable()
				})
				return
			}

			currentServer = server
			baseURL := server.BaseURL()
			total := server.TotalSize()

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
				sizeLabel.SetText(fmt.Sprintf("Total: %.2f MB (%d files)", float64(total)/(1024*1024), len(files)))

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

			status.SetText("Scanning folder...")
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
				var files []handlers.FileInput

				err = filepath.WalkDir(root, func(path string, d fs.DirEntry, walkErr error) error {
					if walkErr != nil {
						return nil // skip unreadable files/folders
					}
					if d.IsDir() {
						return nil
					}
					info, infoErr := d.Info()
					if infoErr != nil {
						return nil
					}
					files = append(files, handlers.FileInput{
						Path: path,
						Name: info.Name(),
						Size: info.Size(),
					})
					return nil
				})

				if err != nil {
					fmt.Printf("Error during folder scan: %v\n", err)
				}

				startWithFiles(files)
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
			info, statErr := os.Stat(path)
			if statErr != nil || info.IsDir() {
				dialog.ShowError(fmt.Errorf("invalid file selected"), w)
				return
			}
			startWithFiles([]handlers.FileInput{{
				Path: path,
				Name: info.Name(),
				Size: info.Size(),
			}})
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
