import Foundation

// Compile this file with the real GatewayOrigin.swift and Models.swift. These
// checks execute model behavior; they do not claim SwiftUI or device coverage.
@main
struct IOSModelSmoke {
    private static var checks = 0

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        checks += 1
        guard condition() else { fatalError("Model check failed: \(message)") }
    }

    private static func decode(_ json: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
    }

    static func main() throws {
        guard let origin = GatewayOrigin(rootInput: "https://MY-COMPUTER.example:443/") else {
            fatalError("A valid HTTPS origin was rejected")
        }
        expect(origin.canonical == "https://my-computer.example/", "canonical DNS case/default port")
        expect(origin.admits(URL(string: "https://my-computer.example/v1/events?after=12")!), "same-origin request paths and queries")
        expect(origin.admits(URL(string: "https://MY-COMPUTER.example:443/v1/threads")!), "equivalent explicit default port")
        expect(!origin.admits(URL(string: "https://my-computer.example:444/v1/threads")!), "different port")
        expect(!origin.admits(URL(string: "https://other.example/v1/threads")!), "different hostname")
        expect(!origin.admits(URL(string: "http://my-computer.example/v1/threads")!), "HTTP downgrade")
        expect(!origin.admits(URL(string: "https://someone@my-computer.example/v1/threads")!), "redirect credentials")

        for input in [
            "http://my-computer.example", "https://user:password@my-computer.example",
            "https://my-computer.example/v1", "https://my-computer.example?code=1234",
            "https://my-computer.example/#fragment", "https://my-computer.example:0",
            "https://my-computer.example:65536", "https://my-computer.example:abc",
            " https://my-computer.example", "https://my-computer.example\n",
            "https://my-computer..example", "https://my-computer.example.",
            "https://127.1", "https://0127.0.0.1", "https://256.1.1.1",
            "https://[::1%25en0]", "https://my-computer.example\\@other.example"
        ] {
            expect(GatewayOrigin(rootInput: input) == nil, "reject malformed/non-root origin: \(input.debugDescription)")
        }

        guard let ipv4 = GatewayOrigin(rootInput: "https://192.168.1.42:8787"),
              let ipv6 = GatewayOrigin(rootInput: "https://[0:0:0:0:0:0:0:1]:8787/") else {
            fatalError("Valid IPv4/IPv6 origins were rejected")
        }
        expect(ipv4.canonical == "https://192.168.1.42:8787/", "IPv4 canonical origin")
        expect(ipv4.admits(URL(string: "https://192.168.1.42:8787/v1/pair")!), "IPv4 same origin")
        expect(!ipv4.admits(URL(string: "https://192.168.1.43:8787/v1/pair")!), "IPv4 different host")
        expect(ipv6.canonical == "https://[::1]:8787/", "IPv6 canonicalization")
        expect(ipv6.admits(URL(string: "https://[::1]:8787/v1/pair")!), "equivalent IPv6 authority")

        let pin = String(repeating: "af", count: 32)
        let code = "0123-4567-89AB-CDEF"
        let link = ipv4.canonical + "#pair=" + code + "&pin=" + pin
        guard let scanned = PairingLink(link) else { fatalError("LAN pairing link rejected") }
        expect(scanned.origin.certificatePin == pin && scanned.code == code, "separate QR pin and secret")
        expect(scanned.origin.canonical == ipv4.canonical, "never store QR secrets in the origin")
        expect(scanned.origin.matchesTLS(host: "192.168.1.42", port: 8787), "challenge authority")
        expect(!scanned.origin.matchesTLS(host: "192.168.1.42", port: 443), "wrong challenge port")
        expect(!scanned.origin.matchesTLS(host: "192.168.1.43", port: 8787), "wrong challenge host")
        expect(PairingLink(origin.canonical + "#pair=" + code)?.origin == origin, "legacy QR system trust")
        expect(PairingLink(ipv4.canonical + "#pair=" + code)?.origin == ipv4, "no pin without QR pin field")
        for address in ["10.0.0.1", "172.16.1.10", "172.31.255.1", "192.168.1.1"] {
            expect(GatewayOrigin(rootInput: "https://" + address, certificatePin: pin) != nil, "RFC 1918: " + address)
        }
        for address in ["10.1.2.3.example", "10.1.2.3.4", "192.0.2.5", "192.169.1.2",
                        "172.15.1.2", "172.32.0.1", "127.0.0.1", "100.64.0.5", "169.254.1.2", "[::1]", "host.local"] {
            expect(GatewayOrigin(rootInput: "https://" + address, certificatePin: pin) == nil, "non-LAN pin: " + address)
        }
        for invalid in [link + "&pin=" + pin, link + "0", String(link.dropLast()), link + "&x=1",
                        link.replacingOccurrences(of: pin, with: pin.uppercased()),
                        link.replacingOccurrences(of: pin, with: ""),
                        link.replacingOccurrences(of: code, with: "XXXX"),
                        link.replacingOccurrences(of: "https:", with: "http:")] {
            expect(PairingLink(invalid) == nil, "reject malformed, duplicate, or insecure LAN pin link")
        }
        let profile = HostProfile(id: UUID(), origin: scanned.origin.canonical, name: "Home",
                                  deviceID: "phone", certificatePin: scanned.origin.certificatePin)
        let saved = try JSONEncoder().encode(profile)
        let restored = try JSONDecoder().decode(HostProfile.self, from: saved)
        expect(restored.gateway == scanned.origin, "reconnect with persisted pin")
        let previous = #"{"id":"A0000000-0000-4000-8000-000000000000","origin":"https://old.example/","name":"Work","deviceID":"phone"}"#
        let old = try JSONDecoder().decode(HostProfile.self, from: Data(previous.utf8))
        expect(old.certificatePin == nil && old.keychainAccount == "https://old.example/|phone", "legacy profiles still load")
        expect(profile.keychainAccount != profile.origin + "|phone", "LAN token bound to fingerprint")

        let payload = try decode(#"{"cursor":179824812345600,"events":[],"ok":true}"#)
        expect(payload["cursor"].int64 == 179_824_812_345_600, "event cursor retains integer precision")
        expect(payload["ok"].bool, "boolean is not confused with a number")
        expect(payload["ok"].int64 == nil, "boolean cannot be a cursor")
        expect(JSONValue.number(0).int64 == 0, "initial zero cursor")
        expect(JSONValue.number(-1).int64 == nil, "negative cursor is rejected")
        expect(JSONValue.number(.infinity).int64 == nil, "non-finite cursor is rejected")
        expect(JSONValue.number(Double(Int64.max)).int64 == nil, "out-of-range cursor is rejected")
        expect(JSONValue.number(1.5).int64 == nil, "fractional cursor is rejected rather than truncated")
        let roundTrip = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(payload))
        expect(roundTrip == payload, "public JSON payload round trip")

        let user = try decode(#"{"id":"user-1","type":"userMessage","content":[{"type":"text","text":"继续这个项目"},{"type":"localImage","path":"not-rendered.png"}]}"#)
        guard let userEntry = ChatEntry(user, turnID: "turn-1") else { fatalError("Public user message missing") }
        expect(userEntry.kind == .user, "user message role")
        expect(userEntry.text == "继续这个项目\n[图片附件]", "ordered text and attachment placeholder")
        expect(userEntry.turnID == "turn-1", "message turn ownership")

        let assistant = try decode(#"{"id":"assistant-1","type":"agentMessage","text":"已经完成。"}"#)
        expect(ChatEntry(assistant, turnID: "turn-1")?.text == "已经完成。", "assistant public text")
        expect(ChatEntry(assistant, turnID: "turn-1")?.kind == .assistant, "assistant role")
        for type in ["reasoning", "rawResponse", "unknownFutureItem"] {
            let item = JSONValue.object(["id": .string("hidden-1"), "type": .string(type), "text": .string("must not render")])
            expect(ChatEntry(item, turnID: "turn-1") == nil, "non-public/unknown item is not rendered: \(type)")
        }
        expect(ChatEntry(.object(["type": .string("agentMessage")]), turnID: "turn-1") == nil, "missing message ID")

        print("PASS: \(checks) checks against the actual iOS origin and model sources.")
        print("This executable does not exercise SwiftUI, Keychain, networking or a physical device.")
    }
}
