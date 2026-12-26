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
