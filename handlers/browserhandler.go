package handlers

import (
	"fmt"
	"html/template"
	"net/http"
	"strconv"
)

type BrowserHandler struct {
	filePath string
	fileName string
	fileSize int64
}

func NewBrowserHandler(filePath, fileName string, fileSize int64) *BrowserHandler {
	return &BrowserHandler{
		filePath: filePath,
		fileName: fileName,
		fileSize: fileSize,
	}
}

func (bh *BrowserHandler) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if r.URL.Path == "/" {
		bh.serveHTML(w, r)
		return
	}

	bh.serveFileDownload(w, r)
}.

func (bh *BrowserHandler) serveHTML(w http.ResponseWriter, r *http.Request) {
	tmpl, err := template.ParseFiles("templates/browser.html")
	if err != nil {
		http.Error(w, "Internal server error", http.StatusInternalServerError)
		return
	}

	data := struct {
		FileName string
		FileSize float64
		Host     string
	}{
		FileName: bh.fileName,
		FileSize: float64(bh.fileSize) / (1024 * 1024),
		Host:     r.Host,
	}

	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	if err := tmpl.Execute(w, data); err != nil {
		fmt.Printf("Template execution error: %v\n", err)
	}
}

func (bh *BrowserHandler) serveFileDownload(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Disposition", fmt.Sprintf("attachment; filename=\"%s\"", bh.fileName))
	w.Header().Set("Content-Type", "application/octet-stream")
	w.Header().Set("Content-Length", strconv.FormatInt(bh.fileSize, 10))
	w.Header().Set("Cache-Control", "no-cache")

	http.ServeFile(w, r, bh.filePath)
}