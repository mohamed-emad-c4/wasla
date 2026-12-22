# Wasla protocol v1 (feature F1: pairing and connection)

The Mac is the TLS server. The phone is the TLS client.

## Transport
- TCP + TLS 1.3 only. Mutual TLS: both sides present a self-signed certificate.
- Certificates are not validated against a CA. Identity is the certificate fingerprint:
  lowercase hex SHA-256 of the DER bytes of the leaf certificate (64 chars).
- The phone MUST abort unless the server fingerprint equals the pinned one (from the QR / storage).
- The Mac accepts any client certificate at the TLS layer and decides at the `hello` message.
  A connection with no client certificate is refused.
- Default port 47821. If taken, the Mac picks a free one (it is advertised by Bonjour).

## Framing
Each message: 4-byte unsigned big-endian length N, then N bytes of UTF-8 JSON (one object).
1 <= N <= 65536. Anything else closes the connection. Every object has a string `type`.
Unknown `type` is ignored after the handshake. Unknown fields are ignored.

## Messages
| type | direction | fields |
| --- | --- | --- |
| `hello` | phone → Mac, first message | `v` (int, 1), `name` (string), `code` (string, only when pairing) |
| `welcome` | Mac → phone | `v`, `name`, `id` (Mac id) |
| `reject` | Mac → phone, then close | `reason`: `not_paired` \| `bad_code` \| `bad_version` |
| `ping` | either | none; peer answers `pong` |
| `pong` | either | none |
| `unpair` | either | none; receiver forgets the peer, then close |

## Handshake and keepalive
- The Mac closes a connection that sends no `hello` within 10 s.
- `hello` with a `code` that matches the active pairing code: the Mac stores this client fingerprint
  as THE paired phone (replacing any old one), invalidates the code, replies `welcome`.
- `hello` with a wrong or expired code: `reject bad_code`, unless the fingerprint is already paired
  (then `welcome`; the phone may retry after a lost `welcome`).
- `hello` without a code: `welcome` if the fingerprint is the paired one, else `reject not_paired`.
- After 5 wrong codes the active pairing code is invalidated.
- A new authenticated connection from the paired phone replaces the previous one.
- The phone sends `ping` every 10 s. Either side drops the connection after 25 s with nothing received.
- After a drop the phone reconnects forever with backoff 1, 2, 4, 8, 15 s (then every 15 s);
  a network change resets the backoff and retries immediately.
- On `reject not_paired` the phone stops retrying and shows that it must pair again.

## Pairing code and QR
The code is 16 random bytes, base64url without padding, single use, valid 5 minutes.
The QR contains this URI (all values percent-encoded as needed):

    wasla://pair?v=1&fp=<mac fingerprint>&h=<ipv4>[,<ipv4>...]&p=<port>&c=<code>&id=<mac id>&n=<mac name>

`id` is a random UUID created once by the Mac.

## Discovery
Bonjour/NSD service type `_wasla._tcp`, TXT record `id=<mac id>`, `v=1`.
The phone tries, in order: the address found by discovery (TXT id matches), then the last address that
worked, then the addresses from the QR. The fingerprint pin makes a wrong address harmless.
