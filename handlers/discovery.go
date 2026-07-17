package handlers

import (
	"context"
	"encoding/json"
	"fmt"
	"net"
	"sync"
	"time"
)

const discoveryAddr = "239.0.0.250:9999"

type PeerAnnouncement struct {
	IP    string   `json:"ip"`
	Port  int      `json:"port"`
	Files []string `json:"files"`
}

type Peer struct {
	IP       string
	Port     int
	Files    []string
	LastSeen time.Time
}

type DiscoveryService struct {
	peers map[string]*Peer
	mu    sync.RWMutex
}

func NewDiscoveryService() *DiscoveryService {
	return &DiscoveryService{
		peers: make(map[string]*Peer),
	}
}

// GetPeers returns a list of active peers (seen in the last 15 seconds)
func (ds *DiscoveryService) GetPeers() []Peer {
	ds.mu.RLock()
	defer ds.mu.RUnlock()

	var activePeers []Peer
	now := time.Now()
	for _, p := range ds.peers {
		if now.Sub(p.LastSeen) < 15*time.Second {
			activePeers = append(activePeers, *p)
		}
	}
	return activePeers
}

// StartBroadcasting sends announcements periodically
func (ds *DiscoveryService) StartBroadcasting(ctx context.Context, ip string, port int, fileNames []string) {
	go func() {
		udpAddr, err := net.ResolveUDPAddr("udp4", discoveryAddr)
		if err != nil {
			fmt.Println("Discovery: Error resolving UDP addr:", err)
			return
		}

		conn, err := net.DialUDP("udp4", nil, udpAddr)
		if err != nil {
			fmt.Println("Discovery: Error dialing UDP:", err)
			return
		}
		defer conn.Close()

		ticker := time.NewTicker(5 * time.Second)
		defer ticker.Stop()

		for {
			select {
			case <-ctx.Done():
				return
			case <-ticker.C:
				ann := PeerAnnouncement{IP: ip, Port: port, Files: fileNames}
				b, _ := json.Marshal(ann)
				conn.Write(b)
			}
		}
	}()
}

// StartListening listens for peer announcements
func (ds *DiscoveryService) StartListening(ctx context.Context, localIP string) {
	go func() {
		udpAddr, err := net.ResolveUDPAddr("udp4", discoveryAddr)
		if err != nil {
			return
		}

		conn, err := net.ListenMulticastUDP("udp4", nil, udpAddr)
		if err != nil {
			fmt.Println("Discovery: Listen error:", err)
			return
		}
		defer conn.Close()

		// Start a goroutine to cleanly close connection when ctx is done
		go func() {
			<-ctx.Done()
			conn.Close()
		}()

		buf := make([]byte, 2048)
		for {
			n, _, err := conn.ReadFromUDP(buf)
			if err != nil {
				if ctx.Err() != nil {
					return // context canceled
				}
				continue
			}

			var ann PeerAnnouncement
			if err := json.Unmarshal(buf[:n], &ann); err != nil {
				continue
			}

			// Ignore self
			if ann.IP == localIP {
				continue
			}

			ds.mu.Lock()
			ds.peers[ann.IP] = &Peer{
				IP:       ann.IP,
				Port:     ann.Port,
				Files:    ann.Files,
				LastSeen: time.Now(),
			}
			ds.mu.Unlock()
		}
	}()
}
