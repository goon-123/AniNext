# How AniNext talks to AniNext TV

Version 1. The phone's half is `Sources/AnimeCore/TVLink.swift` and `App/TVLine.swift`; the TV's half is
`app/src/main/java/com/aninext/tv/link/`. Change both together, and keep what an older half ignores harmless.

## Pairing

The TV shows a QR code with this link, which the phone's Camera opens in AniNext:

```
animecompanion://tv?v=1&id=<TV's own ID>&name=<name>&host=<IPv4>&port=<port>&secret=<16 letters>
```

- The secret is 10 random bytes in base32 (`A–Z`, `2–7`). It can be typed instead, as `XXXX-XXXX-XXXX-XXXX`.
- It never travels over the network. A TV has one; "Disconnect every device" makes a new one.
- AniNext asks before it connects, and only takes addresses of home networks: a website could hold a link like this.
- The TV is found again by its last address, then with Bonjour: `_aninexttv._tcp`, with `id` and `name` in the TXT
  record. Port 47833, or any free one.

## The line

One TCP connection, opened by the phone.

1. Each side sends `ANT1` and 32 random bytes, the phone first.
2. HKDF-SHA256 with the secret as key material, both random parts (the phone's first) as salt and `aninext-tv v1` as
   info gives 64 bytes: the first 32 are the key from phone to TV, the last 32 from TV to phone.
3. A message is a 4-byte length (big endian, 16 bytes to 256 KiB), then AES-256-GCM with its 16-byte tag at the end. The nonce
   is four zero bytes and an 8-byte counter, which starts at 0 for each direction.
4. Anything that doesn't open ends the connection. The TV's greeting comes first, so the phone sends nothing private to
   a TV that doesn't know the secret.

There is no forward secrecy: somebody who recorded the traffic and later gets the secret can read it.

## Messages

JSON with a `type`. Unknown types and fields are ignored. Times are in seconds.

From the TV:

| Type | Fields | |
|---|---|---|
| `hello` | `id`, `name`, `version`, `protocol`, `visible`, `results`, `now` | First, always. `visible`: AniNext TV is on screen. `now`: what is on, as in the message `now`, or null. |
| `accepted` | `id` | The player opens with this request. |
| `closed` | `id` | AniNext TV isn't on screen, and Android doesn't let it open itself. |
| `refused` | `id` | Not a request it can play. |
| `state` | `id`, `state`, `position`, `duration`, `error` | `loading`, `playing`, `paused`, `stopped`, `ended` or `error` (`source`, `format`, `player`). |
| `now` | `id`, `title`, `detail`, `chapters` (`title`, `start`), `state`, `position`, `duration`, `speed`, `audio` and `text` (`id`, `language`, `name`, `channels`, `selected`), `player` (`own`, `vlc`) | What is on. Again when its chapters or tracks are known, a moment after it starts, and when its speed or a track changes. Since 0.2.0; from `speed` on since 0.3.0. |
| `results` | `results` | Where videos stopped: `id`, `position`, `duration`, `played` (really played, not skipped), `age`, `revision`. |

From the phone:

| Type | Fields | |
|---|---|---|
| `hello` | `protocol` | First. The TV then counts as paired. |
| `play` | `id`, `url`, `title`, `detail`, `filename`, `position`, `headers`, `subtitles` (`url`, `language`, `selected`), `audio`, `understands` | `audio`: the language to hear when the video has it, such as `en`. `understands`: one the person needs no subtitles for, only signs and songs; the same as `audio` when it isn't there. Without them the TV goes on with the languages used last. |
| `control` | `action` (`pause`, `resume`, `seek`, `stop`, `speed`, `audio`, `text`, `player`), `position`, `speed`, `track`, `player` | From AniNext's remote. A chapter is a `seek` to its start. `audio` and `text` name a `track` by its ID; `text` without one turns subtitles off. |
| `collected` | `id`, `revision` | The TV can forget this result, unless it is newer by now. |

The TV keeps a result until the phone that played the video has it, for the last 50 videos. After the app is left it stays reachable
for up to 12 hours while results wait.

## Opening the app

Android doesn't let an app that isn't on screen open one, so AniNext uses what the Google TV app uses: Android TV Remote
service v2. It is a part of the TV and has a pairing of its own (six characters, shown by the TV). The messages are in
`Sources/AnimeCore/AndroidTVRemote.swift`, the connection in `App/TVRemote.swift`.

To open AniNext TV, AniNext sends the wake key and the link `aninexttv://open`. The link opens the app and nothing else: it carries no
video and no secret. The TV's certificate is kept from the pairing, and any other is turned away.

AniNext's remote uses the same service and pairing for its keys: a connection that stands while the remote is open, with
key presses (`RemoteKeyInject`), text for the field open on the TV (`RemoteImeBatchEdit`) and the volume the TV tells.
