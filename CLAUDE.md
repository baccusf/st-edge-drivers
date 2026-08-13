# CLAUDE.md — design & architecture notes

Guidance for working on this repo. Real device credentials are never recorded here.

## What this is

A fully-local **SmartThings Edge driver** for the **Smartmi Air Circulator Fan**
(`ZLBPKQXHS02ZM`, Tuya product `ld6lwruyddlfx7a2`, category `fs`). The fan is a Tuya device
normally driven by the Smartmi (Smartmi Link) app. This driver talks to it directly over the
LAN — no cloud or bridge once configured.

## Protocol — Tuya v3.3

- **Fixed at v3.3** (AES-128-ECB, MD5, **no session negotiation** — unlike 3.4/3.5 which need
  HMAC-SHA256 session keys). The protocol is hardcoded in code; the profile also exposes a
  fixed `3.3` setting.
- Transport: persistent **TCP socket on port 6668** (`cosock` async).
- Frame: prefix `0x000055AA`, suffix `0x0000AA55`, **CRC32** checksum.
- `CONTROL` frames prepend a **15-byte version header** (`"3.3"` + 12 NUL bytes); `DP_QUERY`
  has no header. v3.3 payload = `AES-128-ECB(json)`.
- **`tinytuya` is the protocol authority.** Read its source (`XenonDevice`) — don't guess
  framing. Golden vectors (below) are the acceptance criteria.

## Datapoint (DP) map

Confirmed empirically via tinytuya DP monitoring. Source of truth in code: `src/dp_map.lua`.

| DP | Function | Type / values |
|----|----------|---------------|
| 1  | power | bool |
| 2  | mode | `nature` / `normal` / `temp` |
| 3  | speed (gear) | 1–4 |
| 107| speed % | 1–100 (linked to DP 3) |
| 4  | vertical oscillation | bool |
| 5  | horizontal oscillation | bool |
| 6  | vertical angle | `60` / `90` |
| 7  | horizontal angle | `60` / `90` / `120` |
| 13 | buzzer / sound | bool |
| 14 | child lock | bool |
| 22 | timer | `cancel` / `1h` … `8h` |
|  ? | battery | TBD (deferred) |

## Module structure

```
smartmi-air-circulator-fan/
├── config.yml              # packageKey, LAN permissions
├── profiles/…yml           # capabilities + preferences (ip, protocol=3.3, deviceId, localKey, polling)
├── capabilities/           # custom capability defs (namespace: platehouse25043.*)
├── src/
│   ├── init.lua            # Driver, lifecycle, command handlers, polling
│   ├── tuya33.lua          # v3.3 local client (connect/send/recv, response offset auto-detect)
│   ├── tuya/protocol.lua   # 0x55AA frame build/parse
│   ├── tuya/crypto.lua     # AES-128-ECB (wraps lockbox)
│   ├── tuya/crc32.lua      # pure-Lua CRC32
│   ├── dp_map.lua          # DP <-> capability conversions
│   └── lockbox/            # vendored lua-lockbox (pure Lua)
└── test/                   # offline pure-Lua tests + golden vectors
```

## Conventions & constraints

- **Pure Lua only.** SmartThings Edge sandbox has no C/FFI and **no native crypto** — hence
  the vendored [`lua-lockbox`](https://github.com/somesocks/lua-lockbox) under `src/lockbox/`.
  Vendor all third-party deps under `src/`.
- **One responsibility per file** (see structure above).
- **Custom capabilities** live under the developer namespace (`platehouse25043.*`). Keep the
  CLI-returned IDs consistent across profile + code + `capabilities/`.
- **Secrets:** the `localKey` is **never hardcoded or committed** — the user enters
  deviceId / localKey / IP in device **Settings** at runtime. There is no auto-discovery.

## Testing

- **Golden-vector TDD:** the Lua encoder/decoder must produce **byte-identical** frames to
  `tinytuya`. Vectors use a **dummy key + pinned timestamp/seqno** (deterministic,
  secret-free), so they are safe to commit.
- Run offline (no hub): `bash smartmi-air-circulator-fan/test/run.sh`.
- The generator `gen_golden.py` lives in the **external `tuya-tools/` helper** (kept outside
  this repo). The device id embedded in the vectors is a **placeholder** — to change it,
  update `DUMMY_ID` in `gen_golden.py`, regenerate, and re-run the tests (the id is encrypted
  into every frame, so vectors must be regenerated, not hand-edited).
- Integration: `smartthings edge:drivers:package` / `:install` / `:logcat` on a real hub.

## Error handling

- Connection loss → backoff reconnect; unreachable → mark offline (healthCheck).
- localKey mismatch / decrypt failure → log + offline. Re-pairing changes the key → prompt the
  user to re-enter it.
