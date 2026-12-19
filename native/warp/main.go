// A Cloudflare WARP tunnel inside the app, offered to Telegram's library as a
// SOCKS5 proxy on a local port. Built as a C library by tool/build_warp.sh and
// called from Dart (lib/core/warp.dart).
package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"encoding/json"
	"sync"
	"unsafe"
)

var (
	currentMu sync.Mutex
	current   *manager
)

func answer(v any) *C.char {
	raw, _ := json.Marshal(v)
	return C.CString(string(raw))
}

// CCGWarpStart starts the tunnel manager and the local SOCKS5 port. config is
// JSON: {"dir": "<a directory to keep the account in>"}. The answer is JSON,
// {"port", "user", "pass"} or {"error"}, to be freed with CCGWarpFree. Starting
// twice answers with the port already open.
//
//export CCGWarpStart
func CCGWarpStart(config *C.char) *C.char {
	currentMu.Lock()
	defer currentMu.Unlock()
	if current == nil {
		var cfg Config
		if err := json.Unmarshal([]byte(C.GoString(config)), &cfg); err != nil {
			return answer(map[string]any{"error": err.Error()})
		}
		m, err := newManager(cfg)
		if err != nil {
			return answer(map[string]any{"error": err.Error()})
		}
		current = m
	}
	current.mu.Lock()
	defer current.mu.Unlock()
	return answer(map[string]any{"port": current.saved.Port, "user": socksUser, "pass": current.saved.Pass})
}

// CCGWarpStatus answers with the manager's state as JSON (see Status), to be
// freed with CCGWarpFree.
//
//export CCGWarpStatus
func CCGWarpStatus() *C.char {
	currentMu.Lock()
	m := current
	currentMu.Unlock()
	if m == nil {
		return answer(Status{State: "stopped"})
	}
	return answer(m.snapshot())
}

// CCGWarpKick asks for something of a running manager: "rotate" for another
// endpoint, "wake" after the app returned from the background, "renew" for a
// new account.
//
//export CCGWarpKick
func CCGWarpKick(what *C.char) {
	currentMu.Lock()
	m := current
	currentMu.Unlock()
	if m == nil {
		return
	}
	w := C.GoString(what)
	switch w {
	case "renew":
		m.dropAccount()
		w = "rotate"
	case "wake":
		go m.checkListener()
	}
	select {
	case m.kick <- w:
	default:
	}
}

// CCGWarpStop closes the tunnel and the local port.
//
//export CCGWarpStop
func CCGWarpStop() {
	currentMu.Lock()
	m := current
	current = nil
	currentMu.Unlock()
	if m != nil {
		m.stop()
	}
}

//export CCGWarpFree
func CCGWarpFree(p *C.char) { C.free(unsafe.Pointer(p)) }

func main() {}
