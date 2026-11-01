package handlers

import (
	"context"
	"encoding/json"
	"fmt"
	"html/template"
	"io/fs"
	"net"
	"net/http"
	"os"
	"time"
)

type fileEntry struct {
	ID   string
	Path string
	Name string
	Size int64
}

type P2PServer struct {
	server       *http.Server
	listener     net.Listener
	discovery    *DiscoveryService
	cancelFunc   context.CancelFunc
	baseURL      string
	templateRoot *template.Template
	entries      []fileEntry
}

// NewP2PServer creates and starts a new file server
func NewP2PServer(paths []string, embeddedAssets fs.FS) (*P2PServer, error) {
	if len(paths) == 0 {
		return nil, fmt.Errorf("no paths provided")
	}

	// 1. Build file entries
	var entries []fileEntry
	var fileNames []string
	for i, p := range paths {
		fi, err := os.Stat(p)
		if err != nil || fi.IsDir() {
			continue
		}
		entries = append(entries, fileEntry{
			ID:   fmt.Sprintf("%d", i),
			Path: p, 
			Name: fi.Name(), 
			Size: fi.Size(),
		})
		
		if len(fileNames) < 5 {
			fileNames = append(fileNames, fi.Name())
		} else if len(fileNames) == 5 {
			fileNames = append(fileNames, fmt.Sprintf("...and %d more", len(paths)-5))
		}
	}
	if len(entries) == 0 {
		return nil, fmt.Errorf("no valid files to share")
	}

	// 2. Compile templates ONCE (zero disk I/O at runtime due to embed.FS)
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
	tmpl, err := template.New("webpage.html").Funcs(funcMap).ParseFS(embeddedAssets, "templates/*.html")
	if err != nil {
		return nil, fmt.Errorf("failed to parse embedded templates: %v", err)
	}

	// 3. Setup Networking
	l, err := net.Listen("tcp", "0.0.0.0:0")
	if err != nil {
		return nil, err
	}
	port := l.Addr().(*net.TCPAddr).Port
	host := getLocalIPv4()
	baseURL := fmt.Sprintf("http://%s:%d", host, port)

	// 4. Setup Discovery Service
	ctx, cancel := context.WithCancel(context.Background())
	discovery := NewDiscoveryService()
	discovery.StartListening(ctx, host)
	discovery.StartBroadcasting(ctx, host, port, fileNames)

	// 5. Setup Router
	mux := http.NewServeMux()

	// Static Files (embedded)
	staticSub, err := fs.Sub(embeddedAssets, "static")
	if err == nil {
		mux.Handle("/static/", http.StripPrefix("/static/", http.FileServer(http.FS(staticSub))))
	}

	// Upload handler
	RegisterUploadHandler(mux)

	s := &P2PServer{
		listener:     l,
		discovery:    discovery,
		cancelFunc:   cancel,
		baseURL:      baseURL,
		templateRoot: tmpl,
		entries:      entries,
	}

	// Dynamic handlers for downloading and viewing files safely
	mux.HandleFunc("/api/files", s.handleApiFiles)
	mux.HandleFunc("/download/", s.handleDownload)
	mux.HandleFunc("/f/", s.handleFileView)
	mux.HandleFunc("/", s.handleRoot)

	s.server = &http.Server{Handler: mux}

	// Start server
	go func() {
		if err := s.server.Serve(l); err != nil && err != http.ErrServerClosed {
			fmt.Printf("Server stopped: %v\n", err)
		}
	}()

	return s, nil
}

// BaseURL returns the server URL
func (s *P2PServer) BaseURL() string {
	return s.baseURL
}

// RefreshBaseURL re-evaluates the local IP (in case of network change) and updates the base URL.
func (s *P2PServer) RefreshBaseURL() string {
	if s.listener == nil {
		return s.baseURL
	}
	port := s.listener.Addr().(*net.TCPAddr).Port
	host := getLocalIPv4()
	s.baseURL = fmt.Sprintf("http://%s:%d", host, port)
	return s.baseURL
}

// Stop gracefully shuts down the server and discovery background tasks
func (s *P2PServer) Stop() {
	if s.cancelFunc != nil {
		s.cancelFunc() // Stops discovery goroutines
	}
	if s.server != nil {
		ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
		defer cancel()
		_ = s.server.Shutdown(ctx)
	}
	if s.listener != nil {
		_ = s.listener.Close()
	}
}

