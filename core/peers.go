package core

import (
	"context"
	"encoding/json"
	"sort"
	"strings"
	"time"
)

type peerInfo struct {
	Name     string   `json:"name"`     // nome MagicDNS curto (ex.: meuservidor)
	DNSName  string   `json:"dnsName"`  // FQDN (ex.: meuservidor.xxx.ts.net)
	HostName string   `json:"hostName"` // hostname informado pela máquina
	OS       string   `json:"os"`
	IPs      []string `json:"ips"`
	Online   bool     `json:"online"`
	LastSeen int64    `json:"lastSeen,omitempty"` // unix, só se offline
}

// Peers lista as máquinas da tailnet em JSON (online primeiro, depois por nome).
func Peers() (string, error) {
	s, err := server()
	if err != nil {
		return "", err
	}
	lc, err := s.LocalClient()
	if err != nil {
		return "", err
	}
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	st, err := lc.Status(ctx)
	if err != nil {
		return "", err
	}
	out := make([]peerInfo, 0, len(st.Peer))
	for _, p := range st.Peer {
		dns := strings.TrimSuffix(p.DNSName, ".")
		name := dns
		if i := strings.IndexByte(dns, '.'); i > 0 {
			name = dns[:i]
		}
		if name == "" {
			name = p.HostName
		}
		pi := peerInfo{Name: name, DNSName: dns, HostName: p.HostName, OS: p.OS, Online: p.Online}
		for _, ip := range p.TailscaleIPs {
			pi.IPs = append(pi.IPs, ip.String())
		}
		if !p.Online && !p.LastSeen.IsZero() {
			pi.LastSeen = p.LastSeen.Unix()
		}
		out = append(out, pi)
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].Online != out[j].Online {
			return out[i].Online
		}
		return out[i].Name < out[j].Name
	})
	b, _ := json.Marshal(out)
	return string(b), nil
}
