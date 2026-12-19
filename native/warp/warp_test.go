package main

import (
	"bufio"
	"crypto/ecdh"
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"golang.zx2c4.com/wireguard/conn"
	"golang.zx2c4.com/wireguard/device"
	"golang.zx2c4.com/wireguard/tun/netstack"
)

// recordingBind stands where Cloudflare would: it notes the reserved bytes of
// what arrives, then clears them as Cloudflare must before WireGuard reads on.
type recordingBind struct {
	conn.Bind
	mu   sync.Mutex
	seen [3]byte
}

func (b *recordingBind) Open(port uint16) ([]conn.ReceiveFunc, uint16, error) {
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
					b.mu.Lock()
					copy(b.seen[:], packets[j][1:4])
					b.mu.Unlock()
					packets[j][1], packets[j][2], packets[j][3] = 0, 0, 0
				}
			}
			return n, err
		}
	}
	return wrapped, actual, nil
}

// fakeWarp is a WireGuard peer on a local UDP port, with a network of its own
// behind it: 10.9.0.1 answers on port 443 (as Telegram would) and echoes on 7.
type fakeWarp struct {
	dev  *device.Device
	bind *recordingBind
	port int
}

func freeUDPPort(t *testing.T) int {
	t.Helper()
	c, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	return c.LocalAddr().(*net.UDPAddr).Port
}

func startFake(t *testing.T, serverKey *ecdh.PrivateKey) *fakeWarp {
	t.Helper()
	tun, tnet, err := netstack.CreateNetTUN([]netip.Addr{netip.MustParseAddr("10.9.0.1")}, nil, tunnelMTU)
	if err != nil {
		t.Fatal(err)
	}
	f := &fakeWarp{bind: &recordingBind{Bind: conn.NewStdNetBind()}, port: freeUDPPort(t)}
	f.dev = device.NewDevice(tun, f.bind, device.NewLogger(device.LogLevelSilent, ""))
	if err := f.dev.IpcSet(fmt.Sprintf("private_key=%s\nlisten_port=%d\n", hex.EncodeToString(serverKey.Bytes()), f.port)); err != nil {
		t.Fatal(err)
	}
	if err := f.dev.Up(); err != nil {
		t.Fatal(err)
	}
	for _, port := range []uint16{443, 7} {
		ln, err := tnet.ListenTCPAddrPort(netip.AddrPortFrom(netip.MustParseAddr("10.9.0.1"), port))
		if err != nil {
			t.Fatal(err)
		}
		go func() {
			for {
				c, err := ln.Accept()
				if err != nil {
					return
				}
				go func() { io.Copy(c, c); c.Close() }()
			}
		}()
	}
	t.Cleanup(f.dev.Close)
	return f
}

func (f *fakeWarp) allow(clientKeyB64 string) {
	raw, _ := base64.StdEncoding.DecodeString(clientKeyB64)
	f.dev.IpcSet(fmt.Sprintf("public_key=%s\nallowed_ip=172.16.0.2/32\n", hex.EncodeToString(raw)))
}

func (f *fakeWarp) endpoint() string { return fmt.Sprintf("127.0.0.1:%d", f.port) }

// fakeAPI stands in for the registration service: it gives every key an
// account, and lets that key into the fakes.
func fakeAPI(t *testing.T, serverKey *ecdh.PrivateKey, count *atomic.Int32, fakes ...*fakeWarp) string {
	t.Helper()
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var body map[string]any
		json.NewDecoder(r.Body).Decode(&body)
		if r.URL.Path != "/reg" || r.Header.Get("CF-Client-Version") == "" || body["key"] == nil || body["tos"] == nil {
			http.Error(w, "bad request", http.StatusBadRequest)
			return
		}
		count.Add(1)
		for _, f := range fakes {
			f.allow(body["key"].(string))
		}
		json.NewEncoder(w).Encode(map[string]any{
			"id": "device-1",
			"config": map[string]any{
				"client_id": base64.StdEncoding.EncodeToString([]byte{7, 8, 9}),
				"peers": []any{map[string]any{
					"public_key": base64.StdEncoding.EncodeToString(serverKey.PublicKey().Bytes()),
					"endpoint":   map[string]any{"v4": "162.159.192.5:0", "v6": "[2606:4700:d0::a29f:c005]:0", "ports": []int{2408, 500}},
				}},
				"interface": map[string]any{"addresses": map[string]any{"v4": "172.16.0.2", "v6": ""}},
			},
		})
	}))
	t.Cleanup(srv.Close)
	return srv.URL
}

