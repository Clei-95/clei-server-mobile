package core

import "testing"

func TestIsLocalHost(t *testing.T) {
	SetLocalHosts("nas, Servidor-Casa")
	defer SetLocalHosts("")
	cases := map[string]bool{
		"192.168.1.10":       true,
		"10.0.0.5":           true,
		"172.20.3.4":         true,
		"169.254.1.1":        true,
		"100.101.102.103":    false, // Tailscale
		"fd7a:115c:a1e0::1":  false, // Tailscale
		"meuservidor":        false, // MagicDNS
		"meuservidor.ts.net": false,
		"nas":                true, // marcado pelo app
		"servidor-casa":      true, // sem diferenciar maiúsculas
		"pi.local":           true,
		"router.lan":         true,
		"8.8.8.8":            false,
	}
	for h, want := range cases {
		if got := isLocalHost(h); got != want {
			t.Errorf("isLocalHost(%q) = %v, quero %v", h, got, want)
		}
	}
}

func TestViaSemTailnet(t *testing.T) {
	if v := Via("meuservidor"); v != "local" {
		t.Errorf("sem tailnet ligada tudo sai direto, veio %q", v)
	}
}
