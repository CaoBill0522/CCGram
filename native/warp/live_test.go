package main

import (
	"os"
	"testing"
	"time"
)

// The real thing: registers a WARP device with Cloudflare and waits for a
// tunnel that reaches Telegram. Run on purpose only, since it makes a
// registration:  WARP_LIVE=1 go test -run TestLive -v .
func TestLive(t *testing.T) {
	if os.Getenv("WARP_LIVE") == "" {
		t.Skip("set WARP_LIVE=1 to register with Cloudflare for real")
	}
	m, err := newManager(Config{Dir: t.TempDir()})
	if err != nil {
		t.Fatal(err)
	}
	defer m.stop()
	deadline := time.Now().Add(3 * time.Minute)
	last := ""
	for time.Now().Before(deadline) {
		s := m.snapshot()
		if line := s.State + " " + s.Endpoint + " " + s.Error; line != last {
			t.Logf("%s (tried %d)", line, s.Tried)
			last = line
		}
		if s.State == "connected" && s.ExitIP != "" {
			t.Logf("out at %s %s %s", s.ExitIP, s.ExitLoc, s.Colo)
			c, err := socksConnect(m, m.saved.Pass, "149.154.167.50:443")
			if err != nil {
				t.Fatalf("Telegram through the local port: %v", err)
			}
			c.Close()
			return
		}
		time.Sleep(200 * time.Millisecond)
	}
	t.Fatalf("no working tunnel in three minutes: %+v", m.snapshot())
}