func quick(t *testing.T) {
	t.Helper()
	old := []time.Duration{probeWait, handshakeWait, verifyWait, failRecheck, watchTick, readyWait}
	probeWait, handshakeWait, verifyWait, failRecheck, watchTick, readyWait = time.Second, 2*time.Second, time.Second, 200*time.Millisecond, 100*time.Millisecond, 5*time.Second
	t.Cleanup(func() {
		probeWait, handshakeWait, verifyWait, failRecheck, watchTick, readyWait = old[0], old[1], old[2], old[3], old[4], old[5]
	})
}

func waitFor(t *testing.T, m *manager, what string, ok func(Status) bool) Status {
	t.Helper()
	deadline := time.Now().Add(20 * time.Second)
	for time.Now().Before(deadline) {
		if s := m.snapshot(); ok(s) {
			return s
		}
		time.Sleep(30 * time.Millisecond)
	}
	t.Fatalf("timed out waiting for %s; status %+v", what, m.snapshot())
	return Status{}
}

// socksConnect opens a connection to target through the manager's local port.
func socksConnect(m *manager, pass, target string) (net.Conn, error) {
	c, err := net.DialTimeout("tcp4", m.listener().Addr().String(), 2*time.Second)
	if err != nil {
		return nil, err
	}
	c.SetDeadline(time.Now().Add(10 * time.Second))
	fail := func(err error) (net.Conn, error) { c.Close(); return nil, err }
	c.Write([]byte{5, 1, 2})
	if b, err := readN(c, 2); err != nil || b[1] != 2 {
		return fail(fmt.Errorf("method: %v %v", b, err))
	}
	c.Write(append(append([]byte{1, byte(len(socksUser))}, socksUser...), append([]byte{byte(len(pass))}, pass...)...))
	if b, err := readN(c, 2); err != nil || b[1] != 0 {
		return fail(fmt.Errorf("auth: %v %v", b, err))
	}
	ap := netip.MustParseAddrPort(target)
	ip := ap.Addr().As4()
	c.Write([]byte{5, 1, 0, 1, ip[0], ip[1], ip[2], ip[3], byte(ap.Port() >> 8), byte(ap.Port())})
	if b, err := readN(c, 10); err != nil || b[1] != 0 {
		return fail(fmt.Errorf("connect: %v %v", b, err))
	}
	c.SetDeadline(time.Time{})
	return c, nil
}

func echoes(c net.Conn) error {
	c.SetDeadline(time.Now().Add(5 * time.Second))
	if _, err := c.Write([]byte("hello\n")); err != nil {
		return err
	}
	line, err := bufio.NewReader(c).ReadString('\n')
	if err != nil {
		return err
	}
	if line != "hello\n" {
		return fmt.Errorf("got %q", line)
	}
	return nil
}

func TestRegistersSkipsDeadEndpointsAndCarriesConnections(t *testing.T) {
	quick(t)
	serverKey, _ := ecdh.X25519().GenerateKey(rand.Reader)
	fake := startFake(t, serverKey)
	var registrations atomic.Int32
	cfg := Config{
		Dir: t.TempDir(), API: fakeAPI(t, serverKey, &registrations, fake), NoTrace: true,
		Endpoints: []string{fmt.Sprintf("127.0.0.1:%d", freeUDPPort(t)), fmt.Sprintf("127.0.0.1:%d", freeUDPPort(t)), fake.endpoint()},
		Verify:    []string{"10.9.0.1:443"},
	}
	old := probeBatch
	probeBatch = 1 // one at a time, so the dead ones are met first
	t.Cleanup(func() { probeBatch = old })

	m, err := newManager(cfg)
	if err != nil {
		t.Fatal(err)
	}
	s := waitFor(t, m, "a tunnel", func(s Status) bool { return s.State == "connected" })
	if s.Endpoint != fake.endpoint() {
		t.Fatalf("connected to %s, want %s", s.Endpoint, fake.endpoint())
	}
	if s.Registered == 0 || registrations.Load() != 1 {
		t.Fatalf("registered %d times, status %+v", registrations.Load(), s)
	}
	fake.bind.mu.Lock()
	seen := fake.bind.seen
	fake.bind.mu.Unlock()
	if seen != [3]byte{7, 8, 9} {
		t.Fatalf("reserved bytes on the wire %v, want the account's [7 8 9]", seen)
	}

	pass, port := m.saved.Pass, m.saved.Port
	c, err := socksConnect(m, pass, "10.9.0.1:7")
	if err != nil {
		t.Fatal(err)
	}
	if err := echoes(c); err != nil {
		t.Fatal(err)
	}
	c.Close()
	if _, err := socksConnect(m, "wrong", "10.9.0.1:7"); err == nil {
		t.Fatal("a wrong password was let in")
	}
	// A port nothing listens on inside the tunnel is refused, and the tunnel stays.
	if _, err := socksConnect(m, pass, "10.9.0.1:81"); err == nil {
		t.Fatal("a closed port connected")
	}
	time.Sleep(600 * time.Millisecond)
	if s := m.snapshot(); s.State != "connected" {
		t.Fatalf("one refused connection dropped the tunnel: %+v", s)
	}
	// The system takes the local port away, as iOS may while the app sleeps: it
	// comes back on the same number.
	m.listener().Close()
	m.checkListener()
	if got := m.listener().Addr().(*net.TCPAddr).Port; got != port {
		t.Fatalf("the port came back as %d, was %d", got, port)
	}
	c, err = socksConnect(m, pass, "10.9.0.1:7")
	if err != nil {
		t.Fatalf("after the port came back: %v", err)
	}
	if err := echoes(c); err != nil {
		t.Fatal(err)
	}
	c.Close()
	m.stop()

	// Started again, it keeps its account, port and password.
	m2, err := newManager(cfg)
	if err != nil {
		t.Fatal(err)
	}
	defer m2.stop()
	waitFor(t, m2, "a tunnel again", func(s Status) bool { return s.State == "connected" })
	if registrations.Load() != 1 {
		t.Fatalf("registered again: %d", registrations.Load())
	}
	if m2.saved.Pass != pass || m2.saved.Port != port {
		t.Fatalf("port or password changed: %d -> %d", port, m2.saved.Port)
	}
}