// handleApiFiles provides a JSON list of files for native MeghP2P mobile clients
func (s *P2PServer) handleApiFiles(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Access-Control-Allow-Origin", "*")
	type apiFile struct {
		ID   string `json:"id"`
		Name string `json:"name"`
		Size int64  `json:"size"`
		URL  string `json:"url"`
	}
	list := make([]apiFile, 0, len(s.entries))
	for _, e := range s.entries {
		list = append(list, apiFile{
			ID:   e.ID,
			Name: e.Name,
			Size: e.Size,
			URL:  fmt.Sprintf("/download/%s", e.ID),
		})
	}
	_ = json.NewEncoder(w).Encode(list)
}

// handleRoot serves the main webpage
func (s *P2PServer) handleRoot(w http.ResponseWriter, r *http.Request) {
	if r.URL.Path != "/" {
		http.NotFound(w, r)
		return
	}

	type tFile struct {
		ID       string
		FileName string
		FileSize int64
	}
	type pageData struct {
		Files     []tFile
		ServerURL string
		Peers     []Peer
	}

	files := make([]tFile, 0, len(s.entries))
	for _, e := range s.entries {
		files = append(files, tFile{ID: e.ID, FileName: e.Name, FileSize: e.Size})
	}

	data := pageData{
		Files:     files,
		ServerURL: s.baseURL,
		Peers:     s.discovery.GetPeers(),
	}

	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	if err := s.templateRoot.ExecuteTemplate(w, "webpage.html", data); err != nil {
		http.Error(w, "template render error", http.StatusInternalServerError)
	}
}

func (s *P2PServer) getFileByID(idStr string) *fileEntry {
	for _, e := range s.entries {
		if e.ID == idStr {
			return &e
		}
	}
	return nil
}

func (s *P2PServer) handleDownload(w http.ResponseWriter, r *http.Request) {
	idStr := r.URL.Path[len("/download/"):]
	e := s.getFileByID(idStr)
	if e == nil {
		http.NotFound(w, r)
		return
	}

	w.Header().Set("Content-Disposition", fmt.Sprintf("attachment; filename=\"%s\"", e.Name))
	w.Header().Set("Content-Type", "application/octet-stream")
	w.Header().Set("Content-Length", fmt.Sprintf("%d", e.Size))
	w.Header().Set("Cache-Control", "no-cache")

	http.ServeFile(w, r, e.Path)
}

func (s *P2PServer) handleFileView(w http.ResponseWriter, r *http.Request) {
	idStr := r.URL.Path[len("/f/"):]
	e := s.getFileByID(idStr)
	if e == nil {
		http.NotFound(w, r)
		return
	}

	data := struct {
		ID       string
		FileName string
		FileSize float64
		Host     string
	}{
		ID:       e.ID,
		FileName: e.Name,
		FileSize: float64(e.Size) / (1024 * 1024),
		Host:     r.Host,
	}

	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	if err := s.templateRoot.ExecuteTemplate(w, "browser.html", data); err != nil {
		fmt.Printf("Template execution error: %v\n", err)
	}
}

// Helper: get local non-loopback IPv4 (best-effort)
// getLocalIPv4 returns the preferred outbound IP address of the machine
func getLocalIPv4() string {
	// 1. Try resolving via outbound UDP dial (most reliable for primary interface)
	conn, err := net.Dial("udp", "8.8.8.8:80")
	if err == nil {
		defer conn.Close()
		localAddr := conn.LocalAddr().(*net.UDPAddr)
		return localAddr.IP.String()
	}

	// 2. Fallback: iterate over interfaces
	ifaces, err := net.Interfaces()
	if err != nil {
		return "127.0.0.1"
	}

	var fallbackIP string
	for _, iface := range ifaces {
		if iface.Flags&net.FlagUp == 0 || iface.Flags&net.FlagLoopback != 0 {
			continue
		}

		// Skip known virtual adapters
		name := iface.Name
		if isVirtualAdapter(name) {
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
			}
			if ip == nil || ip.IsLoopback() {
				continue
			}
			ip = ip.To4()
			if ip != nil {
				// Prefer the first non-virtual IP we find
				return ip.String()
			}
		}
	}
	
	if fallbackIP != "" {
		return fallbackIP
	}

	return "127.0.0.1"
}

func isVirtualAdapter(name string) bool {
	return false
}
