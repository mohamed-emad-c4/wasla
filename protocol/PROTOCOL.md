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

# Feature F2: files

Files never travel on the control connection (the one that sent `hello`). Each transfer uses its own
**data connection**: same port, same mutual TLS and pinning. The phone always opens it. The Mac accepts a
data connection only from the paired fingerprint; anything else is closed. A data connection does not
replace the control connection. At most 4 data connections at once; each side sends one file at a time.

## Ids, sizes, names
- `id`: lowercase UUID chosen by the sender; it stays the same across retries of the same file.
- `size`: bytes, integer 0..2^50. `sha256`: 64 lowercase hex chars of the whole file.
- `name`: the receiver MUST sanitize it: take the part after the last `/` or `\`; remove control characters
  and `:`; strip leading dots and surrounding spaces; cut to 200 UTF-8 bytes keeping the extension;
  empty becomes `file`. An existing file is never overwritten: add ` (1)`, ` (2)` ... before the extension.

## Raw bytes
After the reply that starts a transfer, exactly `size - offset` raw bytes follow on that connection, with no
framing. Framed messages resume after them. Either side drops a data connection idle for 30 s.

## Phone to Mac
1. Data connection, first message phone -> Mac: `file_offer {id, name, size, sha256}`.
2. Mac -> phone: `file_accept {id, offset}` (offset = bytes already held for this id) or
   `file_error {id, reason}`.
3. Phone sends the raw bytes from `offset`.
4. Mac verifies size and SHA-256, moves the file into Downloads, replies `file_done {id, name}`
   (final name) or `file_error {id, reason}`. The connection closes.

## Mac to phone
1. Mac -> phone on the CONTROL connection: `file_offer {id, name, size, sha256}`.
2. Phone opens a data connection, first message: `file_get {id, offset}`.
3. Mac -> phone: `file_data {id, offset}` then the raw bytes, or `file_error {id, reason}`.
4. Phone verifies size and SHA-256, saves into Downloads, sends `file_done {id, name}` or
   `file_error {id, reason}` on the data connection. The connection closes.

## Failure, resume, cancel
- `reason`: `cancelled` | `no_space` | `hash_mismatch` | `not_found` | `changed` | `io` | `busy`.
- A broken connection is not a failure: the receiver keeps the partial bytes, keyed by (id, size, sha256);
  the sender retries while connected (phone: opens again; Mac: re-sends `file_offer` after the next
  `welcome`). On `hash_mismatch` the receiver deletes the partial and the transfer fails.
- A receiver never exposes a partial or unverified file in Downloads. Partials older than 7 days are deleted.
- Cancel: `file_cancel {id}` on the control connection, either direction; both drop the data connection and
  delete the partial.
- If the phone already completed an id and gets the offer again (lost `file_done`), it opens a data
  connection and sends `file_done` as the first message instead of `file_get`. If the Mac gets a
  `file_offer` for an id it already saved, it replies `file_done` immediately.
- Unpairing cancels all transfers and deletes partials and queued files.

# Feature F4: notifications

All messages travel on the control connection, after `welcome`. All types start with `notif_`.

| type | direction | fields |
| --- | --- | --- |
| `notif_post` | phone → Mac | `key`, `pkg`, `app`, `title`, `text` (strings), `time` (ms since epoch), `canReply` (bool), `quiet` (bool) |
| `notif_icon` | phone → Mac | `pkg`, `icon` (base64 PNG of the app's icon, at most 48000 characters) |
| `notif_removed` | phone → Mac | `key` |
| `notif_sync` | phone → Mac, once after `welcome` | `keys` (array): everything still showing on the phone |
| `notif_dismiss` | Mac → phone | `key` |
| `notif_reply` | Mac → phone | `key`, `id` (lowercase UUID), `text` |
| `notif_reply_result` | phone → Mac | `key`, `id`, `ok` (bool) |

- `key` is the phone's opaque notification id. A `notif_post` with a known key replaces that notification.
- `notif_icon` comes before the first `notif_post` of that `pkg`, and again after each `notif_sync`.
  The Mac keeps icons in memory only; without one the notification is shown without a picture.
- `quiet: true` means show without banner or sound: replays after reconnect, the user's own messages, and
  "alert once" updates.
- Limits (UTF-16 units, cut by the sender): `app` and `title` 200, `text` and reply `text` 4000, `key` 512.
  `notif_sync.keys` holds at most the 50 newest; the phone replays only those.
- After `welcome` the phone sends `notif_sync`, then a quiet `notif_post` for each key in it. The Mac
  removes any notification whose key is not listed.
- The phone does not send: its own notifications, ongoing or foreground-service ones, group summaries,
  local-only ones, media playback, empty ones, and apps the user turned off.
- Nothing is queued on the phone while disconnected; the replay covers it. A dismiss made on the Mac while
  disconnected is sent after the next `notif_sync` if that key is still listed.
- Notification content is never written to disk by either side. Unpairing removes it from the Mac.

# Feature F6: browsing the phone's files

The Mac browses the phone's shared internal storage. Requests travel on the control connection, after
`welcome`, so only the paired Mac (pinned by the phone) and the paired phone (checked by the Mac) take part.

## Paths
A path is relative to the root of shared internal storage, `/`-separated; `""` is the root. The phone MUST
reject a path that starts or ends with `/`, has an empty, `.` or `..` component, or contains NUL. It then
resolves symbolic links and MUST reject a result outside the resolved root. Listings omit symbolic links and
Wasla's own temporary files (names starting with `.wasla-`). Other hidden files are omitted too.
At most 4096 UTF-8 bytes per path.

## Gate
Every request (and every upload into a folder) requires the "File browsing" switch on and Android's
"All files access". Otherwise the phone answers `disabled` or `not_allowed`. Turning the switch off cancels
the queued and active transfers that came from browsing.

## Messages
| type | direction | fields |
| --- | --- | --- |
| `fs_list` | Mac → phone | `req` (lowercase UUID), `path` |
| `fs_entries` | phone → Mac | `req`, `entries`: array of `{name, dir (bool), size, time (ms)}`, `more` (bool), `truncated` (bool) |
| `fs_get` | Mac → phone | `req`, `paths`: non-empty array of files and folders |
| `fs_queued` | phone → Mac | `req`, `count` (files that will be offered) |
| `fs_error` | phone → Mac | `req`, `reason` |

- `reason`: `not_allowed` | `disabled` | `not_found` | `invalid_path` | `too_many` | `io`.
- A listing is split over several `fs_entries` frames, each within the 64 KiB frame limit; all but the last
  have `more: true`. At most 5000 entries; beyond that `truncated: true`.
- An `fs_get` frame also obeys the 64 KiB limit; the Mac splits a large selection into several requests.
- `fs_get`: the phone expands folders recursively (skipping what listings omit), answers `fs_queued`, then
  sends each file with the F2 phone-to-Mac transfer. More than 1000 files in one request: `too_many`, nothing
  is sent. Empty folders are not created. The original files are never modified or deleted.

## Finder volume (read and change)
Same gate as browsing. File bytes never use the control connection: the phone opens a data connection for
each read or write. The Mac accepts one only for a request it is waiting on, from the paired fingerprint.

| type | direction | fields |
| --- | --- | --- |
| `fs_read` | Mac → phone | `req`, `path`, `offset`, `length` |
| `fs_data` | phone → Mac, first message on a data connection | `req`, `length`; then exactly `length` raw bytes. The Mac closes |
| `fs_write` | Mac → phone | `req`, `path`, `size` |
| `fs_take` | phone → Mac, first message on a data connection | `req`; the Mac then sends `size` raw bytes and the phone answers `fs_ok` or `fs_error` on that connection |
| `fs_mkdir`, `fs_delete` | Mac → phone | `req`, `path` |
| `fs_move` | Mac → phone | `req`, `path`, `to` |
| `fs_ok` | phone → Mac | `req` |

- `fs_error` reasons here also include `exists` and `no_space`.
- Nothing with content is destroyed: a deleted file, and a file that is written or renamed over, moves to
  `Wasla Trash` in shared storage, keeping its folders. Deleting inside `Wasla Trash` is permanent.
- `fs_write` writes beside the target and renames at the end, so a broken copy leaves the old file.

## Folders in `file_offer`
`file_offer` has an optional `dir` string.
- Phone to Mac: the folder of the file relative to the parent of the selected folder (`""` for a selected
  file). The Mac sanitizes every component with the file name rules, rejects `.` and `..`, creates the
  folders under Downloads and never leaves Downloads.
- Mac to phone: the target folder, a path as above. The file is saved there (never overwriting) instead of
  Downloads. If the phone cannot use `dir` (gate closed, bad path, folder gone), it opens a data
  connection and sends `file_error {id, reason}` as the first message instead of `file_get`; `reason` is
  `not_found` or `io`. The Mac marks that transfer failed.

# Later features

All on the control connection, after `welcome`. A receiver ignores a type it does not know. Every frame obeys the
64 KiB limit. Text limits are cut or refused by the sender.

| type | direction | fields |
| --- | --- | --- |
| `clip_set` | either | `text` (1..16000 UTF-16 units and the frame must fit); receiver puts it on its clipboard |
| `status` | phone → Mac, after `welcome` and on change | `battery` (0..100), `charging` (bool) |
| `ring_start`, `ring_stop` | Mac → phone | none. The phone stops by itself after 60 s |
| `ring_state` | phone → Mac | `ringing` (bool) |
| `link_open` | either | `url` (http or https only, at most 8000 chars) |
| `media_state` | phone → Mac, after `welcome` and on change | `available`, `playing` (bool), `title`, `artist`, `app` (strings, 200) |
| `media_cmd` | Mac → phone | `action`: `play_pause` \| `next` \| `previous` \| `volume_up` \| `volume_down` |
| `app_icons` | Mac → phone | `pkgs`: 1..20 package names whose icon the Mac wants (the "Phone apps" page) |
| `app_icon` | phone → Mac | `pkg`, `icon` (base64 PNG, at most 48000 characters, empty if the app has none). One for every name asked; the Mac asks for the next batch after the last one, and keeps the icons on disk |
| `photos_list` | Mac → phone | `req`, `limit` (1..60); for a later page also `before` (ms) and `beforeId`: the `time` and `id` of the last item received |
| `photos` | phone → Mac | `req`, `items`: `{id, path, size, time}`, newest first (by `time`, then `id`); `more` (bool): older photos exist. Or `reason`: `not_allowed` \| `disabled` \| `io` |
| `photo_thumb` | Mac → phone | `req`, `id` |
| `photo_thumbnail` | phone → Mac | `req`, `id`, `data` (base64 JPEG, at most 48000 chars, may be empty) |
| `remote` | phone → Mac | `action`: `volume_up` \| `volume_down` \| `mute` \| `next` \| `previous` \| `play_pause` |
| `call_state` | phone → Mac | `ringing`, `active` (bool), `caller` (string, 200) |
| `call_cmd` | Mac → phone | `action`: `reject` \| `silence` |
| `call_result` | phone → Mac | `action`, `ok` (bool) |

| `sms_threads` | Mac → phone | `req`, optional `before` (ms) for older ones |
| `sms_thread_list` | phone → Mac | `req`, `items`: `{thread, address, name, snippet, time, unread}` newest first, `more`. Or `reason`: `not_allowed` \| `io` |
| `sms_list` | Mac → phone | `req`, `thread`, optional `before` (ms) |
| `sms_messages` | phone → Mac | `req`, `items`: `{id, body, time, out}` newest first, `more`. Or `reason` |
| `sms_send` | Mac → phone | `req`, `to` (phone number), `text` (1..1600) |
| `sms_result` | phone → Mac | `req`, `ok`; when not ok, `reason`: `not_allowed` \| `no_service` \| `invalid` \| `failed` |
| `sms_changed` | phone → Mac | none: a message arrived or was sent |
| `otp` | phone → Mac | `code` (4..8 ASCII digits), `from` (contact, sender or app name, at most 100) |

`otp` is sent for a verification code found in a new SMS (at most 5 minutes old) or in a notification whose
text Android did not hide. Neither side logs it. The Mac may receive the same code from both sources.

A gallery download is a normal `fs_get` with the item's `path`, under the same "File browsing" gate. Automatic
photo transfer and scans are normal F2 phone-to-Mac transfers (`dir` = `Wasla Photos` for automatic photos).

# Features F33–F40

All on the control connection, after `welcome`. An older peer ignores what it does not know, so the Mac gives up
on a request after 15–30 s and says the phone app may need updating.

## Call log and contacts (F33, F34)
| type | direction | fields |
| --- | --- | --- |
| `calls_list` | Mac → phone | `req`, optional `before` (ms) for older ones |
| `calls` | phone → Mac | `req`, `items`: `{id, number, name, type, time (ms), duration (s)}` newest first, `more`. Or `reason`: `not_allowed` \| `io`. `type`: `incoming` \| `outgoing` \| `missed` \| `rejected` \| `blocked` \| `other` |
| `contacts_search` | Mac → phone | `req`, `query` (0..100; empty lists favourites first) |
| `contacts` | phone → Mac | `req`, `items`: `{id, name, numbers: [{number, label}]}` (at most 60), `more`. Or `reason` |
| `call_dial` | Mac → phone | `req`, `number`. Digits and `+` only: `*` and `#` codes are refused |
| `call_dialed` | phone → Mac | `req`, `ok`; when not ok, `reason`: `not_allowed` \| `invalid` \| `failed` |

