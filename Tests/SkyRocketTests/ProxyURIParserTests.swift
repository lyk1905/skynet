import XCTest
@testable import SkyRocketCore

final class ProxyURIParserTests: XCTestCase {
    func testShadowsocksSIP002ParseAndSerialize() throws {
        let userInfo = ProxyURIParser.encodeBase64String("chacha20-ietf-poly1305:my-secret-pass")
        let uri = "ss://\(userInfo)@ss.example.com:8388#Tokyo%20SS"
        let node = try ProxyURIParser.parse(uri)

        XCTAssertEqual(node.protocolType, .ss)
        XCTAssertEqual(node.name, "Tokyo SS")
        XCTAssertEqual(node.host, "ss.example.com")
        XCTAssertEqual(node.port, 8388)
        XCTAssertEqual(node.method, "chacha20-ietf-poly1305")
        XCTAssertEqual(node.password, "my-secret-pass")

        let serialized = ProxyURIParser.serialize(node)
        let reparsed = try ProxyURIParser.parse(serialized)
        XCTAssertEqual(reparsed.host, node.host)
        XCTAssertEqual(reparsed.port, node.port)
        XCTAssertEqual(reparsed.method, node.method)
        XCTAssertEqual(reparsed.password, node.password)
        XCTAssertEqual(reparsed.name, node.name)
    }

    func testShadowsocksLegacyBase64Parse() throws {
        let raw = ProxyURIParser.encodeBase64String("aes-256-gcm:legacyPass@198.51.100.10:9000")
        let node = try ProxyURIParser.parse("ss://\(raw)#LegacyNode")

        XCTAssertEqual(node.protocolType, .ss)
        XCTAssertEqual(node.host, "198.51.100.10")
        XCTAssertEqual(node.port, 9000)
        XCTAssertEqual(node.method, "aes-256-gcm")
        XCTAssertEqual(node.password, "legacyPass")
        XCTAssertEqual(node.name, "LegacyNode")
    }

    func testVMessParseAndSerializeRoundTrip() throws {
        let json = """
        {"v":"2","ps":"Frankfurt VMess","add":"de.example.net","port":"443","id":"a4c1e9f0-3d2b-4a8e-b71f-9c6d4e2a1b05","aid":"0","scy":"auto","net":"ws","type":"none","host":"cdn.example.net","path":"/vmess","tls":"tls","sni":"de.example.net"}
        """
        let uri = "vmess://\(ProxyURIParser.encodeBase64String(json))"
        let node = try ProxyURIParser.parse(uri)

        XCTAssertEqual(node.protocolType, .vmess)
        XCTAssertEqual(node.name, "Frankfurt VMess")
        XCTAssertEqual(node.host, "de.example.net")
        XCTAssertEqual(node.port, 443)
        XCTAssertEqual(node.uuid, "a4c1e9f0-3d2b-4a8e-b71f-9c6d4e2a1b05")
        XCTAssertEqual(node.alterId, 0)
        XCTAssertEqual(node.network, .ws)
        XCTAssertTrue(node.tls)
        XCTAssertEqual(node.wsPath, "/vmess")
        XCTAssertEqual(node.wsHost, "cdn.example.net")
        XCTAssertEqual(node.sni, "de.example.net")

        let reparsed = try ProxyURIParser.parse(ProxyURIParser.serialize(node))
        XCTAssertEqual(reparsed.name, node.name)
        XCTAssertEqual(reparsed.uuid, node.uuid)
        XCTAssertEqual(reparsed.wsPath, node.wsPath)
        XCTAssertEqual(reparsed.tls, node.tls)
    }

    func testVLESSParseAndSerializeRoundTrip() throws {
        let uri = "vless://8f6d2e4c-1b9a-4d3e-9a7c-2f8b5e1c4a90@jp.example.net:443?encryption=none&security=tls&type=ws&sni=jp.example.net&path=%2Fvless&host=ws.example.net&flow=xtls-rprx-vision&allowInsecure=1#Tokyo%20VLESS"
        let node = try ProxyURIParser.parse(uri)

        XCTAssertEqual(node.protocolType, .vless)
        XCTAssertEqual(node.name, "Tokyo VLESS")
        XCTAssertEqual(node.uuid, "8f6d2e4c-1b9a-4d3e-9a7c-2f8b5e1c4a90")
        XCTAssertEqual(node.host, "jp.example.net")
        XCTAssertEqual(node.port, 443)
        XCTAssertEqual(node.network, .ws)
        XCTAssertTrue(node.tls)
        XCTAssertEqual(node.sni, "jp.example.net")
        XCTAssertEqual(node.wsPath, "/vless")
        XCTAssertEqual(node.wsHost, "ws.example.net")
        XCTAssertEqual(node.flow, "xtls-rprx-vision")
        XCTAssertTrue(node.allowInsecure)

        let reparsed = try ProxyURIParser.parse(ProxyURIParser.serialize(node))
        XCTAssertEqual(reparsed.uuid, node.uuid)
        XCTAssertEqual(reparsed.sni, node.sni)
        XCTAssertEqual(reparsed.wsPath, node.wsPath)
        XCTAssertEqual(reparsed.flow, node.flow)
        XCTAssertEqual(reparsed.allowInsecure, node.allowInsecure)
    }

