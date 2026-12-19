package main

import (
	"context"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"fmt"
	"net/netip"
	"strconv"
	"strings"
	"time"

	"golang.zx2c4.com/wireguard/conn"
	"golang.zx2c4.com/wireguard/device"
	"golang.zx2c4.com/wireguard/tun/netstack"
)

const tunnelMTU = 1280

// reservedBind writes Cloudflare's three reserved bytes into the header of each
// packet sent, and clears them from each one received, where WireGuard wants zeros.
type reservedBind struct {
	conn.Bind
	reserved [3]byte
}

func (b *reservedBind) Open(port uint16) ([]conn.ReceiveFunc, uint16, error) {
	fns, actual, err := b.Bind.Open(port)
	if err != nil {
		return nil, 0, err
	}
	wrapped := make([]conn.ReceiveFunc, len(fns))
	for i, fn := range fns {
		wrapped[i] = func(packets [][]byte, sizes []int, eps []conn.Endpoint) (int, error) {
			n, err := fn(packets, sizes, eps)
			for j := 0; j < n; j++ {
				if sizes[j] >= 4 {
					packets[j][1], packets[j][2], packets[j][3] = 0, 0, 0
				}
			}
			return n, err
		}
	}
	return wrapped, actual, nil
}

func (b *reservedBind) Send(bufs [][]byte, ep conn.Endpoint) error {
	for _, buf := range bufs {
		if len(buf) >= 4 {
			buf[1], buf[2], buf[3] = b.reserved[0], b.reserved[1], b.reserved[2]
		}
	}
	return b.Bind.Send(bufs, ep)
}

// tunnel is one WireGuard session to one WARP endpoint, with a network stack of
// its own to make connections through.
type tunnel struct {
	dev      *device.Device
	net      *netstack.Net
	endpoint netip.AddrPort
	peer     string // the endpoint's public key, in hex
}

func keyHex(b64 string) (string, error) {
	raw, err := base64.StdEncoding.DecodeString(b64)
	if err != nil || len(raw) != 32 {
		return "", errors.New("bad key")
	}
	return hex.EncodeToString(raw), nil
}

func prefixAddr(s string) (netip.Addr, bool) {
	if p, err := netip.ParsePrefix(s); err == nil {
		return p.Addr(), true
	}
	ip, err := netip.ParseAddr(s)
	return ip, err == nil
}

// openTunnel starts a session to endpoint. It does not wait for the handshake.
func openTunnel(acc *Account, endpoint netip.AddrPort, keepalive int) (*tunnel, error) {
	private, err := keyHex(acc.PrivateKey)
	if err != nil {
		return nil, err
	}
	peer, err := keyHex(acc.PeerPublicKey)
	if err != nil {
		return nil, err
	}
	var local []netip.Addr
	for _, s := range []string{acc.V4, acc.V6} {
		if ip, ok := prefixAddr(s); ok {
			local = append(local, ip)
		}
	}
	if len(local) == 0 {
		return nil, errors.New("account has no address")
	}
	dns := []netip.Addr{netip.MustParseAddr("1.1.1.1"), netip.MustParseAddr("1.0.0.1")}
	tun, tnet, err := netstack.CreateNetTUN(local, dns, tunnelMTU)
	if err != nil {
		return nil, err
	}
	bind := &reservedBind{Bind: conn.NewStdNetBind(), reserved: acc.reserved()}
	dev := device.NewDevice(tun, bind, device.NewLogger(device.LogLevelSilent, ""))
	t := &tunnel{dev: dev, net: tnet, endpoint: endpoint, peer: peer}
	if err := dev.IpcSet(fmt.Sprintf("private_key=%s\n%s", private, t.peerConf(keepalive))); err != nil {
		dev.Close()
		return nil, err
	}
	if err := dev.Up(); err != nil {
		dev.Close()
		return nil, err
	}
	return t, nil
}

func (t *tunnel) peerConf(keepalive int) string {
	return fmt.Sprintf("public_key=%s\nendpoint=%s\npersistent_keepalive_interval=%d\nallowed_ip=0.0.0.0/0\nallowed_ip=::/0\n", t.peer, t.endpoint.String(), keepalive)
}

// rehandshake starts a new session with the endpoint over the same UDP socket.
// After a probe, where several sessions were started at once with one key, this
// makes the one both sides use the last one made; and the socket is kept because
// it is known to get through, which a new one is not.
func (t *tunnel) rehandshake(keepalive int) error {
	if err := t.dev.IpcSet(fmt.Sprintf("public_key=%s\nremove=true\n", t.peer)); err != nil {
		return err
	}
	return t.dev.IpcSet(t.peerConf(keepalive))
}

func (t *tunnel) close() { t.dev.Close() }

// handshaken reports whether the endpoint has answered a handshake.
func (t *tunnel) handshaken() bool {
	conf, err := t.dev.IpcGet()
	if err != nil {
		return false
	}
	for _, line := range strings.Split(conf, "\n") {
		if v, ok := strings.CutPrefix(line, "last_handshake_time_sec="); ok {
			n, _ := strconv.ParseInt(v, 10, 64)
			return n > 0
		}
	}
	return false
}

func (t *tunnel) waitHandshake(ctx context.Context, limit time.Duration) error {
	deadline := time.NewTimer(limit)
	defer deadline.Stop()
	tick := time.NewTicker(50 * time.Millisecond)
	defer tick.Stop()
	for {
		if t.handshaken() {
			return nil
		}
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-deadline.C:
			return errors.New("no handshake")
		case <-tick.C:
		}
	}
}
