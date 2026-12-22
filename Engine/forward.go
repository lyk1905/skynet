package main

import (
	"context"
	"crypto/x509"
	"encoding/json"
	"net"
	"runtime/debug"
	"sync"
	"time"

	v2 "github.com/v2fly/v2ray-core/v5"
	"github.com/v2fly/v2ray-core/v5/common/log"
	vnet "github.com/v2fly/v2ray-core/v5/common/net"
	"github.com/xjasonlyu/tun2socks/v2/core"
	"github.com/xjasonlyu/tun2socks/v2/core/adapter"
	"github.com/xjasonlyu/tun2socks/v2/core/option"
	"gvisor.dev/gvisor/pkg/buffer"
	"gvisor.dev/gvisor/pkg/tcpip/header"
	"gvisor.dev/gvisor/pkg/tcpip/link/channel"
	"gvisor.dev/gvisor/pkg/tcpip/stack"
)

const mtu = 1400

// The library otherwise prints destinations and proxy addresses to stdout.
type silentLogger struct{}

func (silentLogger) Handle(log.Message) {}
func init()                             { log.RegisterHandler(silentLogger{}) }

type config struct {
	Node      node
	DNSConfig struct {
		DoHURL string
	}
}

// No addresses, query names, user identifiers, credentials or payloads in IPC.
type flow struct {
	ID        int
	Transport string
	Port      uint16
	Started   int64
	Up, Down  int64
}

type counters struct {
	Up, Down               int64
	Active, Total, Blocked int
	Recent                 []*flow
}

type engine struct {
	ctx           context.Context
	cancel        context.CancelFunc
	client        *v2.Instance
	link          *channel.Endpoint
	stack         *stack.Stack
	cfg           config
	resolverRoots *x509.CertPool // nil = platform trust; no configuration override
	slots         chan struct{}
	mu            sync.Mutex
	stats         counters
}

func newEngine(cfg config) (*engine, error) {
	debug.SetMemoryLimit(24 << 20)
	client, err := cfg.Node.outbound()
	if err != nil {
		return nil, err
	}
	ctx, cancel := context.WithCancel(context.Background())
	e := &engine{ctx: ctx, cancel: cancel, client: client, cfg: cfg, slots: make(chan struct{}, 96),
		link: channel.New(256, mtu, ""), stats: counters{Recent: []*flow{}}}
	e.stack, err = core.CreateStack(&core.Config{LinkEndpoint: e.link, TransportHandler: e, ICMPHandler: e,
		Options: []option.Option{
			option.WithTCPSendBufferSizeRange(4096, 32768, 131072),
			option.WithTCPReceiveBufferSizeRange(4096, 32768, 131072),
		}})
	if err != nil {
		cancel()
		client.Close()
		e.link.Close()
		return nil, err
	}
	return e, nil
}

func (e *engine) close() {
	e.cancel()
	e.stack.Close()
	e.link.Close()
	e.client.Close()
}

func (e *engine) snapshot() []byte {
	e.mu.Lock()
	defer e.mu.Unlock()
	b, _ := json.Marshal(e.stats)
	return b
}

func inject(link *channel.Endpoint, data []byte) {
	if len(data) == 0 {
		return
	}
	packet := stack.NewPacketBuffer(stack.PacketBufferOptions{Payload: buffer.MakeWithData(data)})
	defer packet.DecRef()
	switch header.IPVersion(data) {
	case 4:
		link.InjectInbound(header.IPv4ProtocolNumber, packet)
	case 6:
		link.InjectInbound(header.IPv6ProtocolNumber, packet)
	}
}

func readIP(ctx context.Context, link *channel.Endpoint) []byte {
	p := link.ReadContext(ctx)
	if p == nil {
		return nil
	}
	defer p.DecRef()
	b := p.ToBuffer()
	defer b.Release()
	return append([]byte(nil), b.Flatten()...)
}

