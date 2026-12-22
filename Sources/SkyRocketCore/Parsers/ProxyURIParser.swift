import Foundation

public enum ProxyURIError: Error, LocalizedError, Equatable, Sendable {
    case invalidFormat(String)
    case unsupportedScheme(String)
    case invalidBase64
    case invalidJSON
    case missingHostOrPort

    public var errorDescription: String? {
        switch self {
        case let .invalidFormat(detail): return "Invalid proxy URI: \(detail)"
        case let .unsupportedScheme(scheme): return "Unsupported protocol scheme: \(scheme)"
        case .invalidBase64: return "Failed to decode Base64 payload"
        case .invalidJSON: return "Failed to parse JSON payload"
        case .missingHostOrPort: return "Missing server host or port"
        }
    }
}

public enum ProxyURIParser {
    public static func parse(_ rawURI: String, groupName: String = "Default") throws -> ProxyNode {
        let trimmed = rawURI.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let schemeEnd = trimmed.range(of: "://") else {
            throw ProxyURIError.invalidFormat("Missing scheme separator")
        }

        let scheme = trimmed[..<schemeEnd.lowerBound].lowercased()
        switch scheme {
        case "ss":
            return try parseShadowsocks(trimmed, groupName: groupName)
        case "vmess":
            return try parseVMess(trimmed, groupName: groupName)
        case "vless":
            return try parseVLESS(trimmed, groupName: groupName)
        case "trojan":
            return try parseTrojan(trimmed, groupName: groupName)
        case "socks5", "socks":
            return try parseSocks5(trimmed, groupName: groupName)
        case "http", "https":
            return try parseHTTP(trimmed, isHTTPS: scheme == "https", groupName: groupName)
        default:
            throw ProxyURIError.unsupportedScheme(scheme)
        }
    }

    public static func serialize(_ node: ProxyNode) -> String {
        switch node.protocolType {
        case .ss:
            return serializeShadowsocks(node)
        case .vmess:
            return serializeVMess(node)
        case .vless:
            return serializeVLESS(node)
        case .trojan:
            return serializeTrojan(node)
        case .socks5:
            return serializeSocks5(node)
        case .http:
            return serializeHTTP(node)
        }
    }

    // MARK: - Base64 Helpers

    public static func decodeBase64String(_ input: String) -> String? {
        guard let data = decodeBase64Data(input) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public static func decodeBase64Data(_ input: String) -> Data? {
        var cleaned = input
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: " ", with: "")
        let remainder = cleaned.count % 4
        if remainder > 0 {
            cleaned += String(repeating: "=", count: 4 - remainder)
        }
        return Data(base64Encoded: cleaned)
    }

    public static func encodeBase64String(_ input: String) -> String {
        Data(input.utf8).base64EncodedString()
    }

    // MARK: - Shadowsocks (ss://)

    private static func parseShadowsocks(_ uri: String, groupName: String) throws -> ProxyNode {
        let body = String(uri.dropFirst("ss://".count))
        let (mainAndQuery, fragment) = splitFragment(body)
        let (mainPart, queryPart) = splitQuery(mainAndQuery)
        let name = fragment.flatMap { $0.removingPercentEncoding }.flatMap { $0.isEmpty ? nil : $0 }

        var method = "aes-256-gcm"
        var password = ""
        var host = ""
        var port = 0

        if let atIndex = mainPart.lastIndex(of: "@") {
            // SIP002: ss://base64(method:password)@host:port#name (or plaintext userinfo)
            let userInfoRaw = String(mainPart[..<atIndex])
            let hostPortRaw = String(mainPart[mainPart.index(after: atIndex)...])
            let decodedUserInfo: String
            if userInfoRaw.contains(":") {
                decodedUserInfo = userInfoRaw.removingPercentEncoding ?? userInfoRaw
            } else if let decoded = decodeBase64String(userInfoRaw) {
                decodedUserInfo = decoded
            } else {
                throw ProxyURIError.invalidBase64
            }
            guard let colon = decodedUserInfo.firstIndex(of: ":") else {
                throw ProxyURIError.invalidFormat("Shadowsocks userinfo missing ':'")
            }
            method = String(decodedUserInfo[..<colon])
            password = String(decodedUserInfo[decodedUserInfo.index(after: colon)...])
            (host, port) = try parseHostPort(hostPortRaw)
        } else {
            // Legacy: ss://base64(method:password@host:port)#name
            guard let decoded = decodeBase64String(mainPart) else {
                throw ProxyURIError.invalidBase64
            }
            guard let atIndex = decoded.lastIndex(of: "@") else {
                throw ProxyURIError.invalidFormat("Legacy ss:// missing '@'")
            }
            let userInfo = String(decoded[..<atIndex])
            let hostPortRaw = String(decoded[decoded.index(after: atIndex)...])
            guard let colon = userInfo.firstIndex(of: ":") else {
                throw ProxyURIError.invalidFormat("Legacy ss:// missing ':'")
            }
            method = String(userInfo[..<colon])
            password = String(userInfo[userInfo.index(after: colon)...])
            (host, port) = try parseHostPort(hostPortRaw)
        }

        let params = parseQueryItems(queryPart)
        let obfs = params["plugin"] ?? params["obfs"] ?? ""

        return ProxyNode(
            name: name ?? "\(host):\(port)",
            protocolType: .ss,
            host: host,
            port: port,
            password: password,
            method: method,
            obfs: obfs,
            groupName: groupName
        )
    }

