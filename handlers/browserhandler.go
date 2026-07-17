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
	tmpl     *template.Template
}

func NewBrowserHandler(filePath, fileName string, fileSize int64, tmpl *template.Template) *BrowserHandler {
	return &BrowserHandler{
		filePath: filePath,
		fileName: fileName,
		fileSize: fileSize,
		tmpl:     tmpl,
	}
}

func (bh *BrowserHandler) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if r.URL.Path == "/" {
		// Wait, this routing logic might be wrong depending on how it's mounted.
		// In fileserver.go, we mount it at `/{escaped_name}`. So r.URL.Path won't be "/" here!
		// However, the original code had: `if r.URL.Path == "/"`
		// Actually, in standard mux, if you mount at `/file`, r.URL.Path is `/file`.
		// If you mount at `/download/file`, it's `/download/file`.
		// Let's distinguish download by checking a query param or the path prefix.
		// A cleaner approach: If path starts with /download, serve file. Else serve HTML.
	}
	
	// Original logic:
	// if r.URL.Path == "/" { bh.serveHTML(w, r); return }
	// bh.serveFileDownload(w, r)
	
	// Let's fix this properly. If they hit `/file`, show HTML. If `/download/file`, download it.
	// But `BrowserHandler` is mounted on both. So we check prefix.
	if len(r.URL.Path) >= 9 && r.URL.Path[:9] == "/download" {
		bh.serveFileDownload(w, r)
	} else {
		bh.serveHTML(w, r)
	}
}

func (bh *BrowserHandler) serveHTML(w http.ResponseWriter, r *http.Request) {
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
	// Use the pre-compiled template "browser.html"
	if err := bh.tmpl.ExecuteTemplate(w, "browser.html", data); err != nil {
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