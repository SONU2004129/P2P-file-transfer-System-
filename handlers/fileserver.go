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
	"strconv"
	"strings"
	"time"
)

type FileInput struct {
	Path string
	Name string
	Size int64
}

type fileEntry struct {
	ID      string
	Path    string
	Name    string
	Size    int64
	ModTime time.Time
}

type pageFile struct {
	ID       string
	FileName string
	FileSize int64
}

type P2PServer struct {
	server       *http.Server
	listener     net.Listener
	discovery    *DiscoveryService
	cancelFunc   context.CancelFunc
	baseURL      string
	templateRoot *template.Template
	entries      []fileEntry
	entryMap     map[string]fileEntry
	pageFiles    []pageFile
	apiFilesJSON []byte
	totalSize    int64
}

// NewP2PServer creates and starts a new file server from file paths.
func NewP2PServer(paths []string, embeddedAssets fs.FS) (*P2PServer, error) {
	if len(paths) == 0 {
		return nil, fmt.Errorf("no paths provided")
	}

	inputs := make([]FileInput, 0, len(paths))
	for _, p := range paths {
		fi, err := os.Stat(p)
		if err != nil || fi.IsDir() {
			continue
		}
		inputs = append(inputs, FileInput{
			Path: p,
			Name: fi.Name(),
			Size: fi.Size(),
		})
	}
	return NewP2PServerFromFiles(inputs, embeddedAssets)
}

// NewP2PServerFromFiles creates and starts a new file server using pre-scanned metadata (avoids duplicate os.Stat calls).
func NewP2PServerFromFiles(inputs []FileInput, embeddedAssets fs.FS) (*P2PServer, error) {
	if len(inputs) == 0 {
		return nil, fmt.Errorf("no paths provided")
	}

	entries := make([]fileEntry, 0, len(inputs))
	entryMap := make(map[string]fileEntry, len(inputs))
	pageFiles := make([]pageFile, 0, len(inputs))
	var fileNames []string
	var totalSize int64

	type apiFile struct {
		ID   string `json:"id"`
		Name string `json:"name"`
		Size int64  `json:"size"`
		URL  string `json:"url"`
	}
	apiList := make([]apiFile, 0, len(inputs))

	for i, inp := range inputs {
		if inp.Path == "" {
			continue
		}
		id := strconv.Itoa(i)
		e := fileEntry{
			ID:   id,
			Path: inp.Path,
			Name: inp.Name,
			Size: inp.Size,
		}
		entries = append(entries, e)
		entryMap[id] = e
		pageFiles = append(pageFiles, pageFile{
			ID:       id,
			FileName: inp.Name,
			FileSize: inp.Size,
		})
		apiList = append(apiList, apiFile{
			ID:   id,
			Name: inp.Name,
			Size: inp.Size,
			URL:  "/download/" + id,
		})
		totalSize += inp.Size

		if len(fileNames) < 5 {
			fileNames = append(fileNames, inp.Name)
		} else if len(fileNames) == 5 {
			fileNames = append(fileNames, fmt.Sprintf("...and %d more", len(inputs)-5))
		}
	}
	if len(entries) == 0 {
		return nil, fmt.Errorf("no valid files to share")
	}

	apiJSON, err := json.Marshal(apiList)
	if err != nil {
		apiJSON = []byte("[]")
	}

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

	l, err := net.Listen("tcp", "0.0.0.0:0")
	if err != nil {
		return nil, err
	}
	port := l.Addr().(*net.TCPAddr).Port
	host := getLocalIPv4()
	baseURL := fmt.Sprintf("http://%s:%d", host, port)

	ctx, cancel := context.WithCancel(context.Background())
	discovery := NewDiscoveryService()
	discovery.StartListening(ctx, host)
	discovery.StartBroadcasting(ctx, host, port, fileNames)

	mux := http.NewServeMux()
	staticSub, err := fs.Sub(embeddedAssets, "static")
	if err == nil {
		mux.Handle("/static/", http.StripPrefix("/static/", http.FileServer(http.FS(staticSub))))
	}
	RegisterUploadHandler(mux)

	s := &P2PServer{
		listener:     l,
		discovery:    discovery,
		cancelFunc:   cancel,
		baseURL:      baseURL,
		templateRoot: tmpl,
		entries:      entries,
		entryMap:     entryMap,
		pageFiles:    pageFiles,
		apiFilesJSON: apiJSON,
		totalSize:    totalSize,
	}

	mux.HandleFunc("/api/files", s.handleApiFiles)
	mux.HandleFunc("/download/", s.handleDownload)
	mux.HandleFunc("/f/", s.handleFileView)
	mux.HandleFunc("/", s.handleRoot)

	s.server = &http.Server{Handler: mux}

	go func() {
		if err := s.server.Serve(l); err != nil && err != http.ErrServerClosed {
			fmt.Printf("Server stopped: %v\n", err)
		}
	}()

	return s, nil
}

