import Foundation

public struct SubscriptionParseResult: Equatable, Sendable {
    public let nodes: [ProxyNode]
    public let format: DetectedFormat

    public enum DetectedFormat: String, Equatable, Sendable {
        case uriList = "URI List"
        case base64 = "Base64 Subscription"
        case clashYAML = "Clash YAML"
        case shadowrocketConf = "Shadowrocket Conf"
    }

    public init(nodes: [ProxyNode], format: DetectedFormat) {
        self.nodes = nodes
        self.format = format
    }
}

public enum SubscriptionParser {
    public static func parse(
        _ rawContent: String,
        groupName: String = "Default",
        subscriptionId: UUID? = nil
    ) -> SubscriptionParseResult {
        let trimmed = rawContent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return SubscriptionParseResult(nodes: [], format: .uriList)
        }

        // 1. Check Shadowrocket .conf with [Proxy] section
        if trimmed.contains("[Proxy]") {
            let nodes = parseShadowrocketConfProxies(trimmed, groupName: groupName, subscriptionId: subscriptionId)
            if !nodes.isEmpty {
                return SubscriptionParseResult(nodes: nodes, format: .shadowrocketConf)
            }
        }

        // 2. Check Clash YAML with proxies: section
        if trimmed.contains("proxies:") {
            let nodes = parseClashYAML(trimmed, groupName: groupName, subscriptionId: subscriptionId)
            if !nodes.isEmpty {
                return SubscriptionParseResult(nodes: nodes, format: .clashYAML)
            }
        }

        // 3. Direct multi-line URI list
        let directNodes = parseURILines(trimmed, groupName: groupName, subscriptionId: subscriptionId)
        if !directNodes.isEmpty {
            return SubscriptionParseResult(nodes: directNodes, format: .uriList)
        }

        // 4. Base64-encoded URI list
        if let decoded = ProxyURIParser.decodeBase64String(trimmed) {
            let decodedNodes = parseURILines(decoded, groupName: groupName, subscriptionId: subscriptionId)
            if !decodedNodes.isEmpty {
                return SubscriptionParseResult(nodes: decodedNodes, format: .base64)
            }
        }

