package core

import (
	"context"
	"encoding/json"
	"fmt"
	"net"
	"net/netip"
	"sort"
	"strings"
	"sync"
	"time"
)

// Rotas: cada conexão sai pela tailnet (tsnet) ou direto pela rede do
// aparelho (Wi-Fi de casa). Regras, em ordem:
//  1. host marcado como local pelo app (SetLocalHosts) -> direto;
//  2. IP privado (192.168.x, 10.x, 172.16-31.x, link-local) ou nome .local,
//     .lan, .home.arpa, .localdomain -> direto;
//  3. tailnet ligada -> tsnet;
//  4. senão -> direto (modo só rede local, sem Tailscale).

var (
	routeMu    sync.Mutex
	localHosts = map[string]bool{}
)

// SetLocalHosts define os hosts que sempre vão direto pela rede local
// (lista separada por vírgula ou quebra de linha).
func SetLocalHosts(list string) {
	m := map[string]bool{}
	for _, h := range strings.FieldsFunc(list, func(r rune) bool { return r == ',' || r == '\n' || r == ' ' }) {
		m[strings.ToLower(strings.TrimSuffix(h, "."))] = true
	}
	routeMu.Lock()
	localHosts = m
	routeMu.Unlock()
}

func isLocalHost(host string) bool {
	h := strings.ToLower(strings.TrimSuffix(host, "."))
	routeMu.Lock()
	marked := localHosts[h]
	routeMu.Unlock()
	if marked {
		return true
	}
	if ip, err := netip.ParseAddr(strings.Trim(h, "[]")); err == nil {
		return ip.IsPrivate() && !isTailscaleIP(ip) || ip.IsLinkLocalUnicast() || ip.IsLoopback()
	}
	for _, suf := range []string{".local", ".lan", ".home.arpa", ".localdomain", ".home"} {
		if strings.HasSuffix(h, suf) {
			return true
		}
	}
	return false
}

// 100.64.0.0/10 e fd7a:115c:a1e0::/48 são da Tailscale.
func isTailscaleIP(ip netip.Addr) bool {
	return netip.MustParsePrefix("100.64.0.0/10").Contains(ip) ||
		netip.MustParsePrefix("fd7a:115c:a1e0::/48").Contains(ip)
}

var direct = &net.Dialer{Timeout: 15 * time.Second, KeepAlive: 30 * time.Second}

// dial é usado por todas as conexões (SSH, HTTP, proxy web).
func dial(ctx context.Context, network, addr string) (net.Conn, error) {
	host, _, err := net.SplitHostPort(addr)
	if err != nil {
		host = addr
	}
	if !isLocalHost(host) {
		mu.Lock()
		s := srv
		mu.Unlock()
		if s != nil {
			return s.Dial(ctx, network, addr)
		}
	}
	return direct.DialContext(ctx, network, addr)
}

// Via diz por onde uma conexão para host sairia: "local" ou "tailnet".
func Via(host string) string {
	if isLocalHost(host) {
		return "local"
	}
	mu.Lock()
	defer mu.Unlock()
	if srv != nil {
		return "tailnet"
	}
	return "local"
}

// PingMs testa host:port com tempo limite em ms (-1 = sem resposta).
func PingMs(host string, port, timeoutMs int) int {
	ctx, cancel := context.WithTimeout(context.Background(), time.Duration(timeoutMs)*time.Millisecond)
	defer cancel()
	start := time.Now()
	c, err := dial(ctx, "tcp", splitHostPort(host, port))
	if err != nil {
		return -1
	}
	c.Close()
	return int(time.Since(start).Milliseconds())
}

type lanHost struct {
	IP   string `json:"ip"`
	Name string `json:"name,omitempty"`
	Ms   int    `json:"ms"`
}

// ScanLAN procura máquinas com a porta aberta nas redes locais do aparelho
// (Wi-Fi/Ethernet, até /24). Devolve JSON [{"ip","name","ms"}].
func ScanLAN(port, timeoutMs int) (string, error) {
	ifs, err := platformInterfaces()
	if err != nil {
		return "", err
	}
	var targets []netip.Addr
	seen := map[netip.Addr]bool{}
	for _, it := range ifs {
		if it.Interface.Flags&net.FlagUp == 0 || it.Interface.Flags&net.FlagLoopback != 0 {
			continue
		}
		name := it.Interface.Name
		if strings.HasPrefix(name, "rmnet") || strings.HasPrefix(name, "tun") || strings.HasPrefix(name, "ccmni") {
			continue // dados móveis e VPN
		}
		for _, a := range it.AltAddrs {
			ipn, ok := a.(*net.IPNet)
			if !ok {
				continue
			}
			ip, ok := netip.AddrFromSlice(ipn.IP.To4())
			if !ok || !ip.IsPrivate() || isTailscaleIP(ip) {
				continue
			}
			ones, _ := ipn.Mask.Size()
			if ones < 24 {
				ones = 24 // redes maiores: só o /24 do aparelho
			}
			pfx := netip.PrefixFrom(ip, ones).Masked()
			for a := pfx.Addr().Next(); pfx.Contains(a); a = a.Next() {
				if a == ip || seen[a] {
					continue
				}
				seen[a] = true
				targets = append(targets, a)
			}
		}
	}
	if len(targets) == 0 {
		return "", fmt.Errorf("NO_LAN")
	}
	var (
		wg  sync.WaitGroup
		rmu sync.Mutex
		out []lanHost
		sem = make(chan struct{}, 64)
	)
	for _, a := range targets {
		wg.Add(1)
		sem <- struct{}{}
		go func(a netip.Addr) {
			defer wg.Done()
			defer func() { <-sem }()
			ctx, cancel := context.WithTimeout(context.Background(), time.Duration(timeoutMs)*time.Millisecond)
			defer cancel()
			start := time.Now()
			c, err := direct.DialContext(ctx, "tcp", netip.AddrPortFrom(a, uint16(port)).String())
			if err != nil {
				return
			}
			c.Close()
			h := lanHost{IP: a.String(), Ms: int(time.Since(start).Milliseconds())}
			rctx, rc := context.WithTimeout(context.Background(), 800*time.Millisecond)
			if names, err := net.DefaultResolver.LookupAddr(rctx, h.IP); err == nil && len(names) > 0 {
				h.Name = strings.TrimSuffix(names[0], ".")
			}
			rc()
			rmu.Lock()
			out = append(out, h)
			rmu.Unlock()
		}(a)
	}
	wg.Wait()
	sort.Slice(out, func(i, j int) bool {
		return netip.MustParseAddr(out[i].IP).Less(netip.MustParseAddr(out[j].IP))
	})
	b, _ := json.Marshal(out)
	return string(b), nil
}
