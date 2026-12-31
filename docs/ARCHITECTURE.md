# Architecture

## Roles
One APK, two roles. The **host phone is the server**. Phones share a Wi-Fi network or the host's hotspot.

**Record solo** uses the same local session/capture lifecycle with one host
participant, but creates neither an HTTP server nor LAN discovery. The user
consents and explicitly starts recording. Solo sessions use `Solo` as their
stored room-code label for history; no invitation is shown. Single-track
transcription skips cross-track alignment and bleed suppression.

## Components
| Part | Approach |
|---|---|
| UI | Flutter |
| Mic | 16 kHz mono PCM16 stream (evaluate the `record` package) |
| Background | Microphone-type foreground service, started while the app is in the foreground |
| Server | `dart:io` HTTP + WebSocket on the host |
| Discovery | LAN UDP broadcast on port 43187 maps a typed room code to its host; QR is the fallback |
| QR | Contains host IP, port, room code, random join token |
| ASR | TinyASR Rust library via a local Android FFI bridge; English-capable model and Silero VAD bundled in the APK |
| Storage | Local database for metadata, files for audio |

Discovery may fail on hotspots or restricted networks. QR must work without it.
Discovery packets stay on the local link and are rate-limited per source address.

## Room states
`lobby -> recording -> uploading -> processing -> done`

## Messages (JSON over WebSocket)
- `join {code, name, deviceId, consentAt}` -> `joined {participantId, token, state}`
- `ping {t0}` -> `pong {t0, t1, t2}`
- `start`, `stop`, `leave`, `removed`
- `status {participantId, micOn, lastChunk, battery}`

Audio: `PUT /chunks/{participantId}/{seq}` with token, start offset and checksum. Idempotent. The host acknowledges; the guest retries until acknowledged.

The typed code alone must not silently admit anyone: the host sees each joiner and can remove them. Rate-limit wrong codes.

## Audio
- 30-second chunks (about 1 MB each; about 115 MB per phone per hour).
- Written to disk on the guest first, so a disconnect loses nothing.
- The host also records its own track.

## Alignment
1. Estimate clock offset from several pings; use the one with the lowest round trip.
2. Stamp each chunk with host-clock time of its first sample.
3. Refine with cross-correlation of overlapping speech, since mic start delay differs by phone. Recheck periodically for drift.

## Choosing the speaker (bleed removal)
1. Run voice activity detection on every track.
2. In short frames (~100 ms), compare loudness relative to each phone's noise floor and gain.
3. Assign the frame to the dominant phone. Allow two speakers only when both are clearly speaking.
4. Smooth, merge into utterances, then transcribe each utterance from its owner's track only.

## Privacy
Audio stays on the phones. Guests delete local audio after the host acknowledges all chunks. Deleting a session on the host removes audio and transcript.
