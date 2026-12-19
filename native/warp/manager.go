package main

import (
	"bufio"
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/netip"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

// Timings. Variables so that tests can shorten them.
var (
	probeBatch     = 8                       // endpoints tried at once
	probeWait      = 2 * time.Second         // for one batch to answer a handshake
	passBatches    = 20                      // batches in one pass over candidates
	handshakeWait  = 3 * time.Second         // for the chosen endpoint's session
	wakeWait       = 2500 * time.Millisecond // for a tunnel to show it survived the app's sleep
	verifyWait     = 6 * time.Second         // to reach Telegram through the tunnel
	badFor         = 10 * time.Minute        // an endpoint that was turned down is left alone this long
	silentFor      = 3 * time.Minute         // one that did not answer a probe, or stopped carrying traffic
	recheckAfter   = 45 * time.Second        // between checks of a tunnel in use
	failRecheck    = 8 * time.Second         // a failed connection asks for a check this long after the last
	reregisterWait = 10 * time.Minute        // between new registrations
	watchTick      = 2 * time.Second
	readyWait      = 10 * time.Second // a connection waits this long for a tunnel
)

// Telegram's data centres: a tunnel counts as working when one answers.
var telegramTargets = []string{
	"149.154.167.50:443", "149.154.175.53:443", "91.108.56.130:443", "149.154.167.91:443", "149.154.175.100:443",
}

// Config is what the app passes to start.
type Config struct {
	// Dir is where the account and what was learned about endpoints are kept.
	Dir string `json:"dir"`
	// The rest is for tests: another registration service, a fixed list of
	// endpoints in place of Cloudflare's ranges, other addresses to check.
	API       string   `json:"api,omitempty"`
	Endpoints []string `json:"endpoints,omitempty"`
	Verify    []string `json:"verify,omitempty"`
	NoTrace   bool     `json:"no_trace,omitempty"`
}

type savedState struct {
	Account *Account `json:"account,omitempty"`
	Good    []string `json:"good,omitempty"`
	Port    int      `json:"port,omitempty"`
	Pass    string   `json:"pass,omitempty"`
}

// Status is what the app shows.
type Status struct {
	// State is "registering", "scanning", "connecting", "connected" or "stopped".
	State    string `json:"state"`
	Endpoint string `json:"endpoint,omitempty"`
	// Tried counts endpoints tried since the last time a tunnel worked.
	Tried int `json:"tried"`
	// Since is when the current tunnel came up, in Unix seconds.
	Since int64  `json:"since,omitempty"`
	Error string `json:"error,omitempty"`
	// Where traffic leaves Cloudflare, once known.
	ExitIP  string `json:"exit_ip,omitempty"`
	ExitLoc string `json:"exit_loc,omitempty"`
	Colo    string `json:"colo,omitempty"`
	// Registered is when the account was made.
	Registered int64 `json:"registered,omitempty"`
}

const (
	socksUser = "ccgram"
)

type manager struct {
	cfg    Config
	ctx    context.Context
	cancel context.CancelFunc
	done   chan struct{}
	kick   chan string

	// Held while the local port is opened again or closed for good.
	listening sync.Mutex

	mu         sync.Mutex
	ln         net.Listener
	saved      savedState
	status     Status
	tun        *tunnel
	ready      chan struct{} // closed while a tunnel is up
	bad        map[netip.AddrPort]time.Time
	dialFailed bool
	lastUse    time.Time
	lastReg    time.Time
}

func (m *manager) statePath() string { return filepath.Join(m.cfg.Dir, "warp.json") }

func (m *manager) load() {
	raw, err := os.ReadFile(m.statePath())
	if err != nil {
		return
	}
	var s savedState
	if json.Unmarshal(raw, &s) == nil {
		m.saved = s
	}
}

// save writes the state. Callers hold m.mu.
func (m *manager) save() {
	raw, err := json.Marshal(m.saved)
	if err != nil {
		return
	}
	tmp := m.statePath() + ".tmp"
	if os.WriteFile(tmp, raw, 0o600) == nil {
		os.Rename(tmp, m.statePath())
	}
}

func randomHex(n int) string {
	b := make([]byte, n)
	rand.Read(b)
	return hex.EncodeToString(b)
}

// newManager opens the local SOCKS5 port and starts looking for a tunnel.
func newManager(cfg Config) (*manager, error) {
	if cfg.Dir == "" {
		return nil, errors.New("no directory")
	}
	if err := os.MkdirAll(cfg.Dir, 0o700); err != nil {
		return nil, err
	}
	ctx, cancel := context.WithCancel(context.Background())
	m := &manager{
		cfg: cfg, ctx: ctx, cancel: cancel,
		done:  make(chan struct{}),
		kick:  make(chan string, 4),
		ready: make(chan struct{}),
		bad:   map[netip.AddrPort]time.Time{},
	}
	m.load()
	if m.saved.Pass == "" {
		m.saved.Pass = randomHex(12)
	}
	// The same port as last time, so that the proxy Telegram's library remembers
	// still points here; another if it is taken.
	var ln net.Listener
	var err error
	if m.saved.Port > 0 {
		ln, err = net.Listen("tcp4", fmt.Sprintf("127.0.0.1:%d", m.saved.Port))
	}
	if ln == nil {
		ln, err = net.Listen("tcp4", "127.0.0.1:0")
	}
	if err != nil {
		cancel()
		return nil, err
	}
	m.ln = ln
	m.saved.Port = ln.Addr().(*net.TCPAddr).Port
	m.status.State = "scanning"
	if m.saved.Account != nil {
		m.status.Registered = m.saved.Account.Created
	}
	m.save()
	go m.serve()
	go m.run()
	return m, nil
}

func (m *manager) stop() {
	m.cancel()
	m.listening.Lock()
	m.listener().Close()
	m.listening.Unlock()
	select {
	case <-m.done:
	case <-time.After(3 * time.Second):
	}
}

func (m *manager) listener() net.Listener {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.ln
}

// relisten opens the local port again, on the same number, after it stopped
// accepting: iOS may take a sleeping app's sockets away.
func (m *manager) relisten(old net.Listener) {
	m.listening.Lock()
	defer m.listening.Unlock()
	if m.listener() != old {
		return
	}
	old.Close()
	address := fmt.Sprintf("127.0.0.1:%d", old.Addr().(*net.TCPAddr).Port)
	for m.ctx.Err() == nil {
		ln, err := net.Listen("tcp4", address)
		if err == nil {
			if m.ctx.Err() != nil {
				ln.Close()
				return
			}
			m.mu.Lock()
			m.ln = ln
			m.mu.Unlock()
			return
		}
		if !m.sleep(300 * time.Millisecond) {
			return
		}
	}
}

// checkListener makes sure the local port still answers, and opens it again if not.
func (m *manager) checkListener() {
	ln := m.listener()
	c, err := net.DialTimeout("tcp4", ln.Addr().String(), time.Second)
	if err == nil {
		c.Close()
		return
	}
	m.relisten(ln)
}

func (m *manager) snapshot() Status {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.status
}

func (m *manager) set(change func(s *Status)) {
	m.mu.Lock()
	change(&m.status)
	m.mu.Unlock()
}

// sleep waits, and reports false when the manager was stopped meanwhile.
func (m *manager) sleep(d time.Duration) bool {
	t := time.NewTimer(d)
	defer t.Stop()
	select {
	case <-m.ctx.Done():
		return false
	case <-t.C:
		return true
	}
}

func (m *manager) account() *Account {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.saved.Account
}

// dropAccount forgets the account, so that the next turn registers a new one.
func (m *manager) dropAccount() {
	m.mu.Lock()
	m.saved.Account = nil
	m.saved.Good = nil
	m.status.Registered = 0
	m.save()
	m.mu.Unlock()
}

// mayReregister says whether enough time has passed since the last registration
// to make another: the service limits how often one address may register.
func (m *manager) mayReregister(acc *Account) bool {
	m.mu.Lock()
	defer m.mu.Unlock()
	return time.Since(time.Unix(acc.Created, 0)) > reregisterWait && time.Since(m.lastReg) > reregisterWait
}

// markBad sets an endpoint aside for a while and forgets that it ever worked.
func (m *manager) markBad(ep netip.AddrPort) {
	m.mu.Lock()
	m.bad[ep] = time.Now().Add(badFor)
	kept := m.saved.Good[:0]
	for _, g := range m.saved.Good {
		if g != ep.String() {
			kept = append(kept, g)
		}
	}
	m.saved.Good = kept
	m.save()
	m.mu.Unlock()
}

func (m *manager) isBad(ep netip.AddrPort) bool {
	m.mu.Lock()
	defer m.mu.Unlock()
	until, ok := m.bad[ep]
	if ok && time.Now().After(until) {
		delete(m.bad, ep)
		return false
	}
	return ok
}

// run is the whole life of the manager: register when there is no account, find
// an endpoint that answers, check that Telegram is reachable through it, keep it
// while it works, and start over when it stops working.
func (m *manager) run() {
	defer close(m.done)
	regBackoff := 3 * time.Second
	failedPasses, verifyFails := 0, 0
	for m.ctx.Err() == nil {
		acc := m.account()
		if acc == nil {
			m.set(func(s *Status) { s.State, s.Endpoint = "registering", "" })
			m.mu.Lock()
			m.lastReg = time.Now()
			m.mu.Unlock()
			made, err := register(m.ctx, m.cfg.API)
			if err != nil {
				m.set(func(s *Status) { s.Error = "register: " + err.Error() })
				if !m.sleep(regBackoff) {
					return
				}
				regBackoff = min(regBackoff*2, time.Minute)
				continue
			}
			regBackoff = 3 * time.Second
			m.mu.Lock()
			m.saved.Account = made
			m.status.Registered = made.Created
			m.status.Error = ""
			m.save()
			m.mu.Unlock()
			continue
		}

		m.set(func(s *Status) { s.State, s.Endpoint = "scanning", "" })
		t, found := m.scan(acc)
		if m.ctx.Err() != nil || m.account() != acc {
			// Stopped, or the app asked for a new account meanwhile.
			if found {
				t.close()
			}
			continue
		}
		if !found {
			failedPasses++
			// Nothing answered at all, which is what no network looks like: the
			// endpoints that worked before get another chance on the next pass.
			m.mu.Lock()
			for _, g := range m.saved.Good {
				if good, err := netip.ParseAddrPort(g); err == nil {
					delete(m.bad, good)
				}
			}
			m.mu.Unlock()
			m.set(func(s *Status) { s.Error = "no endpoint answered" })
			if m.mayReregister(acc) {
				m.dropAccount()
				continue
			}
			if !m.sleep(min(time.Duration(failedPasses)*3*time.Second, 20*time.Second)) {
				return
			}
			continue
		}
		failedPasses = 0

		ep := t.endpoint
		m.set(func(s *Status) { s.State, s.Endpoint = "connecting", ep.String() })
		err := t.rehandshake(25)
		if err == nil {
			if err = t.waitHandshake(m.ctx, handshakeWait); err == nil && !m.verify(t, verifyWait) {
				err = errors.New("Telegram unreachable through this endpoint")
			}
		}
		if m.ctx.Err() != nil {
			t.close()
			return
		}
		if err != nil {
			t.close()
			m.markBad(ep)
			verifyFails++
			m.set(func(s *Status) { s.Error = err.Error() })
			// Endpoints answer but nothing gets through: the account may be the
			// trouble, so take a new one when the service allows.
			if verifyFails >= 6 && m.mayReregister(acc) {
				verifyFails = 0
				m.dropAccount()
			}
			continue
		}
		verifyFails = 0

		m.connected(t, ep)
		reason := m.watch(t)
		m.disconnect(t)
		switch reason {
		case "rotate":
			m.markBad(ep)
		case "dead":
			// It worked until now, and may again once the network settles.
			m.mu.Lock()
			m.bad[ep] = time.Now().Add(silentFor)
			m.mu.Unlock()
		}
	}
}

func (m *manager) connected(t *tunnel, ep netip.AddrPort) {
	m.mu.Lock()
	m.tun = t
	close(m.ready)
	m.dialFailed = false
	good := []string{ep.String()}
	for _, g := range m.saved.Good {
		if g != ep.String() && len(good) < 8 {
			good = append(good, g)
		}
	}
	m.saved.Good = good
	m.save()
	m.status.State, m.status.Endpoint, m.status.Since = "connected", ep.String(), time.Now().Unix()
	m.status.Tried, m.status.Error = 0, ""
	m.status.ExitIP, m.status.ExitLoc, m.status.Colo = "", "", ""
	m.mu.Unlock()
	// What was asked for while there was no tunnel no longer applies to this one.
	for drained := false; !drained; {
		select {
		case <-m.kick:
		default:
			drained = true
		}
	}
	if !m.cfg.NoTrace {
		go m.trace(t)
	}
}

func (m *manager) disconnect(t *tunnel) {
	m.mu.Lock()
	m.tun = nil
	m.ready = make(chan struct{})
	m.status.Since = 0
	m.mu.Unlock()
	t.close()
}

// candidates lists endpoints for one pass: those that worked before, those the
// account names, then random ones from Cloudflare's ranges.
func (m *manager) candidates(acc *Account) []netip.AddrPort {
	seen := map[netip.AddrPort]bool{}
	var out []netip.AddrPort
	add := func(ep netip.AddrPort) {
		if ep.IsValid() && !seen[ep] && !m.isBad(ep) {
			seen[ep] = true
			out = append(out, ep)
		}
	}
	if len(m.cfg.Endpoints) > 0 {
		for _, s := range m.cfg.Endpoints {
			if ep, err := netip.ParseAddrPort(s); err == nil {
				add(ep)
			}
		}
		return out
	}
	m.mu.Lock()
	good := append([]string(nil), m.saved.Good...)
	m.mu.Unlock()
	for _, s := range good {
		if ep, err := netip.ParseAddrPort(s); err == nil {
			add(ep)
		}
	}
	for _, ep := range accountEndpoints(acc) {
		add(ep)
	}
	add(netip.MustParseAddrPort("162.159.192.1:2408"))
	for tries := 0; len(out) < probeBatch*passBatches && tries < 4000; tries++ {
		add(randomEndpoint())
	}
	return out
}

// scan makes one pass over candidates, a batch at a time, and returns the first
// tunnel whose endpoint answered a handshake, still open.
func (m *manager) scan(acc *Account) (*tunnel, bool) {
	list := m.candidates(acc)
	if len(list) == 0 {
		// Everything is marked bad: forgive, and let the next pass start over.
		m.mu.Lock()
		m.bad = map[netip.AddrPort]time.Time{}
		m.mu.Unlock()
		m.sleep(time.Second)
		return nil, false
	}
	for start := 0; start < len(list) && m.ctx.Err() == nil; start += probeBatch {
		batch := list[start:min(start+probeBatch, len(list))]
		t := probe(m.ctx, acc, batch, probeWait)
		m.set(func(s *Status) { s.Tried += len(batch) })
		if t != nil {
			return t, true
		}
		for _, dead := range batch {
			m.mu.Lock()
			m.bad[dead] = time.Now().Add(silentFor)
			m.mu.Unlock()
		}
	}
	return nil, false
}

// probe starts a handshake with every endpoint of a batch at once and returns
// the tunnel of the first that answers, or nil. The tunnel is kept, not opened
// again: its UDP socket is known to get through, and another might not.
func probe(parent context.Context, acc *Account, batch []netip.AddrPort, wait time.Duration) *tunnel {
	ctx, cancel := context.WithTimeout(parent, wait)
	defer cancel()
	var mu sync.Mutex
	var won *tunnel
	var wg sync.WaitGroup
	for _, ep := range batch {
		wg.Add(1)
		go func() {
			defer wg.Done()
			t, err := openTunnel(acc, ep, 1)
			if err != nil {
				return
			}
			if t.waitHandshake(ctx, wait) == nil {
				mu.Lock()
				first := won == nil
				if first {
					won = t
				}
				mu.Unlock()
				if first {
					cancel()
					return
				}
			}
			t.close()
		}()
	}
	wg.Wait()
	return won
}

// verify reports whether a Telegram data centre accepts a connection through t.
func (m *manager) verify(t *tunnel, wait time.Duration) bool {
	targets := telegramTargets
	if len(m.cfg.Verify) > 0 {
		targets = m.cfg.Verify
	}
	ctx, cancel := context.WithTimeout(m.ctx, wait)
	defer cancel()
	ok := make(chan bool, len(targets))
	for _, target := range targets {
		go func() {
			c, err := t.net.DialContext(ctx, "tcp", target)
			if err == nil {
				c.Close()
			}
			ok <- err == nil
		}()
	}
	for range targets {
		if <-ok {
			return true
		}
	}
	return false
}

// watch keeps a working tunnel company. It returns "stop" when the manager was
// stopped, "rotate" when the app asked for another endpoint, and "dead" when
// the tunnel no longer carries traffic.
func (m *manager) watch(t *tunnel) string {
	tick := time.NewTicker(watchTick)
	defer tick.Stop()
	lastCheck := time.Now()
	check := func() bool {
		lastCheck = time.Now()
		if m.verify(t, verifyWait) {
			m.mu.Lock()
			m.dialFailed = false
			m.mu.Unlock()
			return true
		}
		// Once more before giving the endpoint up: one lost handshake is not a dead line.
		if !m.sleep(time.Second) {
			return true
		}
		lastCheck = time.Now()
		return m.verify(t, verifyWait)
	}
	for {
		select {
		case <-m.ctx.Done():
			return "stop"
		case what := <-m.kick:
			switch what {
			case "rotate":
				return "rotate"
			case "wake":
				// The system may have taken the UDP socket while the app slept. If
				// the line still works it is left alone; if not, a new socket is
				// tried before the endpoint is given up.
				if m.verify(t, wakeWait) {
					lastCheck = time.Now()
					break
				}
				t.dev.BindUpdate()
				if !check() {
					return "dead"
				}
			}
		case <-tick.C:
			m.mu.Lock()
			failed, used := m.dialFailed, m.lastUse
			m.mu.Unlock()
			since := time.Since(lastCheck)
			if (failed && since > failRecheck) || (used.After(lastCheck) && since > recheckAfter) {
				if !check() {
					return "dead"
				}
			}
		}
		if m.ctx.Err() != nil {
			return "stop"
		}
	}
}

// dial connects to address through the tunnel, waiting a while for one if none
// is up.
func (m *manager) dial(ctx context.Context, address string) (net.Conn, error) {
	m.mu.Lock()
	t, ready := m.tun, m.ready
	m.mu.Unlock()
	if t == nil {
		wait := time.NewTimer(readyWait)
		defer wait.Stop()
		select {
		case <-ready:
		case <-wait.C:
			return nil, errors.New("no tunnel")
		case <-ctx.Done():
			return nil, ctx.Err()
		}
		m.mu.Lock()
		t = m.tun
		m.mu.Unlock()
		if t == nil {
			return nil, errors.New("no tunnel")
		}
	}
	dctx, cancel := context.WithTimeout(ctx, 12*time.Second)
	defer cancel()
	c, err := t.net.DialContext(dctx, "tcp", address)
	m.mu.Lock()
	m.lastUse = time.Now()
	if m.tun == t {
		m.dialFailed = err != nil
	}
	m.mu.Unlock()
	return c, err
}

// trace asks Cloudflare where the tunnel's traffic comes out, for the app to show.
func (m *manager) trace(t *tunnel) {
	client := &http.Client{
		Timeout: 10 * time.Second,
		Transport: &http.Transport{
			// Over IPv4, as Telegram's connections go: that is the address worth showing.
			DialContext: func(ctx context.Context, _, address string) (net.Conn, error) {
				return t.net.DialContext(ctx, "tcp4", address)
			},
			DisableKeepAlives: true,
		},
	}
	req, err := http.NewRequestWithContext(m.ctx, http.MethodGet, "https://www.cloudflare.com/cdn-cgi/trace", nil)
	if err != nil {
		return
	}
	res, err := client.Do(req)
	if err != nil {
		return
	}
	defer res.Body.Close()
	found := map[string]string{}
	lines := bufio.NewScanner(res.Body)
	for lines.Scan() {
		if k, v, ok := strings.Cut(lines.Text(), "="); ok {
			found[k] = v
		}
	}
	m.mu.Lock()
	if m.tun == t {
		m.status.ExitIP, m.status.ExitLoc, m.status.Colo = found["ip"], found["loc"], found["colo"]
	}
	m.mu.Unlock()
}
