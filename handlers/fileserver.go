package handlers

import (
	"context"
	"encoding/json"
	"fmt"
	"html/template"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"time"
)

// fileEntry is used by StartFileServer and helpers
type fileEntry struct {
	Path string
	Name string
	Size int64
}

var (
	// srv/listener are package-level so StopServer can shut down the server.
	srv      *http.Server
	listener net.Listener
)

// PeerAnnouncement is the multicast announcement payload
type PeerAnnouncement struct {
	IP    string   `json:"ip"`
	Port  int      `json:"port"`
	Files []string `json:"files"`
}

// StartFileServer starts a local HTTP server serving the given file paths.
// Returns a BASE URL string (host:port) — no filename appended.
// Listens on 0.0.0.0 so other devices in LAN can reach it.
func StartFileServer(paths []string) string {
	if len(paths) == 0 {
		return ""
	}

	// build entries from provided paths
	var entries []fileEntry
	for _, p := range paths {
		fi, err := os.Stat(p)
		if err != nil {
			// skip files we can't stat
			continue
		}
		if fi.IsDir() {
			// skip directories
			continue
		}
		entries = append(entries, fileEntry{
			Path: p,
			Name: fi.Name(),
			Size: fi.Size(),
		})
	}
	if len(entries) == 0 {
		return ""
	}

	// create mux and register handlers per-file using BrowserHandler
	mux := http.NewServeMux()

	var fileNames []string
	for _, e := range entries {
		escaped := url.PathEscape(e.Name) // route-safe filename
		route := "/" + escaped
		downloadRoute := "/download/" + escaped

		// BrowserHandler expects (filePath, fileName, fileSize)
		bh := NewBrowserHandler(e.Path, e.Name, e.Size)

		// register both routes so template links work and existing direct routes still work
		mux.Handle(route, bh)
		mux.Handle(downloadRoute, bh)

		fileNames = append(fileNames, e.Name)
	}

	// NOTE: upload route is intentionally NOT registered here.
	// If you want uploads enabled, call RegisterUploadHandler(mux) from here (see instructions below).

	// === root handler: render templates/webpage.html with real file list ===
	mux.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		// only serve exact root here; file routes handled above
		if r.URL.Path != "/" {
			http.NotFound(w, r)
			return
		}

		// template helper "div" used by your template
		funcMap := template.FuncMap{
			"div": func(a interface{}, b float64) float64 {
				switch v := a.(type) {
				case int:
					return float64(v) / b
				case int64:
					return float64(v) / b
				case float64:
					return v / b
				default:
					return 0.0
				}
			},
		}

		// parse template from templates/webpage.html
		tmplPath := filepath.Join("templates", "webpage.html")
		tmpl, err := template.New("webpage.html").Funcs(funcMap).ParseFiles(tmplPath)
		if err != nil {
			// fallback: inline index if template missing or parse error
			w.Header().Set("Content-Type", "text/html; charset=utf-8")
			fmt.Fprintf(w, "<!doctype html><html><head><meta charset='utf-8'><title>Files</title></head><body>")
			fmt.Fprintf(w, "<h1>Shared files</h1><ul>")
			for _, n := range fileNames {
				escaped := url.PathEscape(n)
				link := fmt.Sprintf("/%s", escaped)
				fmt.Fprintf(w, "<li><a href=\"%s\">%s</a> (%.2f MB)</li>", link, n, float64(getFileSizeByName(entries, n))/(1024*1024))
			}
			fmt.Fprintf(w, "</ul></body></html>")
			return
		}

		// prepare template data
		type tFile struct {
			FileName string
			FileSize int64
		}
		type pageData struct {
			Files     []tFile
			ServerURL string
		}
		files := make([]tFile, 0, len(entries))
		for _, e := range entries {
			files = append(files, tFile{FileName: e.Name, FileSize: e.Size})
		}

		// compute server base URL (no filename)
		port := listener.Addr().(*net.TCPAddr).Port
		host := getLocalIPv4()
		serverURL := fmt.Sprintf("http://%s:%d", host, port)

		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		if err := tmpl.ExecuteTemplate(w, "webpage.html", pageData{Files: files, ServerURL: serverURL}); err != nil {
			http.Error(w, "template render error", http.StatusInternalServerError)
		}
	})
	// === end root handler ===

	// Listen on all interfaces with a random free port
	l, err := net.Listen("tcp", "0.0.0.0:0")
	if err != nil {
		return ""
	}

	// Save listener & server reference so StopServer can shutdown
	listener = l
	srv = &http.Server{
		Handler: mux,
	}

	// Start server in background goroutine
	go func() {
		// Serve will return when listener is closed or server shuts down
		if err := srv.Serve(listener); err != nil && err != http.ErrServerClosed {
			_ = err
		}
	}()

	// Build returned BASE URL (no filename path) using machine's LAN IP
	port := listener.Addr().(*net.TCPAddr).Port
	host := getLocalIPv4() // returns a LAN IP if available, otherwise 127.0.0.1
	baseURL := fmt.Sprintf("http://%s:%d", host, port)

	// announce using the discovered host (best-effort)
	announcePeerLocal(host, port, fileNames)

	return baseURL
}

// StopServer gracefully shuts down the server started by StartFileServer.
func StopServer() {
	if srv == nil {
		return
	}
	// shutdown with a short timeout
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	_ = srv.Shutdown(ctx)
	// Close listener if still open
	if listener != nil {
		_ = listener.Close()
	}
	srv = nil
	listener = nil
}

// Helper: get local non-loopback IPv4 (best-effort). Returns "127.0.0.1" if none found.
func getLocalIPv4() string {
	ifaces, err := net.Interfaces()
	if err != nil {
		return "127.0.0.1"
	}
	for _, iface := range ifaces {
		// skip down or loopback interfaces
		if iface.Flags&net.FlagUp == 0 || iface.Flags&net.FlagLoopback != 0 {
			continue
		}
		addrs, err := iface.Addrs()
		if err != nil {
			continue
		}
		for _, a := range addrs {
			var ip net.IP
			switch v := a.(type) {
			case *net.IPNet:
				ip = v.IP
			case *net.IPAddr:
				ip = v.IP
			default:
				continue
			}
			if ip == nil || ip.IsLoopback() {
				continue
			}
			ip = ip.To4()
			if ip == nil {
				continue // not IPv4
			}
			return ip.String()
		}
	}
	return "127.0.0.1"
}

// Helper: get file size by name from entries slice
func getFileSizeByName(entries []fileEntry, name string) int64 {
	for _, e := range entries {
		if e.Name == name {
			return e.Size
		}
	}
	return 0
}

// announcePeerLocal: self-contained announce function (same behaviour as original announcePeer)
func announcePeerLocal(ip string, port int, files []string) {
	go func() {
		addr := "239.0.0.250:9999"
		udpAddr, _ := net.ResolveUDPAddr("udp4", addr)
		conn, err := net.DialUDP("udp4", nil, udpAddr)
		if err != nil {
			// best-effort: do not crash the server
			return
		}
		defer conn.Close()
		ann := PeerAnnouncement{IP: ip, Port: port, Files: files}
		b, _ := json.Marshal(ann)
		for {
			_, _ = conn.Write(b)
			time.Sleep(5 * time.Second)
		}
	}()
}
