//go:build !ios

package main

import "C"
import (
	"context"
	"io"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"strconv"
	"time"

	"gvisor.dev/gvisor/pkg/tcpip"
	"gvisor.dev/gvisor/pkg/tcpip/adapters/gonet"
	"gvisor.dev/gvisor/pkg/tcpip/header"
	"gvisor.dev/gvisor/pkg/tcpip/link/channel"
	"gvisor.dev/gvisor/pkg/tcpip/network/ipv4"
	"gvisor.dev/gvisor/pkg/tcpip/stack"
	"gvisor.dev/gvisor/pkg/tcpip/transport/tcp"
)

// The macOS diagnostic uses an isolated client NIC instead of installing OS
// routes. Both halves exchange raw IP packets with the production data plane.
func pump(ctx context.Context, from, to *channel.Endpoint) {
	for {
		b := readIP(ctx, from)
		if len(b) == 0 {
			return
		}
		inject(to, b)
	}
}

//export SkyCheck
func SkyCheck(id C.longlong, target *C.char) *C.char {
	e := lookup(id)
	if e == nil {
		return nil
	}
	u, err := url.Parse(C.GoString(target))
	if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.User != nil {
		return nil
	}
	ip, err := netip.ParseAddr(u.Hostname())
	if err != nil || !ip.Is4() {
		return nil
	}
	s := stack.New(stack.Options{
		NetworkProtocols:   []stack.NetworkProtocolFactory{ipv4.NewProtocol},
		TransportProtocols: []stack.TransportProtocolFactory{tcp.NewProtocol},
	})
	defer s.Close()
	link := channel.New(128, mtu, "")
	defer link.Close()
	if s.CreateNIC(1, link) != nil {
		return nil
	}
	local := tcpip.AddrFrom4([4]byte{198, 18, 0, 1})
	if s.AddProtocolAddress(1, tcpip.ProtocolAddress{
		Protocol: ipv4.ProtocolNumber, AddressWithPrefix: local.WithPrefix(),
	}, stack.AddressProperties{}) != nil {
		return nil
	}
	s.SetRouteTable([]tcpip.Route{{Destination: header.IPv4EmptySubnet, NIC: 1}})
	ctx, cancel := context.WithTimeout(e.ctx, 12*time.Second)
	defer cancel()
	go pump(ctx, link, e.link)
	go pump(ctx, e.link, link)
	t := http.Transport{DisableKeepAlives: true, DialContext: func(ctx context.Context, network, address string) (net.Conn, error) {
		_, p, err := net.SplitHostPort(address)
		if err != nil {
			return nil, err
		}
		port, err := strconv.ParseUint(p, 10, 16)
		if err != nil {
			return nil, err
		}
		return gonet.DialContextTCP(ctx, s, tcpip.FullAddress{NIC: 1, Addr: tcpip.AddrFrom4(ip.As4()), Port: uint16(port)}, ipv4.ProtocolNumber)
	}}
	req, err := http.NewRequestWithContext(ctx, "GET", u.String(), nil)
	if err != nil {
		return nil
	}
	resp, err := t.RoundTrip(req)
	if err != nil {
		return nil
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(io.LimitReader(resp.Body, 1024))
	if err != nil {
		return nil
	}
	return C.CString(resp.Status + " " + strconv.QuoteToASCII(string(body)))
}