    private static func serializeShadowsocks(_ node: ProxyNode) -> String {
        let userInfo = encodeBase64String("\(node.method):\(node.password)")
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        var uri = "ss://\(userInfo)@\(formatHostPort(node.host, node.port))"
        if !node.obfs.isEmpty, let encoded = node.obfs.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            uri += "?plugin=\(encoded)"
        }
        if !node.name.isEmpty, let encodedName = encodeFragment(node.name) {
            uri += "#\(encodedName)"
        }
        return uri
    }

    // MARK: - VMess (vmess://)

    private static func parseVMess(_ uri: String, groupName: String) throws -> ProxyNode {
        let payloadRaw = String(uri.dropFirst("vmess://".count))
        let (base64Part, fragment) = splitFragment(payloadRaw)
        guard let data = decodeBase64Data(base64Part) else {
            throw ProxyURIError.invalidBase64
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ProxyURIError.invalidJSON
        }

        guard let host = (json["add"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !host.isEmpty else {
            throw ProxyURIError.missingHostOrPort
        }

        let port: Int
        if let intPort = json["port"] as? Int {
            port = intPort
        } else if let strPort = json["port"] as? String, let parsed = Int(strPort) {
            port = parsed
        } else {
            throw ProxyURIError.missingHostOrPort
        }

        let uuid = (json["id"] as? String) ?? ""
        let alterId: Int
        if let intAid = json["aid"] as? Int {
            alterId = intAid
        } else if let strAid = json["aid"] as? String, let parsed = Int(strAid) {
            alterId = parsed
        } else {
            alterId = 0
        }

        let method = (json["scy"] as? String) ?? (json["security"] as? String) ?? "auto"
        let netRaw = ((json["net"] as? String) ?? "tcp").lowercased()
        guard let network = TransportNetwork(rawValue: netRaw) else {
            throw ProxyURIError.invalidFormat("Unsupported VMess transport")
        }
        let tlsRaw = ((json["tls"] as? String) ?? "").lowercased()
        guard ["", "none", "0", "false", "1", "true", "tls"].contains(tlsRaw) else {
            throw ProxyURIError.invalidFormat("Unsupported VMess security")
        }
        let tls = tlsRaw == "tls" || tlsRaw == "1" || tlsRaw == "true"
        let wsHost = (json["host"] as? String) ?? ""
        let wsPath = (json["path"] as? String) ?? ""
        let sni = (json["sni"] as? String) ?? (tls && !wsHost.isEmpty ? wsHost : "")
        let ps = (json["ps"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackName = fragment?.removingPercentEncoding
        let name = [ps, fallbackName].compactMap { $0 }.first(where: { !$0.isEmpty }) ?? "\(host):\(port)"

        return ProxyNode(
            name: name,
            protocolType: .vmess,
            host: host,
            port: port,
            uuid: uuid,
            method: method,
            alterId: alterId,
            network: network,
            tls: tls,
            sni: sni,
            wsPath: wsPath,
            wsHost: wsHost,
            groupName: groupName
        )
    }

    private static func serializeVMess(_ node: ProxyNode) -> String {
        let payload: [String: Any] = [
            "v": "2",
            "ps": node.name,
            "add": node.host,
            "port": node.port,
            "id": node.uuid,
            "aid": node.alterId,
            "scy": node.method.isEmpty ? "auto" : node.method,
            "net": node.network.rawValue,
            "type": "none",
            "host": node.wsHost,
            "path": node.wsPath,
            "tls": node.tls ? "tls" : "",
            "sni": node.sni
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) else {
            return "vmess://"
        }
        return "vmess://\(data.base64EncodedString())"
    }

    // MARK: - VLESS (vless://)

    private static func parseVLESS(_ uri: String, groupName: String) throws -> ProxyNode {
        guard let components = URLComponents(string: uri),
              let host = components.host, !host.isEmpty,
              let port = components.port else {
            throw ProxyURIError.missingHostOrPort
        }

        let uuid = components.user ?? ""
        let params = queryMap(components.queryItems)
        let method = params["encryption"] ?? "none"
        let security = (params["security"] ?? "").lowercased()
        guard ["", "none", "tls"].contains(security), params["pbk"] == nil else {
            throw ProxyURIError.invalidFormat("Unsupported VLESS security")
        }
        let tls = security == "tls"
        let netRaw = (params["type"] ?? "tcp").lowercased()
        guard let network = TransportNetwork(rawValue: netRaw) else {
            throw ProxyURIError.invalidFormat("Unsupported VLESS transport")
        }
        let sni = params["sni"] ?? params["peer"] ?? ""
        let wsPath = params["path"] ?? ""
        let wsHost = params["host"] ?? ""
        let flow = params["flow"] ?? ""
        let allowInsecure = params["allowInsecure"] == "1" || params["allowInsecure"]?.lowercased() == "true"
        let name = components.fragment.flatMap { $0.isEmpty ? nil : $0 } ?? "\(host):\(port)"

        return ProxyNode(
            name: name,
            protocolType: .vless,
            host: host,
            port: port,
            uuid: uuid,
            method: method,
            network: network,
            tls: tls,
            sni: sni,
            wsPath: wsPath,
            wsHost: wsHost,
            allowInsecure: allowInsecure,
            flow: flow,
            groupName: groupName
        )
    }

    private static func serializeVLESS(_ node: ProxyNode) -> String {
        var components = URLComponents()
        components.scheme = "vless"
        components.user = node.uuid
        components.host = node.host
        components.port = node.port
        var items: [URLQueryItem] = [
            URLQueryItem(name: "encryption", value: node.method.isEmpty ? "none" : node.method),
            URLQueryItem(name: "security", value: node.tls ? "tls" : "none"),
            URLQueryItem(name: "type", value: node.network.rawValue)
        ]
        if !node.sni.isEmpty { items.append(URLQueryItem(name: "sni", value: node.sni)) }
        if !node.wsPath.isEmpty { items.append(URLQueryItem(name: "path", value: node.wsPath)) }
        if !node.wsHost.isEmpty { items.append(URLQueryItem(name: "host", value: node.wsHost)) }
        if !node.flow.isEmpty { items.append(URLQueryItem(name: "flow", value: node.flow)) }
        if node.allowInsecure { items.append(URLQueryItem(name: "allowInsecure", value: "1")) }
        components.queryItems = items
        components.fragment = node.name.isEmpty ? nil : node.name
        return components.string ?? "vless://\(node.uuid)@\(formatHostPort(node.host, node.port))"
    }

    // MARK: - Trojan (trojan://)

    private static func parseTrojan(_ uri: String, groupName: String) throws -> ProxyNode {
        guard let components = URLComponents(string: uri),
              let host = components.host, !host.isEmpty,
              let port = components.port else {
            throw ProxyURIError.missingHostOrPort
        }

        let password = components.user ?? ""
        let params = queryMap(components.queryItems)
        let sni = params["sni"] ?? params["peer"] ?? ""
        let netRaw = (params["type"] ?? "tcp").lowercased()
        guard let network = TransportNetwork(rawValue: netRaw) else {
            throw ProxyURIError.invalidFormat("Unsupported Trojan transport")
        }
        let wsPath = params["path"] ?? ""
        let wsHost = params["host"] ?? ""
        let allowInsecure = params["allowInsecure"] == "1" || params["allowInsecure"]?.lowercased() == "true"
        let security = (params["security"] ?? "tls").lowercased()
        guard ["none", "tls"].contains(security) else {
            throw ProxyURIError.invalidFormat("Unsupported Trojan security")
        }
        let tls = security != "none"
        let name = components.fragment.flatMap { $0.isEmpty ? nil : $0 } ?? "\(host):\(port)"

        return ProxyNode(
            name: name,
            protocolType: .trojan,
            host: host,
            port: port,
            password: password,
            network: network,
            tls: tls,
            sni: sni,
            wsPath: wsPath,
            wsHost: wsHost,
            allowInsecure: allowInsecure,
            groupName: groupName
        )
    }

    private static func serializeTrojan(_ node: ProxyNode) -> String {
        var components = URLComponents()
        components.scheme = "trojan"
        components.user = node.password
        components.host = node.host
        components.port = node.port
        var items: [URLQueryItem] = [
            URLQueryItem(name: "security", value: node.tls ? "tls" : "none"),
            URLQueryItem(name: "type", value: node.network.rawValue)
        ]
        if !node.sni.isEmpty { items.append(URLQueryItem(name: "sni", value: node.sni)) }
        if !node.wsPath.isEmpty { items.append(URLQueryItem(name: "path", value: node.wsPath)) }
        if !node.wsHost.isEmpty { items.append(URLQueryItem(name: "host", value: node.wsHost)) }
        if node.allowInsecure { items.append(URLQueryItem(name: "allowInsecure", value: "1")) }
        components.queryItems = items
        components.fragment = node.name.isEmpty ? nil : node.name
        return components.string ?? "trojan://\(node.password)@\(formatHostPort(node.host, node.port))"
    }

    // MARK: - SOCKS5 (socks5:// & socks://)

    private static func parseSocks5(_ uri: String, groupName: String) throws -> ProxyNode {
        // Support Shadowrocket base64 socks://base64(user:pass@host:port)#name or standard socks5://[user:pass@]host:port#name
        if let components = URLComponents(string: uri),
           let host = components.host, !host.isEmpty,
           let port = components.port {
            let name = components.fragment.flatMap { $0.isEmpty ? nil : $0 } ?? "\(host):\(port)"
            return ProxyNode(
                name: name,
                protocolType: .socks5,
                host: host,
                port: port,
                username: components.user ?? "",
                password: components.password ?? "",
                groupName: groupName
            )
        }

        let prefix = uri.lowercased().hasPrefix("socks5://") ? "socks5://" : "socks://"
        let body = String(uri.dropFirst(prefix.count))
        let (mainPart, fragment) = splitFragment(body)
        guard let decoded = decodeBase64String(mainPart) else {
            throw ProxyURIError.missingHostOrPort
        }
        var username = ""
        var password = ""
        let hostPortPart: String
        if let atIndex = decoded.lastIndex(of: "@") {
            let creds = String(decoded[..<atIndex])
            hostPortPart = String(decoded[decoded.index(after: atIndex)...])
            if let colon = creds.firstIndex(of: ":") {
                username = String(creds[..<colon])
                password = String(creds[creds.index(after: colon)...])
            } else {
                username = creds
            }
        } else {
            hostPortPart = decoded
        }
        let (host, port) = try parseHostPort(hostPortPart)
        let name = fragment?.removingPercentEncoding.flatMap { $0.isEmpty ? nil : $0 } ?? "\(host):\(port)"
        return ProxyNode(
            name: name,
            protocolType: .socks5,
            host: host,
            port: port,
            username: username,
            password: password,
            groupName: groupName
        )
    }

    private static func serializeSocks5(_ node: ProxyNode) -> String {
        var components = URLComponents()
        components.scheme = "socks5"
        if !node.username.isEmpty {
            components.user = node.username
            if !node.password.isEmpty {
                components.password = node.password
            }
        }
        components.host = node.host
        components.port = node.port
        components.fragment = node.name.isEmpty ? nil : node.name
        return components.string ?? "socks5://\(formatHostPort(node.host, node.port))"
    }

    // MARK: - HTTP / HTTPS Proxy (http:// & https://)

    private static func parseHTTP(_ uri: String, isHTTPS: Bool, groupName: String) throws -> ProxyNode {
        guard let components = URLComponents(string: uri),
              let host = components.host, !host.isEmpty else {
            throw ProxyURIError.missingHostOrPort
        }
        let port = components.port ?? (isHTTPS ? 443 : 8080)
        let name = components.fragment.flatMap { $0.isEmpty ? nil : $0 } ?? "\(host):\(port)"
        return ProxyNode(
            name: name,
            protocolType: .http,
            host: host,
            port: port,
            username: components.user ?? "",
            password: components.password ?? "",
            tls: isHTTPS,
            groupName: groupName
        )
    }

    private static func serializeHTTP(_ node: ProxyNode) -> String {
        var components = URLComponents()
        components.scheme = node.tls ? "https" : "http"
        if !node.username.isEmpty {
            components.user = node.username
            if !node.password.isEmpty {
                components.password = node.password
            }
        }
        components.host = node.host
        components.port = node.port
        components.fragment = node.name.isEmpty ? nil : node.name
        return components.string ?? "\(node.tls ? "https" : "http")://\(formatHostPort(node.host, node.port))"
    }

    // MARK: - Internal Helpers

    private static func splitFragment(_ input: String) -> (String, String?) {
        guard let hashIndex = input.firstIndex(of: "#") else {
            return (input, nil)
        }
        let main = String(input[..<hashIndex])
        let frag = String(input[input.index(after: hashIndex)...])
        return (main, frag)
    }

    private static func splitQuery(_ input: String) -> (String, String?) {
        guard let qIndex = input.firstIndex(of: "?") else {
            return (input, nil)
        }
        let main = String(input[..<qIndex])
        let query = String(input[input.index(after: qIndex)...])
        return (main, query)
    }

    private static func parseQueryItems(_ query: String?) -> [String: String] {
        guard let query, !query.isEmpty else { return [:] }
        var result: [String: String] = [:]
        for pair in query.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1)
            let key = String(kv[0]).removingPercentEncoding ?? String(kv[0])
            let val = kv.count > 1 ? (String(kv[1]).removingPercentEncoding ?? String(kv[1])) : ""
            result[key] = val
        }
        return result
    }

    private static func queryMap(_ items: [URLQueryItem]?) -> [String: String] {
        var result: [String: String] = [:]
        for item in items ?? [] {
            if let value = item.value {
                result[item.name] = value
            }
        }
        return result
    }

    private static func parseHostPort(_ raw: String) throws -> (String, Int) {
        let cleaned = raw.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        // Handle IPv6 [::1]:8388
        if cleaned.hasPrefix("["), let closeBracket = cleaned.firstIndex(of: "]") {
            let host = String(cleaned[cleaned.index(after: cleaned.startIndex)..<closeBracket])
            let remainder = cleaned[cleaned.index(after: closeBracket)...]
            guard remainder.hasPrefix(":"), let port = Int(remainder.dropFirst()), (1...65535).contains(port) else {
                throw ProxyURIError.missingHostOrPort
            }
            return (host, port)
        }
        guard let lastColon = cleaned.lastIndex(of: ":") else {
            throw ProxyURIError.missingHostOrPort
        }
        let host = String(cleaned[..<lastColon])
        let portString = String(cleaned[cleaned.index(after: lastColon)...])
        guard !host.isEmpty, let port = Int(portString), (1...65535).contains(port) else {
            throw ProxyURIError.missingHostOrPort
        }
        return (host, port)
    }

    private static func formatHostPort(_ host: String, _ port: Int) -> String {
        if host.contains(":") && !host.hasPrefix("[") {
            return "[\(host)]:\(port)"
        }
        return "\(host):\(port)"
    }

    private static func encodeFragment(_ text: String) -> String? {
        text.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed)
    }
}
