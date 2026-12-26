# Codex Remote host

Node.js 24 companion bridge for the iPhone client. No npm dependencies.

```powershell
node .\src\main.mjs
```

Install/sign in to Codex on the computer first. `CODEX_COMMAND` can point to `codex.exe` or the npm `codex.js` entrypoint if automatic discovery fails. Existing authentication remains in Codex; the bridge does not read or copy `auth.json` or account tokens.

## Connection

Default listener: `127.0.0.1:8787`. Set `PUBLIC_ORIGIN` to the **exact HTTPS origin** used by the phone, for example your own Tailscale HTTPS Serve address. Configure your reverse proxy to preserve that Host header and forward to the loopback listener. Do not expose port 8787 or trust unverified forwarded headers. Alternatively, supply `TLS_CERT` and `TLS_KEY` with your trusted certificate and set `BIND_HOST` to a reachable address. Remote plaintext listeners and origins are rejected; TLS certificate validation must remain enabled on the phone.

The console prints a random, single-use pairing code valid for 10 minutes. Enter the origin, code and device name in the phone. Restart the host to obtain a fresh code for another device. Paired-device tokens survive restart. The `.state/devices.json` file stores **token hashes**, not bearer tokens. On Windows its directory/file ACL is restricted to the current user and SYSTEM; on Unix directory/file modes are 0700/0600. Do not commit `.state` or TLS private keys.

| Environment | Purpose |
|---|---|
| `BIND_HOST` | Listener address, default `127.0.0.1` |
| `PORT` | Listener port, default `8787` |
| `PUBLIC_ORIGIN` | Exact externally visible origin; remote access requires HTTPS |
| `TLS_CERT`, `TLS_KEY` | Optional certificate and key file paths for direct HTTPS |
| `STATE_DIR` | Private device store, default `host/.state` |
| `CODEX_COMMAND` | Optional Codex executable or JS entrypoint |
| `CODEX_PROXY_SOCKET` | Optional explicitly configured existing app-server control socket |

## Important scope

By default the bridge starts a **separate Codex app-server** with the same local Codex profile. It can load persisted Codex conversations, but it is not a live screen mirror, does not control ordinary ChatGPT cloud conversations, and does not automatically join an already-running desktop app-server. Pause desktop work on a conversation before selecting **Resume / Take over** on the phone. Avoid concurrent desktop and mobile turns on the same conversation. Existing approval policy, sandbox and model settings are left unchanged.

`CODEX_PROXY_SOCKET` uses `codex app-server proxy --sock ...` only when the operator has supplied a working socket for the intended app-server. This mode is not automatically discovered or claimed to work with every desktop installation. The default socket was not available in the development environment.

Supported first-release features: paginated existing conversations and history, explicit resume, send text, interrupt, streamed public messages/tool events, one-time command/file approvals and request-user-input answers. Other server requests are rejected, never automatically approved. Rich MCP apps, attachments, screen control, APNs, and new-conversation creation are not implemented.

## API contract

- `GET /health` — minimal unauthenticated health, no local paths/account details.
- `POST /v1/pair` `{code,deviceName}` — `{token,deviceId,name}` (201).
- All other endpoints require `Authorization: Bearer <device token>`.
- `GET /v1/threads?cursor=...` — Codex `{data,nextCursor}`.
- `GET /v1/threads/{id}/history?cursor=...` — `{data:[Turn],nextCursor}`, newest first, 20 turns/page.
- `POST /v1/threads/{id}/resume` `{}` — `{thread,mode}`; history is fetched separately.
- `POST /v1/threads/{id}/turns` `{text}` — Codex turn result; requires prior explicit resume by this device.
- `POST /v1/threads/{id}/interrupt` `{turnId}` — interrupt result; requires explicit resume.
- `GET /v1/events?after=0` — `{events:[{seq,method,params}],cursor,requests:[{id,method,params}]}`. Save cursor as Int64, poll about once per second. `after=0` reads the retained buffer from its beginning. Requests are a current snapshot, not append-only events.
- `POST /v1/requests/{opaqueId}` — `{result:{decision:"accept"|"decline"|"cancel"}}` or `{result:{answers:{questionId:{answers:["answer"]}}}}`.
- `DELETE /v1/devices/self` — revoke this device and cancel its pending approvals.

Errors: `{error:{code,message}}`. HTTP 409 `EVENTS_EXPIRED` or `BRIDGE_RESTARTED` requires refreshing history and polling again with `after=0`. A `bridge/refreshRequired` event requires the same history refresh. HTTP 503 `CODEX_UNAVAILABLE` requires restarting the computer host and reconnecting. Do not blindly retry a timed-out send; read history first, as the underlying operation may already have started. Host restart clears pending approvals and thread ownership, so select resume again.

The bridge caps request bodies, text, rate, simultaneous RPC requests, queued events and pending approvals. Only recognized public notification types are forwarded; reasoning items and raw response events are omitted. A paired device remains a trusted operator with access to your Codex history and computer-side tools; these controls do not turn it into an untrusted-user sandbox. No request/answer/body logging is performed.

## Tests

```powershell
node --test test/*.test.mjs
```

The tests use synthetic conversations and an isolated mock app-server process, not real conversations or paid model calls. They cover pairing expiry/reuse, hash persistence/revocation, network/origin and request-size rejection, explicit takeover, one-time approvals, user-input routing, reasoning redaction, event gaps/restarts and real NDJSON subprocess transport.
