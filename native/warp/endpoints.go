package main

import (
	"math/rand/v2"
	"net/netip"
)

// Where WARP answers: Cloudflare's endpoint ranges and the UDP ports open on them.
// A network that blocks one address and port often lets another through.
var warpPrefixes = []netip.Prefix{
	netip.MustParsePrefix("162.159.192.0/24"),
	netip.MustParsePrefix("162.159.195.0/24"),
	netip.MustParsePrefix("188.114.96.0/24"),
	netip.MustParsePrefix("188.114.97.0/24"),
	netip.MustParsePrefix("188.114.98.0/24"),
	netip.MustParsePrefix("188.114.99.0/24"),
	netip.MustParsePrefix("2606:4700:d0::/64"),
	netip.MustParsePrefix("2606:4700:d1::/64"),
}

var warpPorts = []uint16{
	500, 854, 859, 864, 878, 880, 890, 891, 894, 903,
	908, 928, 934, 939, 942, 943, 945, 946, 955, 968,
	987, 988, 1002, 1010, 1014, 1018, 1070, 1074, 1180, 1387,
	1701, 1843, 2371, 2408, 2506, 3138, 3476, 3581, 3854, 4177,
	4198, 4233, 4500, 5279, 5956, 7103, 7152, 7156, 7281, 7559,
	8319, 8742, 8854, 8886,
}

var commonPorts = []uint16{2408, 500, 1701, 4500}

// randomEndpoint picks an address in one of the ranges and one of the ports.
// IPv6 ranges are drawn one time in six: many networks have no IPv6 route.
func randomEndpoint() netip.AddrPort {
	var prefix netip.Prefix
	if rand.IntN(6) == 0 {
		prefix = warpPrefixes[6+rand.IntN(2)]
	} else {
		prefix = warpPrefixes[rand.IntN(6)]
	}
	raw := prefix.Addr().As16()
	// The last byte: every range here is at least a /120 wide; .0 and .255 are skipped.
	raw[15] = byte(1 + rand.IntN(254))
	addr := netip.AddrFrom16(raw)
	if prefix.Addr().Is4() {
		addr = addr.Unmap()
	}
	return netip.AddrPortFrom(addr, warpPorts[rand.IntN(len(warpPorts))])
}

// accountEndpoints are the addresses Cloudflare named for this account, on the
// ports it named or the usual four.
func accountEndpoints(acc *Account) []netip.AddrPort {
	var out []netip.AddrPort
	ports := commonPorts
	if len(acc.Ports) > 0 {
		ports = nil
		for _, p := range acc.Ports {
			if p > 0 && p < 65536 {
				ports = append(ports, uint16(p))
			}
		}
	}
	for _, s := range acc.Endpoints {
		ip, ok := hostOf(s)
		if !ok {
			continue
		}
		for _, p := range ports {
			out = append(out, netip.AddrPortFrom(ip, p))
		}
	}
	return out
}
