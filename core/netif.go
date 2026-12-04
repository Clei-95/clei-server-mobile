package core

import (
	"encoding/json"
	"errors"
	"net"

	"tailscale.com/net/netmon"
)

// Formato enviado pelo Kotlin (java.net.NetworkInterface):
// [{"name":"wlan0","index":30,"mtu":1500,"up":true,"loopback":false,
//   "p2p":false,"multicast":true,"broadcast":true,"addrs":["192.168.0.5/24"]}]
type jsonIf struct {
	Name      string   `json:"name"`
	Index     int      `json:"index"`
	MTU       int      `json:"mtu"`
	Up        bool     `json:"up"`
	Loopback  bool     `json:"loopback"`
	P2P       bool     `json:"p2p"`
	Multicast bool     `json:"multicast"`
	Broadcast bool     `json:"broadcast"`
	Addrs     []string `json:"addrs"`
}

func platformInterfaces() ([]netmon.Interface, error) {
	if plat == nil {
		return nil, errors.New("platform não registrada")
	}
	var in []jsonIf
	if err := json.Unmarshal([]byte(plat.GetInterfaces()), &in); err != nil {
		return nil, err
	}
	out := make([]netmon.Interface, 0, len(in))
	for _, j := range in {
		var flags net.Flags
		if j.Up {
			flags |= net.FlagUp | net.FlagRunning
		}
		if j.Loopback {
			flags |= net.FlagLoopback
		}
		if j.P2P {
			flags |= net.FlagPointToPoint
		}
		if j.Multicast {
			flags |= net.FlagMulticast
		}
		if j.Broadcast {
			flags |= net.FlagBroadcast
		}
		addrs := []net.Addr{}
		for _, a := range j.Addrs {
			ip, ipnet, err := net.ParseCIDR(a)
			if err != nil {
				continue
			}
			ipnet.IP = ip
			addrs = append(addrs, ipnet)
		}
		out = append(out, netmon.Interface{
			Interface: &net.Interface{Index: j.Index, MTU: j.MTU, Name: j.Name, Flags: flags},
			AltAddrs:  addrs,
		})
	}
	return out, nil
}
