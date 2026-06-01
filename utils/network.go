package utils

import (
	"log"
	"net"
	"os/exec"
	"runtime"
	"strings"
)

// GetActiveLocalIP returns a candidate local IPv4 address (private LAN).
// This version logs all candidate IPs it found so you can debug connectivity.
func GetActiveLocalIP() string {
	interfaces, err := net.Interfaces()
	if err != nil {
		log.Printf("Error getting interfaces: %v", err)
		return ""
	}

	var candidates []string

	for _, iface := range interfaces {
		name := iface.Name
		// skip down/loopback/virtual interfaces
		if (iface.Flags&net.FlagUp) == 0 ||
			(iface.Flags&net.FlagLoopback) != 0 ||
			contains(name, []string{"vmware", "virtual", "veth", "vEthernet", "loopback", "docker", "wsl"}) {
			continue
		}

		addrs, err := iface.Addrs()
		if err != nil {
			continue
		}

		for _, addr := range addrs {
			var ip net.IP
			switch v := addr.(type) {
			case *net.IPNet:
				ip = v.IP
			case *net.IPAddr:
				ip = v.IP
			}
			if ip == nil || ip.IsLoopback() {
				continue
			}
			ip = ip.To4()
			if ip == nil {
				// not IPv4
				continue
			}
			// private LAN ranges
			if ip[0] == 192 || ip[0] == 10 || (ip[0] == 172 && ip[1] >= 16 && ip[1] <= 31) {
				candidates = append(candidates, ip.String())
			}
		}
	}

	if len(candidates) == 0 {
		log.Printf("GetActiveLocalIP: no candidate local IPs found")
		return ""
	}

	log.Printf("GetActiveLocalIP: candidate local IPs: %v", candidates)
	// choose the first candidate by default
	chosen := candidates[0]
	log.Printf("GetActiveLocalIP: chosen local IP: %s", chosen)
	return chosen
}

func contains(s string, list []string) bool {
	s = strings.ToLower(s)
	for _, w := range list {
		w = strings.ToLower(w)
		if strings.Contains(s, w) {
			return true
		}
	}
	return false
}

func OpenBrowser(url string) {
	var cmd *exec.Cmd
	switch runtime.GOOS {
	case "windows":
		cmd = exec.Command("cmd", "/c", "start", url)
	case "darwin":
		cmd = exec.Command("open", url)
	default:
		cmd = exec.Command("xdg-open", url)
	}

	if err := cmd.Start(); err != nil {
		log.Printf("⚠️ Could not open browser: %v", err)
	}
}
