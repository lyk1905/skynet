package main

import (
	"bytes"
	"context"
	"crypto/tls"
	"encoding/binary"
	"errors"
	"io"
	"net"
	"net/http"
	"net/url"
	"time"

	"github.com/miekg/dns"
)

var resolverError = errors.New("proxy DNS exchange failed")

// Use the same proxied DNS path for both admission and packet traffic.
// Admission and health checks have no user flow, so never enter Data.
func (e *engine) healthy() bool {
	var q dns.Msg
	q.SetQuestion(".", dns.TypeNS)
	b, _ := q.Pack()
	answer, err := e.exchange(e.ctx, b)
	var reply dns.Msg
	return err == nil && reply.Unpack(answer) == nil && reply.Rcode == dns.RcodeSuccess && len(reply.Answer) > 0
}

func (e *engine) exchange(parent context.Context, query []byte) ([]byte, error) {
	var q dns.Msg
	if q.Unpack(query) != nil || q.Response || len(q.Question) != 1 {
		return nil, resolverError
	}
	endpoint, err := url.Parse(e.cfg.DNSConfig.DoHURL)
	if err != nil || endpoint.Scheme != "https" || endpoint.Hostname() == "" || endpoint.User != nil {
		return nil, resolverError
	}
	ctx, cancel := context.WithTimeout(parent, 9*time.Second)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, "POST", endpoint.String(), bytes.NewReader(query))
	if err != nil {
		return nil, err
	}
	req.Header.Set("Content-Type", "application/dns-message")
	req.Header.Set("Accept", "application/dns-message")
	transport := &http.Transport{
		DialContext:       e.dial,
		TLSClientConfig:   &tls.Config{RootCAs: e.resolverRoots, MinVersion: tls.VersionTLS12},
		DisableKeepAlives: true, TLSHandshakeTimeout: 7 * time.Second, MaxResponseHeaderBytes: 16384,
	}
	resp, err := transport.RoundTrip(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != 200 {
		return nil, resolverError
	}
	body, err := io.ReadAll(io.LimitReader(resp.Body, 65536))
	var response dns.Msg
	if err != nil || len(body) > 65535 || response.Unpack(body) != nil || !response.Response || response.Id != q.Id ||
		len(response.Question) != 1 || response.Question[0] != q.Question[0] {
		return nil, resolverError
	}
	return body, nil
}

func (e *engine) serveDNS(ctx context.Context, c net.Conn, f *flow) {
	tcp := f.Transport == "TCP"
	b := make([]byte, 4096)
	for {
		c.SetDeadline(time.Now().Add(15 * time.Second))
		var n int
		var err error
		if tcp {
			if _, err = io.ReadFull(c, b[:2]); err != nil {
				return
			}
			n = int(binary.BigEndian.Uint16(b))
			if n > len(b) {
				return
			}
			_, err = io.ReadFull(c, b[:n])
		} else {
			n, err = c.Read(b)
		}
		if err != nil {
			return
		}
		e.count(f, n, false)
		answer, err := e.exchange(ctx, b[:n])
		if err != nil {
			return
		}
		if tcp {
			answer = append(binary.BigEndian.AppendUint16(nil, uint16(len(answer))), answer...)
		} else if len(answer) > 1232 {
			var msg dns.Msg
			if msg.Unpack(answer) != nil {
				return
			}
			msg.Truncate(1232)
			answer, err = msg.Pack()
			if err != nil {
				return
			}
		}
		written, err := c.Write(answer)
		if tcp {
			written -= 2
		}
		e.count(f, written, true)
		if err != nil {
			return
		}
	}
}
