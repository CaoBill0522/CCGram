package main

import (
	"bytes"
	"context"
	"crypto/ecdh"
	"crypto/rand"
	"crypto/tls"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/netip"
	"time"
)

// What the app sends to Cloudflare's device registration service, as the WARP
// Android app does. The service turns away clients it does not recognise.
const (
	defaultAPI    = "https://api.cloudflareclient.com/v0a5641"
	clientVersion = "a-6.38.9-5641"
	userAgent     = "1.1.1.1/6.38.9-5641 (Android 16.0.0)"
)

// Account is one registered WARP device: a WireGuard key pair of ours, and what
// Cloudflare answered for it.
type Account struct {
	PrivateKey    string   `json:"private_key"`
	PeerPublicKey string   `json:"peer_public_key"`
	V4            string   `json:"v4"`
	V6            string   `json:"v6,omitempty"`
	ClientID      string   `json:"client_id,omitempty"`
	DeviceID      string   `json:"device_id,omitempty"`
	Endpoints     []string `json:"endpoints,omitempty"`
	Ports         []int    `json:"ports,omitempty"`
	Created       int64    `json:"created"`
}

// reserved is the three bytes Cloudflare wants in every packet's header, taken
// from the account's client id.
func (a *Account) reserved() [3]byte {
	var r [3]byte
	if raw, err := base64.StdEncoding.DecodeString(a.ClientID); err == nil && len(raw) >= 3 {
		copy(r[:], raw[:3])
	}
	return r
}

func apiClient() *http.Client {
	return &http.Client{
		Timeout: 20 * time.Second,
		Transport: &http.Transport{
			// The service answers 403 to a TLS hello unlike the app's: TLS 1.2 with
			// these two suites, HTTP/1.1.
			TLSClientConfig: &tls.Config{
				MinVersion:   tls.VersionTLS12,
				MaxVersion:   tls.VersionTLS12,
				CipherSuites: []uint16{tls.TLS_ECDHE_ECDSA_WITH_AES_256_GCM_SHA384, tls.TLS_ECDHE_RSA_WITH_AES_256_GCM_SHA384},
				NextProtos:   []string{"http/1.1"},
			},
			ForceAttemptHTTP2:   false,
			Proxy:               nil,
			DialContext:         (&net.Dialer{Timeout: 10 * time.Second}).DialContext,
			TLSHandshakeTimeout: 10 * time.Second,
			DisableKeepAlives:   true,
		},
	}
}

// register makes a new key pair and registers it as a WARP device.
func register(ctx context.Context, api string) (*Account, error) {
	if api == "" {
		api = defaultAPI
	}
	key, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		return nil, err
	}
	body, _ := json.Marshal(map[string]any{
		"fcm_token":     "",
		"install_id":    "",
		"key":           base64.StdEncoding.EncodeToString(key.PublicKey().Bytes()),
		"locale":        "en_US",
		"model":         "PC",
		"tos":           time.Now().UTC().Format("2006-01-02T15:04:05.000Z07:00"),
		"serial_number": "",
		"os_version":    "16.0.0",
		"key_type":      "curve25519",
		"tunnel_type":   "wireguard",
	})
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, api+"/reg", bytes.NewReader(body))
	if err != nil {
		return nil, err
	}
	req.Header.Set("User-Agent", userAgent)
	req.Header.Set("CF-Client-Version", clientVersion)
	req.Header.Set("Content-Type", "application/json; charset=UTF-8")
	req.Header.Set("Connection", "Keep-Alive")
	res, err := apiClient().Do(req)
	if err != nil {
		return nil, err
	}
	defer res.Body.Close()
	raw, err := io.ReadAll(io.LimitReader(res.Body, 1<<20))
	if err != nil {
		return nil, err
	}
	if res.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("registration refused: HTTP %d", res.StatusCode)
	}
	var out struct {
		ID     string `json:"id"`
		Config struct {
			ClientID string `json:"client_id"`
			Peers    []struct {
				PublicKey string `json:"public_key"`
				Endpoint  struct {
					V4    string `json:"v4"`
					V6    string `json:"v6"`
					Ports []int  `json:"ports"`
				} `json:"endpoint"`
			} `json:"peers"`
			Interface struct {
				Addresses struct {
					V4 string `json:"v4"`
					V6 string `json:"v6"`
				} `json:"addresses"`
			} `json:"interface"`
		} `json:"config"`
	}
	if err := json.Unmarshal(raw, &out); err != nil {
		return nil, fmt.Errorf("registration answer unreadable: %w", err)
	}
	if len(out.Config.Peers) == 0 || out.Config.Peers[0].PublicKey == "" || out.Config.Interface.Addresses.V4 == "" {
		return nil, fmt.Errorf("registration answer incomplete")
	}
	peer := out.Config.Peers[0]
	acc := &Account{
		PrivateKey:    base64.StdEncoding.EncodeToString(key.Bytes()),
		PeerPublicKey: peer.PublicKey,
		V4:            out.Config.Interface.Addresses.V4,
		V6:            out.Config.Interface.Addresses.V6,
		ClientID:      out.Config.ClientID,
		DeviceID:      out.ID,
		Ports:         peer.Endpoint.Ports,
		Created:       time.Now().Unix(),
	}
	for _, s := range []string{peer.Endpoint.V4, peer.Endpoint.V6} {
		if ip, ok := hostOf(s); ok {
			acc.Endpoints = append(acc.Endpoints, ip.String())
		}
	}
	return acc, nil
}

// hostOf reads the address out of "1.2.3.4:0", "[::1]:0" or a bare address.
func hostOf(s string) (netip.Addr, bool) {
	if ap, err := netip.ParseAddrPort(s); err == nil {
		return ap.Addr(), true
	}
	if ip, err := netip.ParseAddr(s); err == nil {
		return ip, true
	}
	return netip.Addr{}, false
}
