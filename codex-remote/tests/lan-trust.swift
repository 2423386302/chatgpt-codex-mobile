import Foundation
import Security
import CryptoKit

@main
struct LANTrustSmoke {
    static func main() throws {
        let bytes = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
        let leaf = SecCertificateCreateWithData(nil, bytes as CFData)!
        let pin = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()

        func accepts(_ host: String, _ fingerprint: String?, at date: Date = Date(), port: Int = 8787) -> Bool {
            let origin = GatewayOrigin(rootInput: "https://\(host):8787", certificatePin: fingerprint)!
            var result: SecTrust?
            let policy = SecPolicyCreateSSL(true, host as CFString)
            precondition(SecTrustCreateWithCertificates(leaf, policy, &result) == errSecSuccess)
            guard let trust = result else { fatalError("No test trust object") }
            precondition(SecTrustSetVerifyDate(trust, date as CFDate) == errSecSuccess)
            return LANTrust.accepts(trust, host: host, port: port, origin: origin)
        }

        let ip = "192.168.1.42"
        precondition(accepts(ip, pin), "valid QR-pinned LAN leaf rejected")
        precondition(!accepts(ip, nil), "legacy path granted custom trust")
        precondition(!accepts(ip, String(repeating: "0", count: 64)), "fingerprint mismatch accepted")
        precondition(!accepts(ip, pin, port: 8788), "port mismatch accepted")
        precondition(!accepts("192.168.1.43", pin), "IP SAN mismatch accepted")
        precondition(!accepts(ip, pin, at: Date(timeIntervalSinceNow: 172800)), "expired leaf accepted")
        precondition(!accepts(ip, pin, at: Date(timeIntervalSinceNow: -172800)), "future leaf accepted")
        print("PASS: 7 checks against native LAN TLS trust and an ephemeral self-signed certificate.")
    }
}
