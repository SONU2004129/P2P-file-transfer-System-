package handlers

import (
	"encoding/json"
	"fmt"
	"io"
	"mime"
	"mime/multipart"
	"net/http"
	"os"
	"path"
	"path/filepath"
	"strings"
	"sync"
)

var uploadBufPool = sync.Pool{
	New: func() any {
		buf := make([]byte, 256*1024) // 256 KB streaming buffer
		return &buf
	},
}

func extractSafeUploadPath(part *multipart.Part) string {
	rawName := ""
	if cd := part.Header.Get("Content-Disposition"); cd != "" {
		if _, params, err := mime.ParseMediaType(cd); err == nil {
			rawName = params["filename"]
		}
	}
	if rawName == "" {
		rawName = part.FileName()
	}
	if rawName == "" {
		return ""
	}

	normalized := strings.ReplaceAll(rawName, "\\", "/")
	cleaned := path.Clean("/" + normalized)
	cleaned = strings.TrimPrefix(cleaned, "/")
	if cleaned == "" || cleaned == "." {
		return ""
	}
	return filepath.FromSlash(cleaned)
}

// RegisterUploadHandler adds a /upload POST endpoint to the provided mux.
// It streams incoming multipart files (field name "files") directly to the "uploads/" directory.
func RegisterUploadHandler(mux *http.ServeMux) {
	mux.HandleFunc("/upload", func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
			return
		}

		reader, err := r.MultipartReader()
		if err != nil {
			http.Error(w, "failed to read multipart stream: "+err.Error(), http.StatusBadRequest)
			return
		}

		const uploadsDir = "uploads"
		if err := os.MkdirAll(uploadsDir, 0755); err != nil {
			http.Error(w, "failed to create uploads directory", http.StatusInternalServerError)
			return
		}

		bufPtr := uploadBufPool.Get().(*[]byte)
		defer uploadBufPool.Put(bufPtr)
		buf := *bufPtr

		saved := []string{}
		logPrefix := fmt.Sprintf("[upload from %s]", r.RemoteAddr)

		for {
			part, err := reader.NextPart()
			if err == io.EOF {
				break
			}
			if err != nil {
				http.Error(w, "failed to read upload part: "+err.Error(), http.StatusBadRequest)
				return
			}

			if part.FormName() != "files" {
				_ = part.Close()
				continue
			}

			relPath := extractSafeUploadPath(part)
			if relPath == "" {
				_ = part.Close()
				continue
			}

			finalPath := filepath.Join(uploadsDir, relPath)
			tmpPath := finalPath + ".tmp"

			if err := os.MkdirAll(filepath.Dir(tmpPath), 0755); err != nil {
				_ = part.Close()
				fmt.Printf("%s create dir error: %v\n", logPrefix, err)
				http.Error(w, "Failed to create directory structure: "+err.Error(), http.StatusInternalServerError)
				return
			}

			out, err := os.Create(tmpPath)
			if err != nil {
				_ = part.Close()
				fmt.Printf("%s create tmp error: %v\n", logPrefix, err)
				http.Error(w, "Failed to create temp file: "+err.Error(), http.StatusInternalServerError)
				return
			}

			written, copyErr := io.CopyBuffer(out, part, buf)
			closeErr := out.Close()
			_ = part.Close()

			if copyErr != nil || closeErr != nil {
				_ = os.Remove(tmpPath)
				errToReport := copyErr
				if errToReport == nil {
					errToReport = closeErr
				}
				fmt.Printf("%s copy error: %v\n", logPrefix, errToReport)
				http.Error(w, "Failed to save file data: "+errToReport.Error(), http.StatusInternalServerError)
				return
			}

			if err := os.Rename(tmpPath, finalPath); err != nil {
				_ = os.Remove(tmpPath)
				fmt.Printf("%s rename error: %v\n", logPrefix, err)
				http.Error(w, "Failed to save final file: "+err.Error(), http.StatusInternalServerError)
				return
			}

			fmt.Printf("%s Saved %s (%d bytes)\n", logPrefix, finalPath, written)
			saved = append(saved, relPath)
		}

		if len(saved) == 0 {
			http.Error(w, "no files uploaded in 'files' field", http.StatusBadRequest)
			return
		}

		resp := map[string]interface{}{
			"ok":    true,
			"files": saved,
		}
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(resp)
	})
}