// Do not synthesize successful pings in the local TCP/IP stack.
func (e *engine) HandlePacket(p adapter.Packet) bool { p.Buffer().DecRef(); return true }
func (e *engine) HandleTCP(c adapter.TCPConn)        { e.accept(c, c.ID(), "TCP") }
func (e *engine) HandleUDP(c adapter.UDPConn)        { e.accept(c, c.ID(), "UDP") }

func (e *engine) accept(c net.Conn, id stack.TransportEndpointID, kind string) {
	dns := id.LocalAddress.String() == "198.18.0.2" && id.LocalPort == 53
	unsupportedUDP := kind == "UDP" && !dns && (e.cfg.Node.ProtocolType == "http" || e.cfg.Node.ProtocolType == "socks5")
	if !unsupportedUDP && e.ctx.Err() == nil {
		select {
		case e.slots <- struct{}{}:
			go func() {
				defer func() { <-e.slots }()
				defer c.Close()
				e.forward(c, id, kind, dns)
			}()
			return
		default:
		}
	}
	e.mu.Lock()
	e.stats.Blocked++
	e.mu.Unlock()
	c.Close()
}

func (e *engine) forward(local net.Conn, id stack.TransportEndpointID, kind string, dns bool) {
	ctx, cancel := context.WithCancel(e.ctx)
	defer cancel()
	stop := context.AfterFunc(ctx, func() { local.Close() })
	defer stop()
	f := &flow{Transport: kind, Port: id.LocalPort, Started: time.Now().Unix()}
	e.mu.Lock()
	e.stats.Active++
	e.mu.Unlock()
	defer func() { e.mu.Lock(); e.stats.Active--; e.mu.Unlock() }()
	if dns {
		e.serveDNS(ctx, local, f)
		return
	}
	addr := vnet.IPAddress(id.LocalAddress.AsSlice())
	dest := vnet.TCPDestination(addr, vnet.Port(id.LocalPort))
	if kind == "UDP" {
		dest = vnet.UDPDestination(addr, vnet.Port(id.LocalPort))
	}
	remote, err := v2.Dial(ctx, e.client, dest)
	if err != nil {
		return
	}
	closeRemote := sync.OnceFunc(func() { remote.Close() })
	defer closeRemote()
	wakeRemote := context.AfterFunc(ctx, closeRemote)
	defer wakeRemote()
	// V2Fly's in-memory pipe has no SetDeadline implementation. Cancellation
	// closes both ends and wakes a blocked read, including provider shutdown.
	finished := make(chan struct{})
	go func() {
		defer close(finished)
		e.copy(local, remote, f, true)
		cancel()
	}()
	e.copy(remote, local, f, false)
	cancel()
	<-finished
}

func (e *engine) copy(dst, src net.Conn, f *flow, download bool) {
	b := make([]byte, 8192)
	for {
		if f.Transport == "UDP" && !download {
			src.SetReadDeadline(time.Now().Add(45 * time.Second))
		}
		n, err := src.Read(b)
		if n > 0 {
			written, werr := dst.Write(b[:n])
			e.count(f, written, download)
			if werr != nil || written != n {
				return
			}
		}
		if err != nil {
			return
		}
	}
}

func (e *engine) count(f *flow, n int, down bool) {
	if n <= 0 {
		return
	}
	e.mu.Lock()
	defer e.mu.Unlock()
	if f.ID == 0 {
		e.stats.Total++
		f.ID = e.stats.Total
		e.stats.Recent = append([]*flow{f}, e.stats.Recent...)
		if len(e.stats.Recent) > 50 {
			e.stats.Recent = e.stats.Recent[:50]
		}
	}
	if down {
		f.Down += int64(n)
		e.stats.Down += int64(n)
	} else {
		f.Up += int64(n)
		e.stats.Up += int64(n)
	}
}

func (e *engine) dial(ctx context.Context, network, address string) (net.Conn, error) {
	dest, err := vnet.ParseDestination("tcp:" + address)
	if err != nil {
		return nil, err
	}
	// net/http cancels the dial context as soon as the dial succeeds. Keep
	// the proxy pipe alive until the request closes or the engine stops.
	if ctx.Err() != nil {
		return nil, ctx.Err()
	}
	return v2.Dial(e.ctx, e.client, dest)
}