// TotalSize returns the combined byte size of all hosted files.
func (s *P2PServer) TotalSize() int64 {
	return s.totalSize
}

// BaseURL returns the server URL.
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

// Stop gracefully shuts down the server and discovery background tasks.
func (s *P2PServer) Stop() {
	if s.cancelFunc != nil {
		s.cancelFunc()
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

func (s *P2PServer) handleApiFiles(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Access-Control-Allow-Origin", "*")
	_, _ = w.Write(s.apiFilesJSON)
}

func (s *P2PServer) handleRoot(w http.ResponseWriter, r *http.Request) {
	if r.URL.Path != "/" {
		http.NotFound(w, r)
		return
	}

	data := struct {
		Files     []pageFile
		ServerURL string
		Peers     []Peer
	}{
		Files:     s.pageFiles,
		ServerURL: s.baseURL,
		Peers:     s.discovery.GetPeers(),
	}

	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	if err := s.templateRoot.ExecuteTemplate(w, "webpage.html", data); err != nil {
		http.Error(w, "template render error", http.StatusInternalServerError)
	}
}

func (s *P2PServer) getFileByID(idStr string) (fileEntry, bool) {
	e, ok := s.entryMap[idStr]
	return e, ok
}

func (s *P2PServer) handleDownload(w http.ResponseWriter, r *http.Request) {
	idStr := r.URL.Path[len("/download/"):]
	e, ok := s.getFileByID(idStr)
	if !ok {
		http.NotFound(w, r)
		return
	}

	f, err := os.Open(e.Path)
	if err != nil {
		http.NotFound(w, r)
		return
	}
	defer f.Close()

	fi, err := f.Stat()
	if err != nil || fi.IsDir() {
		http.NotFound(w, r)
		return
	}

	w.Header().Set("Content-Disposition", fmt.Sprintf("attachment; filename=%q", e.Name))
	w.Header().Set("Cache-Control", "no-cache")
	http.ServeContent(w, r, e.Name, fi.ModTime(), f)
}

func (s *P2PServer) handleFileView(w http.ResponseWriter, r *http.Request) {
	idStr := r.URL.Path[len("/f/"):]
	e, ok := s.getFileByID(idStr)
	if !ok {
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

// getLocalIPv4 returns the preferred non-virtual local IPv4 address of the machine.
func getLocalIPv4() string {
	// 1. Inspect network interfaces directly (works completely offline / hotspot without internet)
	ifaces, err := net.Interfaces()
	if err == nil {
		var preferredLAN string
		var fallbackIP string

		for _, iface := range ifaces {
			if iface.Flags&net.FlagUp == 0 || iface.Flags&net.FlagLoopback != 0 {
				continue
			}
			if isVirtualAdapter(iface.Name) {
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
				if ip == nil || ip.IsLoopback() || ip.IsLinkLocalUnicast() {
					continue
				}
				ip4 := ip.To4()
				if ip4 == nil {
					continue
				}
				ipStr := ip4.String()

				lowerName := strings.ToLower(iface.Name)
				if strings.Contains(lowerName, "wi-fi") ||
					strings.Contains(lowerName, "wlan") ||
					strings.Contains(lowerName, "wireless") ||
					strings.Contains(lowerName, "local area connection") {
					return ipStr
				}
				if preferredLAN == "" && (ip4[0] == 192 && ip4[1] == 168 || ip4[0] == 10) {
					preferredLAN = ipStr
				}
				if fallbackIP == "" {
					fallbackIP = ipStr
				}
			}
		}

		if preferredLAN != "" {
			return preferredLAN
		}
		if fallbackIP != "" {
			return fallbackIP
		}
	}

	// 2. Fallback: outbound UDP dial
	conn, err := net.Dial("udp", "8.8.8.8:80")
	if err == nil {
		defer conn.Close()
		if localAddr, ok := conn.LocalAddr().(*net.UDPAddr); ok {
			return localAddr.IP.String()
		}
	}

	return "127.0.0.1"
}

func isVirtualAdapter(name string) bool {
	lower := strings.ToLower(name)
	virtualHints := []string{
		"vethernet",
		"wsl",
		"hyper-v",
		"vmware",
		"virtualbox",
		"vbox",
		"docker",
		"tailscale",
		"zerotier",
		"hamachi",
		"wireguard",
		"tun",
		"tap",
		"teredo",
		"isatap",
		"bluetooth",
		"npcap",
		"loopback",
	}
	for _, hint := range virtualHints {
		if strings.Contains(lower, hint) {
			return true
		}
	}
	return false
}
