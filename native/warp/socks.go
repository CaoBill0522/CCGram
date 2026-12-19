package main

import (
	"context"
	"crypto/subtle"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"net/netip"
	"strconv"
	"time"
)

// serve answers SOCKS5 on the local port: connections only (no UDP), and only
// for a caller that knows the password, since every app on the device can reach
// a local port.
func (m *manager) serve() {
	for {
		ln := m.listener()
		c, err := ln.Accept()
		if err == nil {
			go m.handle(c)
			continue
		}
		if m.ctx.Err() != nil {
			return
		}
		m.relisten(ln)
	}
}

func readN(c net.Conn, n int) ([]byte, error) {
	b := make([]byte, n)
	_, err := io.ReadFull(c, b)
	return b, err
}

func (m *manager) handshake(c net.Conn) (string, error) {
	head, err := readN(c, 2)
	if err != nil {
		return "", err
	}
	if head[0] != 5 {
		return "", errors.New("not SOCKS5")
	}
	methods, err := readN(c, int(head[1]))
	if err != nil {
		return "", err
	}
	password := false
	for _, method := range methods {
		password = password || method == 2
	}
	if !password {
		c.Write([]byte{5, 0xff})
		return "", errors.New("no password offered")
	}
	if _, err := c.Write([]byte{5, 2}); err != nil {
		return "", err
	}
	// RFC 1929: version, user, password.
	head, err = readN(c, 2)
	if err != nil {
		return "", err
	}
	user, err := readN(c, int(head[1]))
	if err != nil {
		return "", err
	}
	n, err := readN(c, 1)
	if err != nil {
		return "", err
	}
	pass, err := readN(c, int(n[0]))
	if err != nil {
		return "", err
	}
	m.mu.Lock()
	want := m.saved.Pass
	m.mu.Unlock()
	if string(user) != socksUser || subtle.ConstantTimeCompare(pass, []byte(want)) != 1 {
		c.Write([]byte{1, 1})
		return "", errors.New("wrong password")
	}
	if _, err := c.Write([]byte{1, 0}); err != nil {
		return "", err
	}
	// Request: version, command, reserved, address type, address, port.
	head, err = readN(c, 4)
	if err != nil {
		return "", err
	}
	if head[1] != 1 {
		c.Write([]byte{5, 7, 0, 1, 0, 0, 0, 0, 0, 0})
		return "", errors.New("only CONNECT")
	}
	var host string
	switch head[3] {
	case 1:
		b, err := readN(c, 4)
		if err != nil {
			return "", err
		}
		host = netip.AddrFrom4([4]byte(b)).String()
	case 4:
		b, err := readN(c, 16)
		if err != nil {
			return "", err
		}
		host = netip.AddrFrom16([16]byte(b)).String()
	case 3:
		n, err := readN(c, 1)
		if err != nil {
			return "", err
		}
		b, err := readN(c, int(n[0]))
		if err != nil {
			return "", err
		}
		host = string(b)
	default:
		c.Write([]byte{5, 8, 0, 1, 0, 0, 0, 0, 0, 0})
		return "", fmt.Errorf("address type %d", head[3])
	}
	port, err := readN(c, 2)
	if err != nil {
		return "", err
	}
	return net.JoinHostPort(host, strconv.Itoa(int(binary.BigEndian.Uint16(port)))), nil
}

func (m *manager) handle(c net.Conn) {
	defer c.Close()
	c.SetDeadline(time.Now().Add(15 * time.Second))
	target, err := m.handshake(c)
	if err != nil {
		return
	}
	c.SetDeadline(time.Time{})
	ctx, cancel := context.WithCancel(m.ctx)
	defer cancel()
	remote, err := m.dial(ctx, target)
	if err != nil {
		c.Write([]byte{5, 5, 0, 1, 0, 0, 0, 0, 0, 0})
		return
	}
	defer remote.Close()
	if _, err := c.Write([]byte{5, 0, 0, 1, 0, 0, 0, 0, 0, 0}); err != nil {
		return
	}
	done := make(chan struct{}, 2)
	pipe := func(dst, src net.Conn) {
		io.Copy(dst, src)
		// One side finished sending: tell the other, and let what is still coming
		// the other way arrive.
		if half, ok := dst.(interface{ CloseWrite() error }); ok {
			half.CloseWrite()
		} else {
			dst.Close()
		}
		done <- struct{}{}
	}
	go pipe(remote, c)
	go pipe(c, remote)
	select {
	case <-done:
		select {
		case <-done:
		case <-time.After(30 * time.Second):
		case <-m.ctx.Done():
		}
	case <-m.ctx.Done():
	}
}
