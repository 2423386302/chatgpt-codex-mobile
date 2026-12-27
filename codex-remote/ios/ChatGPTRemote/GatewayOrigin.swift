// Adapted from saya-ch/dsh-mobile GatewayOrigin.swift (Apache-2.0).
// Changed for iOS 16 / Swift 5 and this independent Codex Remote client.
// Retains the strict HTTPS, authority canonicalization and exact-Origin design.
import Darwin
import Foundation

struct GatewayOrigin: Equatable {
    let rootURL: URL
    let canonical: String
    private let host: String
    private let port: Int

    let certificatePin: String?

    init?(rootInput: String, certificatePin: String? = nil) {
        guard let parsed = Self.parse(rootInput), parsed.suffix.isEmpty || parsed.suffix == "/",
              let url = URL(string: "https://\(parsed.host)\(parsed.port == 443 ? "" : ":\(parsed.port)")/") else { return nil }
        if let pin = certificatePin {
            guard Self.isPrivateIPv4(parsed.host), pin.utf8.count == 64,
                  pin.utf8.allSatisfy({ Self.isDigit($0) || (97...102).contains($0) }) else { return nil }
        }
        self.certificatePin = certificatePin
        host = parsed.host; port = parsed.port; rootURL = url
        canonical = url.absoluteString
    }

    // Only numeric RFC 1918 addresses can opt in to a QR-provisioned local
    // certificate. No DNS lookup, address shorthand or alternate IP spelling.
    private static func isPrivateIPv4(_ host: String) -> Bool {
        let octets = host.split(separator: ".", omittingEmptySubsequences: false)
        guard octets.count == 4, octets.allSatisfy({ UInt8($0).map(String.init) == String($0) }),
              let second = UInt8(octets[1]) else { return false }
        return octets[0] == "10" || (octets[0] == "172" && (16...31).contains(second))
            || (octets[0] == "192" && second == 168)
    }

    func matchesTLS(host: String, port: Int) -> Bool {
        self.host == host && self.port == port
    }

    func admits(_ url: URL) -> Bool {
        guard url.baseURL == nil, let parsed = Self.parse(url.absoluteString) else { return false }
        return host == parsed.host && port == parsed.port
    }

    private static func parse(_ input: String) -> (host: String, port: Int, suffix: String)? {
        guard input.prefix(8).lowercased() == "https://", !input.contains(where: { $0.isWhitespace || $0.isNewline }) else { return nil }
        let remainder = input.dropFirst(8)
        let end = remainder.firstIndex { "/?#".contains($0) } ?? remainder.endIndex
        let authority = remainder[..<end]
        let rawPort: Substring
        let host: String
        if authority.first == "[" {
            guard let bracket = authority.firstIndex(of: "]") else { return nil }
            let rawHost = String(authority[authority.index(after: authority.startIndex)..<bracket])
            guard rawHost.utf8.allSatisfy({ isHex($0) || $0 == 58 || $0 == 46 }), !rawHost.isEmpty else { return nil }
            var addr = in6_addr()
            guard inet_pton(AF_INET6, rawHost, &addr) == 1 else { return nil }
            var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
            guard inet_ntop(AF_INET6, &addr, &buffer, socklen_t(buffer.count)) != nil else { return nil }
            host = "[" + String(cString: buffer) + "]"
            rawPort = authority[authority.index(after: bracket)...]
        } else {
            let colon = authority.firstIndex(of: ":") ?? authority.endIndex
            let rawHost = authority[..<colon]
            rawPort = authority[colon...]
            guard !rawHost.isEmpty, rawHost.utf8.count <= 253,
                  rawHost.utf8.allSatisfy({ isAlphaNumeric($0) || $0 == 45 || $0 == 46 }) else { return nil }
            let normalized = rawHost.lowercased()
            let labels = normalized.split(separator: ".", omittingEmptySubsequences: false)
            guard let last = labels.last, labels.allSatisfy({ part in
                guard let first = part.utf8.first, let final = part.utf8.last else { return false }
                return part.utf8.count <= 63 && isAlphaNumeric(first) && isAlphaNumeric(final)
            }) else { return nil }
            if last.utf8.allSatisfy(isDigit) || (last.hasPrefix("0x") && last.dropFirst(2).utf8.allSatisfy(isHex)) {
                guard labels.count == 4, labels.allSatisfy({ $0.utf8.allSatisfy(isDigit) && UInt8($0).map(String.init) == String($0) }) else { return nil }
            }
            host = normalized
        }
        var port = 443
        if !rawPort.isEmpty {
            let digits = rawPort.dropFirst()
            guard rawPort.first == ":", !digits.isEmpty, digits.utf8.allSatisfy(isDigit),
                  let value = Int(digits), (1...65535).contains(value) else { return nil }
            port = value
        }
        return (host, port, String(remainder[end...]))
    }

    private static func isDigit(_ b: UInt8) -> Bool { (48...57).contains(b) }
    private static func isHex(_ b: UInt8) -> Bool { isDigit(b) || (65...70).contains(b) || (97...102).contains(b) }
    private static func isAlphaNumeric(_ b: UInt8) -> Bool { isDigit(b) || (65...90).contains(b) || (97...122).contains(b) }
}

struct PairingLink {
    let origin: GatewayOrigin
    let code: String

    init?(_ input: String) {
        guard input.utf8.count <= 1024 else { return nil }
        let parts = input.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "#pair=")
        guard parts.count == 2 else { return nil }
        let fields = parts[1].components(separatedBy: "&pin=")
        guard fields.count <= 2, fields[0].utf8.count == 19,
              fields[0].range(of: #"^[0-9A-F]{4}(-[0-9A-F]{4}){3}$"#, options: .regularExpression) != nil,
              let origin = GatewayOrigin(rootInput: parts[0], certificatePin: fields.count == 2 ? fields[1] : nil) else { return nil }
        self.origin = origin
        self.code = fields[0]
    }
}
