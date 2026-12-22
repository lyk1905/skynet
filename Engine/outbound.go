package main

import (
	"errors"
	"strings"

	v2 "github.com/v2fly/v2ray-core/v5"
	"github.com/v2fly/v2ray-core/v5/app/dispatcher"
	"github.com/v2fly/v2ray-core/v5/app/proxyman"
	_ "github.com/v2fly/v2ray-core/v5/app/proxyman/inbound"
	_ "github.com/v2fly/v2ray-core/v5/app/proxyman/outbound"
	vnet "github.com/v2fly/v2ray-core/v5/common/net"
	"github.com/v2fly/v2ray-core/v5/common/protocol"
	"github.com/v2fly/v2ray-core/v5/common/serial"
	"github.com/v2fly/v2ray-core/v5/common/uuid"
	connect "github.com/v2fly/v2ray-core/v5/proxy/http"
	ss "github.com/v2fly/v2ray-core/v5/proxy/shadowsocks"
	"github.com/v2fly/v2ray-core/v5/proxy/socks"
	"github.com/v2fly/v2ray-core/v5/proxy/trojan"
	"github.com/v2fly/v2ray-core/v5/proxy/vless"
	vl "github.com/v2fly/v2ray-core/v5/proxy/vless/outbound"
	"github.com/v2fly/v2ray-core/v5/proxy/vmess"
	vm "github.com/v2fly/v2ray-core/v5/proxy/vmess/outbound"
	"github.com/v2fly/v2ray-core/v5/transport/internet"
	_ "github.com/v2fly/v2ray-core/v5/transport/internet/tcp"
	"github.com/v2fly/v2ray-core/v5/transport/internet/tls"
	"github.com/v2fly/v2ray-core/v5/transport/internet/websocket"
	"google.golang.org/protobuf/types/known/anypb"
)

// Only typed, allowlisted settings cross the boundary. No config loader, local
// listener, environment proxy, freedom/direct outbound or user-supplied routing.
type node struct {
	ProtocolType, Host, Username, Password, UUID, Method string
	Network, SNI, WSPath, WSHost, Flow, Obfs             string
	Port, AlterID                                        int
	TLS, AllowInsecure                                   bool
}

var unsupported = errors.New("invalid or unsupported proxy settings")