The call runs on the phone. No call audio reaches the Mac.

## Scheduled messages (F35)
The phone owns the list, keeps it on disk and does the sending.

| type | direction | fields |
| --- | --- | --- |
| `sched_add` | Mac → phone | `req`, `id` (lowercase UUID), `to`, `name`, `text` (1..1600), `at` (ms). The same `id` twice is one message |
| `sched_cancel` | Mac → phone | `id`: cancels a waiting message or removes a finished one; ignored while `sending` |
| `sched_send_now` | Mac → phone | `id` of a `missed` message, on the user's press only |
| `sched_list` | Mac → phone | `req` |
| `sched_state` | phone → Mac | The list, after `welcome`, on request and on change: `items`: `{id, to, name, text, at, state, reason?}`, `more` (bool, further frames follow). Or the answer to `sched_add`: `req` and, when refused, `error`: `not_allowed` \| `invalid` \| `bad_time` \| `too_many` \| `failed`, without `items` |

- `state`: `pending` → `sending` → `sent` \| `failed`; or `pending` → `missed` when its time passed more than
  10 minutes ago (phone off, not yet unlocked after a restart). A missed message is never sent without a press.
- `sending` is written to disk before the radio gets the message, so it can never be sent twice. No answer in
  5 minutes: `failed`, `reason` `unconfirmed`, and nothing is retried.