        return SubscriptionParseResult(nodes: [], format: .uriList)
    }

    private static func parseURILines(
        _ text: String,
        groupName: String,
        subscriptionId: UUID?
    ) -> [ProxyNode] {
        var nodes: [ProxyNode] = []
        for line in text.components(separatedBy: .newlines) {
            let cleaned = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty, cleaned.contains("://") else { continue }
            if var node = try? ProxyURIParser.parse(cleaned, groupName: groupName) {
                node.subscriptionId = subscriptionId
                nodes.append(node)
            }
        }
        return nodes
    }

    // MARK: - Shadowrocket .conf [Proxy] Parser

    private static func parseShadowrocketConfProxies(
        _ text: String,
        groupName: String,
        subscriptionId: UUID?
    ) -> [ProxyNode] {
        var inProxySection = false
        var nodes: [ProxyNode] = []

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("//") { continue }
            if line.hasPrefix("[") && line.hasSuffix("]") {
                inProxySection = line.lowercased() == "[proxy]"
                continue
            }
            guard inProxySection else { continue }
            guard let eqIndex = line.firstIndex(of: "=") else { continue }
            let name = String(line[..<eqIndex]).trimmingCharacters(in: .whitespaces)
            let rhs = String(line[line.index(after: eqIndex)...]).trimmingCharacters(in: .whitespaces)
            let parts = rhs.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count >= 3 else { continue }

            let typeRaw = parts[0].lowercased()
            let host = parts[1]
            guard let port = Int(parts[2]) else { continue }

            var kv: [String: String] = [:]
            var positional: [String] = []
            for item in parts.dropFirst(3) {
                if let idx = item.firstIndex(of: "=") {
                    let k = String(item[..<idx]).trimmingCharacters(in: .whitespaces).lowercased()
                    let v = String(item[item.index(after: idx)...]).trimmingCharacters(in: .whitespaces)
                    kv[k] = v
                } else {
                    positional.append(item)
                }
            }

            let proto: ProxyProtocol
            switch typeRaw {
            case "ss", "shadowsocks": proto = .ss
            case "vmess": proto = .vmess
            case "vless": proto = .vless
            case "trojan": proto = .trojan
            case "socks5", "socks5-tls": proto = .socks5
            case "http", "https": proto = .http
            default: continue
            }

            guard kv["reality"] == nil, kv["reality-public-key"] == nil else { continue }
            let fallback = proto == .vless ? "none" : (proto == .vmess ? "auto" : "")
            let method = kv["encrypt-method"] ?? kv["method"] ?? positional.first ?? fallback
            let password = kv["password"] ?? (positional.count > 1 ? positional[1] : "")
            let username = kv["username"] ?? ""
            let uuid = kv["uuid"] ?? (proto == .vmess || proto == .vless ? (kv["username"] ?? password) : "")
            let tls = typeRaw == "https" || typeRaw == "socks5-tls" || proto == .trojan || kv["tls"] == "true"
            let sni = kv["sni"] ?? ""
            let wsPath = kv["ws-path"] ?? ""
            let wsHost = kv["ws-host"] ?? ""
            let transport = kv["network"] ?? ((kv["ws"] == "true" || !wsPath.isEmpty) ? "ws" : "tcp")
            guard let network = TransportNetwork(rawValue: transport) else { continue }

            nodes.append(
                ProxyNode(
                    name: name,
                    protocolType: proto,
                    host: host,
                    port: port,
                    username: username,
                    password: password,
                    uuid: uuid,
                    method: method,
                    network: network,
                    tls: tls,
                    sni: sni,
                    wsPath: wsPath,
                    wsHost: wsHost,
                    flow: kv["flow"] ?? "",
                    obfs: kv["plugin"] ?? kv["obfs"] ?? "",
                    groupName: groupName,
                    subscriptionId: subscriptionId
                )
            )
        }
        return nodes
    }

    // MARK: - Lightweight Clash YAML Parser

    private static func parseClashYAML(
        _ text: String,
        groupName: String,
        subscriptionId: UUID?
    ) -> [ProxyNode] {
        var inProxies = false
        var rawEntries: [[String: String]] = []
        var current: [String: String]?

        for rawLine in text.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }

            // Top-level key (no leading spaces)
            if !rawLine.hasPrefix(" ") && !rawLine.hasPrefix("\t") && !rawLine.hasPrefix("-") {
                if let entry = current {
                    rawEntries.append(entry)
                    current = nil
                }
                inProxies = trimmed.hasPrefix("proxies:")
                continue
            }

            guard inProxies else { continue }

            if trimmed.hasPrefix("- {") && trimmed.hasSuffix("}") {
                // Inline YAML map: - {name: Tokyo, type: ss, server: 1.2.3.4, port: 8388, ...}
                if let entry = current {
                    rawEntries.append(entry)
                    current = nil
                }
                let inner = String(trimmed.dropFirst(3).dropLast(1))
                rawEntries.append(parseInlineYAMLMap(inner))
            } else if trimmed.hasPrefix("- ") {
                if let entry = current {
                    rawEntries.append(entry)
                }
                current = [:]
                let firstKV = String(trimmed.dropFirst(2))
                if let (k, v) = parseYAMLKeyValue(firstKV) {
                    current?[k] = v
                }
            } else if var entry = current {
                if let (k, v) = parseYAMLKeyValue(trimmed) {
                    entry[k] = v
                    current = entry
                }
            }
        }
        if let entry = current {
            rawEntries.append(entry)
        }

        return rawEntries.compactMap { map -> ProxyNode? in
            guard let typeRaw = map["type"]?.lowercased(),
                  let server = map["server"], !server.isEmpty,
                  let portStr = map["port"], let port = Int(portStr) else {
                return nil
            }

            let proto: ProxyProtocol
            switch typeRaw {
            case "ss": proto = .ss
            case "vmess": proto = .vmess
            case "vless": proto = .vless
            case "trojan": proto = .trojan
            case "socks5": proto = .socks5
            case "http": proto = .http
            default: return nil
            }

            let name = map["name"] ?? "\(server):\(port)"
            let tls = map["tls"]?.lowercased() == "true" || proto == .trojan
            guard map["reality-opts"] == nil, map["public-key"] == nil,
                  let net = TransportNetwork(rawValue: (map["network"] ?? "tcp").lowercased()) else { return nil }
            let ws = parseInlineYAMLMap((map["ws-opts"] ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "{}")))
            let headers = parseInlineYAMLMap((ws["headers"] ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "{}")))
            return ProxyNode(
                name: name,
                protocolType: proto,
                host: server,
                port: port,
                username: map["username"] ?? "",
                password: map["password"] ?? "",
                uuid: map["uuid"] ?? "",
                method: map["cipher"] ?? (proto == .vless ? "none" : "auto"),
                alterId: Int(map["alterId"] ?? "0") ?? 0,
                network: net,
                tls: tls,
                sni: map["servername"] ?? map["sni"] ?? "",
                wsPath: ws["path"] ?? map["path"] ?? "",
                wsHost: headers["Host"] ?? map["Host"] ?? map["host"] ?? "",
                allowInsecure: map["skip-cert-verify"]?.lowercased() == "true",
                flow: map["flow"] ?? "",
                obfs: map["plugin"] ?? "",
                groupName: groupName,
                subscriptionId: subscriptionId
            )
        }
    }

    private static func parseInlineYAMLMap(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        var token = ""
        var inQuotes = false
        var quoteChar: Character = "\""
        var depth = 0
        var parts: [String] = []

        for ch in text {
            if inQuotes {
                token.append(ch)
                if ch == quoteChar { inQuotes = false }
            } else {
                if ch == "\"" || ch == "'" {
                    inQuotes = true
                    quoteChar = ch
                    token.append(ch)
                } else if ch == "{" || ch == "[" {
                    depth += 1
                    token.append(ch)
                } else if ch == "}" || ch == "]" {
                    depth = max(0, depth - 1)
                    token.append(ch)
                } else if ch == "," && depth == 0 {
                    parts.append(token)
                    token = ""
                } else {
                    token.append(ch)
                }
            }
        }
        if !token.isEmpty { parts.append(token) }

        for part in parts {
            if let (k, v) = parseYAMLKeyValue(part) {
                result[k] = v
            }
        }
        return result
    }

    private static func parseYAMLKeyValue(_ line: String) -> (String, String)? {
        guard let colon = line.firstIndex(of: ":") else { return nil }
        let key = String(line[..<colon]).trimmingCharacters(in: .whitespacesAndNewlines)
        var value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespacesAndNewlines)
        if (value.hasPrefix("\"") && value.hasSuffix("\"")) || (value.hasPrefix("'") && value.hasSuffix("'")) {
            value = String(value.dropFirst().dropLast())
        }
        return (key, value)
    }
}

public protocol SubscriptionFetching: Sendable {
    func fetch(urlString: String, userAgent: String) async throws -> String
}

public struct URLSessionSubscriptionFetcher: SubscriptionFetching {
    public init() {}

    public func fetch(urlString: String, userAgent: String) async throws -> String {
        guard let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw ProxyURIError.invalidFormat("Invalid subscription URL")
        }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ProxyURIError.invalidFormat("HTTP \(http.statusCode)")
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw ProxyURIError.invalidFormat("Response is not UTF-8 text")
        }
        return text
    }
}