func (n node) outbound() (*v2.Instance, error) {
	host := strings.Trim(n.Host, "[]")
	if host == "" || strings.ContainsAny(host+n.SNI+n.WSHost, "\r\n \t/@") ||
		n.Port < 1 || n.Port > 65535 || n.AllowInsecure || n.Flow != "" || n.Obfs != "" ||
		n.AlterID != 0 || (n.Network != "tcp" && n.Network != "ws") {
		return nil, unsupported
	}
	stream := &internet.StreamConfig{ProtocolName: "tcp"}
	if n.Network == "ws" {
		if n.ProtocolType != "vmess" && n.ProtocolType != "vless" && n.ProtocolType != "trojan" {
			return nil, unsupported
		}
		ws := &websocket.Config{Path: n.WSPath}
		if n.WSHost != "" {
			ws.Header = []*websocket.Header{{Key: "Host", Value: n.WSHost}}
		}
		stream.ProtocolName = "websocket"
		stream.TransportSettings = []*internet.TransportConfig{{ProtocolName: "websocket", Settings: serial.ToTypedMessage(ws)}}
	}
	if n.TLS {
		if n.ProtocolType == "ss" || n.ProtocolType == "socks5" {
			return nil, unsupported
		}
		server := n.SNI
		if server == "" {
			server = host
		}
		security := serial.ToTypedMessage(&tls.Config{ServerName: server, NextProtocol: []string{"http/1.1"}})
		stream.SecurityType = serial.V2Type(security)
		stream.SecuritySettings = []*anypb.Any{security}
	}
	servers := []*protocol.ServerEndpoint{{Address: vnet.NewIPOrDomain(vnet.ParseAddress(host)), Port: uint32(n.Port)}}
	var account, client *anypb.Any
	switch n.ProtocolType {
	case "socks5", "http":
		if n.Username == "" && n.Password != "" || len(n.Username) > 255 || len(n.Password) > 255 {
			return nil, unsupported
		}
		if n.ProtocolType == "socks5" {
			if n.Username != "" {
				account = serial.ToTypedMessage(&socks.Account{Username: n.Username, Password: n.Password})
			}
		} else {
			if n.Username != "" {
				account = serial.ToTypedMessage(&connect.Account{Username: n.Username, Password: n.Password})
			}
		}
	case "ss":
		cipher, ok := map[string]ss.CipherType{
			"aes-128-gcm":            ss.CipherType_AES_128_GCM,
			"aes-256-gcm":            ss.CipherType_AES_256_GCM,
			"chacha20-ietf-poly1305": ss.CipherType_CHACHA20_POLY1305,
		}[n.Method]
		if !ok || n.Password == "" {
			return nil, unsupported
		}
		account = serial.ToTypedMessage(&ss.Account{Password: n.Password, CipherType: cipher})
	case "trojan":
		if !n.TLS || n.Password == "" {
			return nil, unsupported
		}
		account = serial.ToTypedMessage(&trojan.Account{Password: n.Password})
	case "vless", "vmess":
		n.UUID = strings.ReplaceAll(n.UUID, "-", "")
		if len(n.UUID) != 32 {
			return nil, unsupported
		}
		if _, err := uuid.ParseString(n.UUID); err != nil {
			return nil, unsupported
		}
		if n.ProtocolType == "vless" {
			if !n.TLS || n.Method != "none" {
				return nil, unsupported
			}
			account = serial.ToTypedMessage(&vless.Account{Id: n.UUID, Encryption: "none"})
		} else {
			kind, ok := map[string]protocol.SecurityType{
				"auto":              protocol.SecurityType_AUTO,
				"aes-128-gcm":       protocol.SecurityType_AES128_GCM,
				"chacha20-poly1305": protocol.SecurityType_CHACHA20_POLY1305,
			}[n.Method]
			if !ok {
				return nil, unsupported
			}
			account = serial.ToTypedMessage(&vmess.Account{Id: n.UUID, SecuritySettings: &protocol.SecurityConfig{Type: kind}})
		}
	default:
		return nil, unsupported
	}
	if account != nil {
		servers[0].User = []*protocol.User{{Account: account}}
	}
	// Serialize only after attaching credentials to the endpoint.
	switch n.ProtocolType {
	case "socks5":
		client = serial.ToTypedMessage(&socks.ClientConfig{Server: servers})
	case "http":
		client = serial.ToTypedMessage(&connect.ClientConfig{Server: servers})
	case "ss":
		client = serial.ToTypedMessage(&ss.ClientConfig{Server: servers})
	case "trojan":
		client = serial.ToTypedMessage(&trojan.ClientConfig{Server: servers})
	case "vless":
		client = serial.ToTypedMessage(&vl.Config{Vnext: servers})
	case "vmess":
		client = serial.ToTypedMessage(&vm.Config{Receiver: servers})
	}
	instance, err := v2.New(&v2.Config{
		App: []*anypb.Any{
			serial.ToTypedMessage(&dispatcher.Config{}),
			serial.ToTypedMessage(&proxyman.InboundConfig{}),
			serial.ToTypedMessage(&proxyman.OutboundConfig{}),
		},
		Outbound: []*v2.OutboundHandlerConfig{{
			ProxySettings:  client,
			SenderSettings: serial.ToTypedMessage(&proxyman.SenderConfig{StreamSettings: stream}),
		}},
	})
	if err != nil {
		return nil, err
	}
	if err = instance.Start(); err != nil {
		instance.Close()
		return nil, err
	}
	return instance, nil
}