    func testTrojanParseAndSerializeRoundTrip() throws {
        let uri = "trojan://super-secret@us.example.net:443?security=tls&type=tcp&sni=us.example.net&allowInsecure=1#San%20Jose"
        let node = try ProxyURIParser.parse(uri)

        XCTAssertEqual(node.protocolType, .trojan)
        XCTAssertEqual(node.password, "super-secret")
        XCTAssertEqual(node.host, "us.example.net")
        XCTAssertEqual(node.port, 443)
        XCTAssertTrue(node.tls)
        XCTAssertEqual(node.sni, "us.example.net")
        XCTAssertTrue(node.allowInsecure)
        XCTAssertEqual(node.name, "San Jose")

        let reparsed = try ProxyURIParser.parse(ProxyURIParser.serialize(node))
        XCTAssertEqual(reparsed.password, node.password)
        XCTAssertEqual(reparsed.sni, node.sni)
        XCTAssertEqual(reparsed.name, node.name)
    }

    func testSocks5AndHTTPParseAndSerializeRoundTrip() throws {
        let socksNode = try ProxyURIParser.parse("socks5://alice:p4ss@127.0.0.1:1080#LocalSocks")
        XCTAssertEqual(socksNode.protocolType, .socks5)
        XCTAssertEqual(socksNode.username, "alice")
        XCTAssertEqual(socksNode.password, "p4ss")
        XCTAssertEqual(socksNode.host, "127.0.0.1")
        XCTAssertEqual(socksNode.port, 1080)
        XCTAssertEqual(socksNode.name, "LocalSocks")

        let socksReparsed = try ProxyURIParser.parse(ProxyURIParser.serialize(socksNode))
        XCTAssertEqual(socksReparsed.username, "alice")
        XCTAssertEqual(socksReparsed.password, "p4ss")
        XCTAssertEqual(socksReparsed.port, 1080)

        // Base64 Shadowrocket socks:// format
        let b64Socks = ProxyURIParser.encodeBase64String("bob:secret@10.0.0.2:1081")
        let socksB64Node = try ProxyURIParser.parse("socks://\(b64Socks)#B64Socks")
        XCTAssertEqual(socksB64Node.host, "10.0.0.2")
        XCTAssertEqual(socksB64Node.port, 1081)
        XCTAssertEqual(socksB64Node.username, "bob")

        let httpNode = try ProxyURIParser.parse("https://corp:tok@proxy.example.com:8443#CorpHTTPS")
        XCTAssertEqual(httpNode.protocolType, .http)
        XCTAssertTrue(httpNode.tls)
        XCTAssertEqual(httpNode.username, "corp")
        XCTAssertEqual(httpNode.password, "tok")
        XCTAssertEqual(httpNode.port, 8443)

        let httpReparsed = try ProxyURIParser.parse(ProxyURIParser.serialize(httpNode))
        XCTAssertTrue(httpReparsed.tls)
        XCTAssertEqual(httpReparsed.host, "proxy.example.com")
    }

    func testInvalidURIsThrowErrors() {
        XCTAssertThrowsError(try ProxyURIParser.parse("ftp://example.com:21")) { error in
            XCTAssertEqual(error as? ProxyURIError, .unsupportedScheme("ftp"))
        }
        XCTAssertThrowsError(try ProxyURIParser.parse("not-a-uri"))
        XCTAssertThrowsError(try ProxyURIParser.parse("vless://missing-port"))
    }

    func testBase64SubscriptionDecoding() {
        let ssInfo = ProxyURIParser.encodeBase64String("aes-256-gcm:pass1")
        let rawList = [
            "ss://\(ssInfo)@1.2.3.4:8388#Node1",
            "trojan://pass2@5.6.7.8:443?sni=5.6.7.8#Node2",
            "socks5://127.0.0.1:1080#Node3"
        ].joined(separator: "\n")
        let encoded = ProxyURIParser.encodeBase64String(rawList)

        let result = SubscriptionParser.parse(encoded, groupName: "SubA")
        XCTAssertEqual(result.format, .base64)
        XCTAssertEqual(result.nodes.count, 3)
        XCTAssertEqual(result.nodes.map(\.name), ["Node1", "Node2", "Node3"])
        XCTAssertTrue(result.nodes.allSatisfy { $0.groupName == "SubA" })
    }

    func testClashYAMLAndShadowrocketConfSubscriptionParsing() {
        let clashYAML = """
        port: 7890
        proxies:
          - {name: "HK SS", type: ss, server: hk.example.com, port: 8388, cipher: aes-256-gcm, password: secret}
          - name: "JP Trojan"
            type: trojan
            server: jp.example.com
            port: 443
            password: tpass
            sni: jp.example.com
        proxy-groups:
          - name: Proxy
        """
        let clashResult = SubscriptionParser.parse(clashYAML, groupName: "ClashSub")
        XCTAssertEqual(clashResult.format, .clashYAML)
        XCTAssertEqual(clashResult.nodes.count, 2)
        XCTAssertEqual(clashResult.nodes[0].name, "HK SS")
        XCTAssertEqual(clashResult.nodes[0].protocolType, .ss)
        XCTAssertEqual(clashResult.nodes[1].name, "JP Trojan")
        XCTAssertEqual(clashResult.nodes[1].protocolType, .trojan)

        let srConf = """
        [General]
        ipv6 = false
        [Proxy]
        SG-Edge = ss, sg.example.com, 8388, encrypt-method=chacha20-ietf-poly1305, password=abc
        US-HTTP = https, us.example.com, 443, username=u, password=p
        [Rule]
        FINAL,PROXY
        """
        let srResult = SubscriptionParser.parse(srConf, groupName: "SRSub")
        XCTAssertEqual(srResult.format, .shadowrocketConf)
        XCTAssertEqual(srResult.nodes.count, 2)
        XCTAssertEqual(srResult.nodes[0].protocolType, .ss)
        XCTAssertEqual(srResult.nodes[1].protocolType, .http)
        XCTAssertTrue(srResult.nodes[1].tls)
    }
}
