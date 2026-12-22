package main

import (
	"crypto/x509"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"sync/atomic"
	"testing"

	"github.com/miekg/dns"
)

func TestAdmissionThroughProxy(t *testing.T) {
	var requests atomic.Int32
	resolver := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		b, _ := io.ReadAll(r.Body)
		var query, reply dns.Msg
		if query.Unpack(b) != nil || r.Method != "POST" {
			w.WriteHeader(400)
			return
		}
		requests.Add(1)
		reply.SetReply(&query)
		ns, _ := dns.NewRR(". 60 IN NS ns.test.")
		reply.Answer = []dns.RR{ns}
		b, _ = reply.Pack()
		w.Header().Set("Content-Type", "application/dns-message")
		w.Write(b)
	}))
	defer resolver.Close()
	var denied atomic.Bool
	proxy := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != "CONNECT" || r.Host != resolver.Listener.Addr().String() || denied.Load() {
			w.WriteHeader(http.StatusForbidden)
			return
		}
		server, err := net.Dial("tcp", resolver.Listener.Addr().String())
		if err != nil {
			t.Error(err)
			return
		}
		defer server.Close()
		client, rw, err := w.(http.Hijacker).Hijack()
		if err != nil {
			t.Error(err)
			return
		}
		defer client.Close()
		io.WriteString(client, "HTTP/1.1 200 OK\r\n\r\n")
		go io.Copy(server, rw.Reader)
		io.Copy(client, server)
	}))
	defer proxy.Close()
	cfg := config{Node: node{Host: "127.0.0.1", Port: proxy.Listener.Addr().(*net.TCPAddr).Port, Network: "tcp", ProtocolType: "http"}}
	cfg.DNSConfig.DoHURL = resolver.URL + "/dns-query"
	e, err := newEngine(cfg)
	if err != nil {
		t.Fatal(err)
	}
	defer e.close()
	e.resolverRoots = x509.NewCertPool()
	e.resolverRoots.AddCert(resolver.Certificate())
	if !e.healthy() || requests.Load() != 1 {
		t.Fatal("admission failed with working proxy")
	}
	denied.Store(true)
	if e.healthy() || requests.Load() != 1 {
		t.Fatal("admission did not fail closed")
	}
	if e.stats.Total != 0 || e.stats.Up != 0 || e.stats.Down != 0 || len(e.stats.Recent) != 0 {
		t.Fatal("admission counted as user traffic")
	}
}

func TestOutboundScope(t *testing.T) {
	for _, kind := range []string{"ss", "vmess", "vless", "trojan", "socks5", "http"} {
		n := node{Host: "127.0.0.1", Port: 8888, Network: "tcp", ProtocolType: kind, UUID: "c2706412-9d30-4122-a519-633bd9ea121c"}
		switch kind {
		case "ss":
			n.Method = "aes-256-gcm"
			n.Password = "fixture"
		case "vmess":
			n.Method = "auto"
			n.Network = "ws"
		case "vless":
			n.Method = "none"
			n.TLS = true
			n.Network = "ws"
		case "trojan":
			n.TLS = true
			n.Password = "fixture"
		}
		e, err := newEngine(config{Node: n})
		if err != nil {
			t.Fatalf("%s: %v", kind, err)
		}
		e.close()
		n.AllowInsecure = true
		if _, err := n.outbound(); err == nil {
			t.Fatal("insecure settings accepted")
		}
	}
	for _, n := range []node{
		{Host: "127.0.0.1", Port: 80, Network: "tcp", ProtocolType: "direct"},
		{Host: "127.0.0.1", Port: 80, Network: "tcp", ProtocolType: "trojan", Password: "fixture"},
		{Host: "127.0.0.1", Port: 80, Network: "grpc", ProtocolType: "http"},
		{Host: "127.0.0.1", Port: 80, Network: "tcp", ProtocolType: "ss", Method: "none", Password: "fixture"},
	} {
		if _, err := n.outbound(); err == nil {
			t.Fatal("unsupported configuration accepted")
		}
	}
}
