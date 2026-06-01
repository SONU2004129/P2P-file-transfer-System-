package utils

import (
	"fmt"
	"net/http"
	"time"
)

type ProgressWriter struct {
	Writer    http.ResponseWriter
	Total     int64
	Written   int64
	StartTime time.Time
}

func (pw *ProgressWriter) Write(p []byte) (int, error) {
	n, err := pw.Writer.Write(p)
	if err == nil {
		pw.Written += int64(n)

		// print on each MB boundary or when complete
		if pw.Written%(1*1024*1024) == 0 || pw.Written == pw.Total {
			// guard against zero total / zero elapsed time
			var percent float64
			if pw.Total > 0 {
				percent = float64(pw.Written) / float64(pw.Total) * 100
			} else {
				percent = 0
			}

			elapsed := time.Since(pw.StartTime).Seconds()
			if elapsed <= 0 {
				elapsed = 1e-6 // tiny epsilon to avoid div by zero
			}
			speed := float64(pw.Written) / (1024 * 1024) / elapsed

			mbWritten := float64(pw.Written) / (1024 * 1024)
			mbTotal := float64(pw.Total) / (1024 * 1024)

			fmt.Printf("\r📤 Progress: %.2f MB / %.2f MB (%.1f%%) - Speed: %.2f MB/s",
				mbWritten, mbTotal, percent, speed)
		}
	}
	return n, err
}