func TestMovesToAnotherEndpointWhenOneStopsWorking(t *testing.T) {
	quick(t)
	serverKey, _ := ecdh.X25519().GenerateKey(rand.Reader)
	a, b := startFake(t, serverKey), startFake(t, serverKey)
	var registrations atomic.Int32
	m, err := newManager(Config{
		Dir: t.TempDir(), API: fakeAPI(t, serverKey, &registrations, a, b), NoTrace: true,
		Endpoints: []string{a.endpoint(), b.endpoint()}, Verify: []string{"10.9.0.1:443"},
	})
	if err != nil {
		t.Fatal(err)
	}
	defer m.stop()
	first := waitFor(t, m, "a tunnel", func(s Status) bool { return s.State == "connected" }).Endpoint
	live, other := a, b
	if first == b.endpoint() {
		live, other = b, a
	}

	// The endpoint in use goes silent. The next connection fails, which makes the
	// manager look, find the line dead, and take the other endpoint.
	live.dev.Close()
	go socksConnect(m, m.saved.Pass, "10.9.0.1:7")
	waitFor(t, m, "the other endpoint", func(s Status) bool { return s.State == "connected" && s.Endpoint == other.endpoint() })
	c, err := socksConnect(m, m.saved.Pass, "10.9.0.1:7")
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	if err := echoes(c); err != nil {
		t.Fatal(err)
	}
}

func TestRotateTakesAnotherEndpointAndRenewTakesANewAccount(t *testing.T) {
	quick(t)
	serverKey, _ := ecdh.X25519().GenerateKey(rand.Reader)
	a, b := startFake(t, serverKey), startFake(t, serverKey)
	var registrations atomic.Int32
	m, err := newManager(Config{
		Dir: t.TempDir(), API: fakeAPI(t, serverKey, &registrations, a, b), NoTrace: true,
		Endpoints: []string{a.endpoint(), b.endpoint()}, Verify: []string{"10.9.0.1:443"},
	})
	if err != nil {
		t.Fatal(err)
	}
	defer m.stop()
	first := waitFor(t, m, "a tunnel", func(s Status) bool { return s.State == "connected" }).Endpoint
	m.kick <- "rotate"
	waitFor(t, m, "another endpoint", func(s Status) bool { return s.State == "connected" && s.Endpoint != first })

	key := m.account().PrivateKey
	m.dropAccount()
	m.kick <- "rotate"
	waitFor(t, m, "a tunnel on a new account", func(s Status) bool { return s.State == "connected" && registrations.Load() == 2 })
	if m.account().PrivateKey == key {
		t.Fatal("the account's key did not change")
	}
}

func TestRandomEndpointsStayInCloudflaresRanges(t *testing.T) {
	v6 := 0
	for range 2000 {
		ep := randomEndpoint()
		inside := false
		for _, p := range warpPrefixes {
			inside = inside || p.Contains(ep.Addr())
		}
		if !inside {
			t.Fatalf("%s is outside the ranges", ep)
		}
		if ep.Addr().Is6() {
			v6++
		}
	}
	if v6 == 0 || v6 > 1000 {
		t.Fatalf("%d of 2000 were IPv6", v6)
	}
	acc := &Account{Endpoints: []string{"162.159.192.5", "2606:4700:d0::1"}, Ports: []int{2408, 500}}
	if got := accountEndpoints(acc); len(got) != 4 || got[0].String() != "162.159.192.5:2408" {
		t.Fatalf("account endpoints %v", got)
	}
}
