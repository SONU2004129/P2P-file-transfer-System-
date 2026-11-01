package handlers

import (
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
)

// RegisterUploadHandler adds a /upload POST endpoint to the provided mux.
// It saves incoming multipart files (field name "files") to the "uploads/" directory.
// Returns nil on success (registration always succeeds); errors during upload are returned to client.
func RegisterUploadHandler(mux *http.ServeMux) {
	mux.HandleFunc("/upload", func(w http.ResponseWriter, r *http.Request) {
		// only accept POST
		if r.Method != http.MethodPost {
			http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
			return
		}

		// parse multipart form with a small memory limit (32 MB) to save RAM
		// Go automatically writes excess data to temporary files on disk
		const maxMem = 32 << 20 // 32 MB
		if err := r.ParseMultipartForm(maxMem); err != nil {
			http.Error(w, "failed to parse multipart form: "+err.Error(), http.StatusBadRequest)
			return
		}
		form := r.MultipartForm
		if form == nil || form.File == nil {
			http.Error(w, "no multipart form data", http.StatusBadRequest)
			return
		}
		files := form.File["files"]
		if len(files) == 0 {
			http.Error(w, "no files uploaded in 'files' field", http.StatusBadRequest)
			return
		}

		// ensure uploads directory exists
		if err := os.MkdirAll("uploads", 0755); err != nil {
			// non-fatal for registration, but fail uploads
			http.Error(w, "failed to create uploads directory", http.StatusInternalServerError)
			return
		}

		saved := []string{}
		for _, fh := range files {
			logPrefix := fmt.Sprintf("[upload from %s]", r.RemoteAddr)
			fmt.Printf("%s Starting upload for: %s (%d bytes)\n", logPrefix, fh.Filename, fh.Size)

			src, err := fh.Open()
			if err != nil {
				fmt.Printf("%s open error: %v\n", logPrefix, err)
				http.Error(w, "Failed to open file: "+err.Error(), http.StatusInternalServerError)
				return
			}
			
			tmpPath := filepath.Join("uploads", fh.Filename+".tmp")
			
			// Ensure the directory for this specific file exists (crucial for folder uploads)
			if err := os.MkdirAll(filepath.Dir(tmpPath), 0755); err != nil {
				src.Close()
				fmt.Printf("%s create dir error: %v\n", logPrefix, err)
				http.Error(w, "Failed to create directory structure: "+err.Error(), http.StatusInternalServerError)
				return
			}
			
			out, err := os.Create(tmpPath)
			if err != nil {
				src.Close()
				fmt.Printf("%s create tmp error: %v\n", logPrefix, err)
				http.Error(w, "Failed to create temp file: "+err.Error(), http.StatusInternalServerError)
				return
			}
			
			written, err := io.Copy(out, src)
			out.Close()
			src.Close()
			
			if err != nil {
				fmt.Printf("%s copy error: %v\n", logPrefix, err)
				_ = os.Remove(tmpPath)
				http.Error(w, "Failed to copy file data: "+err.Error(), http.StatusInternalServerError)
				return
			}
			
			finalPath := filepath.Join("uploads", fh.Filename)
			if err := os.Rename(tmpPath, finalPath); err != nil {
				fmt.Printf("%s rename error: %v\n", logPrefix, err)
				_ = os.Remove(tmpPath)
				http.Error(w, "Failed to save final file: "+err.Error(), http.StatusInternalServerError)
				return
			}
			
			fmt.Printf("%s Successfully saved %s (%d bytes)\n", logPrefix, finalPath, written)
			saved = append(saved, fh.Filename)
		}

		resp := map[string]interface{}{
			"ok":    true,
			"files": saved,
		}
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(resp)
	})
}