## Saving an edited file (F40)
The Mac reads the file with `fs_read` and remembers the SHA-256 of what it got (`base`).

| type | direction | fields |
| --- | --- | --- |
| `fs_replace` | Mac → phone | `req`, `path`, `size`, `sha256` (of the new content), `base` |
| `fs_take` | phone → Mac, first message on a data connection | `req`; the Mac sends `size` bytes |
| `fs_ok` | phone → Mac, on the same connection | `req`, `path` (where it was saved), `conflict` (bool). Or `fs_error` |

The phone writes to a hidden `.wasla-put-` file, checks size and hash, and only then decides:
the target already has `sha256` (a lost answer) → done; it still has `base` → a copy of the old file goes to
`Wasla Trash` and the new one is renamed over it; otherwise both are kept, the Mac's as
`name (edited on Mac).ext`, with `conflict: true`. Same gate as browsing.

## Photos in other sizes (F39)
`fs_get` may carry `photo`: `jpeg` \| `small` (2048 px). Image files in the request are then converted on the
phone and sent as `name.jpg`; other files, and photos that cannot be converted, go as they are.

## Resume (F37)
No new messages. The Mac keeps its outgoing queue on disk, so a restart does not lose it, and a data connection
asking again for a file replaces the earlier one for that file at once instead of waiting for it to time out.
