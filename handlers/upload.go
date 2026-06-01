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

		// parse multipart form with a reasonable memory limit for non-file parts
		const maxMem = 200 << 20 // 200 MB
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
			src, err := fh.Open()
			if err != nil {
				fmt.Printf("[upload] open error: %v\n", err)
				continue
			}
			// create tmp file then rename
			tmpPath := filepath.Join("uploads", fh.Filename+".tmp")
			out, err := os.Create(tmpPath)
			if err != nil {
				src.Close()
				fmt.Printf("[upload] create tmp error: %v\n", err)
				continue
			}
			// stream copy
			written, err := io.Copy(out, src)
			out.Close()
			src.Close()
			if err != nil {
				fmt.Printf("[upload] copy error: %v\n", err)
				_ = os.Remove(tmpPath)
				continue
			}
			finalPath := filepath.Join("uploads", fh.Filename)
			if err := os.Rename(tmpPath, finalPath); err != nil {
				fmt.Printf("[upload] rename error: %v\n", err)
				_ = os.Remove(tmpPath)
				continue
			}
			fmt.Printf("[upload] saved %s (%d bytes)\n", finalPath, written)
			saved = append(saved, fh.Filename)
		}

		resp := map[string]interface{}{
			"ok":    len(saved) > 0,
			"files": saved,
		}
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(resp)
	})
}
