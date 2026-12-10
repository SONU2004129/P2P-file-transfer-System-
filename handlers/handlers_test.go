package handlers

import (
	"bytes"
	"encoding/json"
	"io"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
	"testing/fstest"
)

func TestIsVirtualAdapter(t *testing.T) {
	if !isVirtualAdapter("vEthernet (WSL)") {
		t.Fatal("expected vEthernet (WSL) to be detected as virtual")
	}
	if isVirtualAdapter("Wi-Fi") {
		t.Fatal("expected Wi-Fi not to be detected as virtual")
	}
}

func TestExtractSafeUploadPath(t *testing.T) {
	var body bytes.Buffer
	mw := multipart.NewWriter(&body)
	h := make(map[string][]string)
	h["Content-Disposition"] = []string{`form-data; name="files"; filename="../../Manga/ch1.cbz"`}
	pw, err := mw.CreatePart(h)
	if err != nil {
		t.Fatal(err)
	}
	_, _ = pw.Write([]byte("abc"))
	_ = mw.Close()

	mr := multipart.NewReader(&body, mw.Boundary())
	part, err := mr.NextPart()
	if err != nil {
		t.Fatal(err)
	}
	got := extractSafeUploadPath(part)
	want := filepath.Join("Manga", "ch1.cbz")
	if got != want {
		t.Fatalf("got %q, want %q", got, want)
	}
}

func TestStreamingUploadHandler(t *testing.T) {
	origDir, err := os.Getwd()
	if err != nil {
		t.Fatal(err)
	}
	tmpDir := t.TempDir()
	if err := os.Chdir(tmpDir); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.Chdir(origDir) })

	var body bytes.Buffer
	mw := multipart.NewWriter(&body)
	fw, err := mw.CreateFormFile("files", "Comics/issue1.cbz")
	if err != nil {
		t.Fatal(err)
	}
	payload := []byte("cbz-binary-payload")
	_, _ = fw.Write(payload)
	_ = mw.Close()

	mux := http.NewServeMux()
	RegisterUploadHandler(mux)

	req := httptest.NewRequest(http.MethodPost, "/upload", &body)
	req.Header.Set("Content-Type", mw.FormDataContentType())
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, req)

	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200, got %d: %s", rec.Code, rec.Body.String())
	}

	savedBytes, err := os.ReadFile(filepath.Join(tmpDir, "uploads", "Comics", "issue1.cbz"))
	if err != nil {
		t.Fatalf("expected saved file in uploads/Comics/issue1.cbz: %v", err)
	}
	if !bytes.Equal(savedBytes, payload) {
		t.Fatalf("file content mismatch: got %q", savedBytes)
	}
}

func TestServerApiAndRangeDownload(t *testing.T) {
	tmpDir := t.TempDir()
	samplePath := filepath.Join(tmpDir, "video.mp4")
	sampleData := []byte("0123456789ABCDEF")
	if err := os.WriteFile(samplePath, sampleData, 0644); err != nil {
		t.Fatal(err)
	}

	assets := fstest.MapFS{
		"templates/webpage.html": {Data: []byte("<html>{{range .Files}}{{.FileName}}{{end}}</html>")},
		"templates/browser.html": {Data: []byte("<html>{{.FileName}}</html>")},
		"static/css/webpage.css": {Data: []byte("body{}")},
	}

	srv, err := NewP2PServerFromFiles([]FileInput{{
		Path: samplePath,
		Name: "video.mp4",
		Size: int64(len(sampleData)),
	}}, assets)
	if err != nil {
		t.Fatal(err)
	}
	defer srv.Stop()

	if srv.TotalSize() != int64(len(sampleData)) {
		t.Fatalf("TotalSize = %d, want %d", srv.TotalSize(), len(sampleData))
	}

	resp, err := http.Get(srv.BaseURL() + "/api/files")
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("/api/files status = %d", resp.StatusCode)
	}
	var list []map[string]any
	if err := json.NewDecoder(resp.Body).Decode(&list); err != nil {
		t.Fatal(err)
	}
	if len(list) != 1 || list[0]["name"] != "video.mp4" {
		t.Fatalf("unexpected api response: %+v", list)
	}

	req, _ := http.NewRequest(http.MethodGet, srv.BaseURL()+"/download/0", nil)
	req.Header.Set("Range", "bytes=4-7")
	rangeResp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer rangeResp.Body.Close()
	if rangeResp.StatusCode != http.StatusPartialContent {
		t.Fatalf("expected 206 Partial Content, got %d", rangeResp.StatusCode)
	}
	part, _ := io.ReadAll(rangeResp.Body)
	if string(part) != "4567" {
		t.Fatalf("expected range bytes 4567, got %q", part)
	}
}
