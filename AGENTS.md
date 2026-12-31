# Conversation Capture — agent handoff

This is the root instruction file for new agents and sessions. Keep it current
when architecture, workflows, or project constraints change.

## What this project is

An Android-only Flutter/Dart app that records audio and produces an offline,
timestamped English transcript. TinyASR runs locally through a Rust FFI bridge.

Two modes are implemented:

- **Record solo:** one phone records a podcast or voice note. The user enters
  their name, consents, starts/stops, and requests transcription. No room server,
  LAN discovery, or Wi-Fi setup is needed. All speech has one speaker label;
  this is not multi-speaker diarization from one microphone.
- **Multi-phone room:** a host creates a room on local Wi-Fi/a hotspot. Guests
  join by QR or six-character code, consent, and wait for host approval/start.
  Each phone records its own track; the host receives chunks and transcribes
  them with provisional alignment and speaker attribution.

Both modes reuse local storage, transcript editing, Markdown sharing, history,
and session/audio deletion. No cloud service or account is involved.

## Read first

1. `docs/STATUS.md` — implementation and recorded validation results.
2. `docs/PRD.md` — original group-discussion product requirements.
3. `docs/ARCHITECTURE.md` — components, protocol, and solo-mode behavior.
4. `docs/TASKS.md` — ordered phases and human checkpoints.
5. `docs/TEST_CHECKLIST.md` — exact outstanding phone tests.
6. `README.md` — build prerequisites and user workflows.

Inspect `git status --short` and recent history before editing. Documentation
records past results; check actual tools, artifacts, and code before claiming
they are available in a new session. Unchecked tasks can have substantial code
already implemented: do not interpret every checkbox as a missing feature.

## Implementation and validation snapshot

Recorded at this handoff, following the TinyASR and solo-mode changes:

- 16 kHz mono PCM16 capture in durable 30-second chunks; Android microphone
  foreground-service lifecycle, mic-off armed state, and visible indicators.
- Room creation, QR/UDP discovery (port 43187), consent, approval, remove/leave,
  late joins, start/stop/status, and ping-based clock offsets.
- Authenticated, idempotent chunk upload with retry/resume and local persistence.
- Multi-track envelope alignment and loudness-based speaker suppression.
  Single-track transcription bypasses these cross-track heuristics.
- Local TinyASR transcription with timestamps, progress, and persisted
  per-chunk processing markers for retry/resume.
- Transcript display, text/name editing, sharing, history, and deletion.
- Phase 0 laptop experiment harness; it still needs representative recordings
  and a separately supplied local TinyASR runner.

**Verified previously:** `flutter analyze` passed; all **40 tests** passed;
native Rust cross-builds succeeded for four Android ABIs; the debug APK built
and was inspected for solo UI, TinyASR libraries, and model assets.

**Not verified:** real-phone recording, native loading/inference, transcript
quality, locked-screen reliability, hotspot behavior, recovery, or battery/heat.
No physical-device checkpoint is recorded as passed. No release APK has been
validated after the TinyASR switch. Do not call the app complete or release-ready.

## Remaining work and next steps

- Collect consented Phase 0 audio from three participant phones plus a center
  phone; compare word/speaker errors and tune alignment/bleed suppression.
- Test solo recording with Wi-Fi/mobile data off: consent/start gating, screen
  lock, stop/final chunk, transcription, editing/sharing, history, and deletion.
- Complete the 30-minute recording and three-phone hotspot checkpoints.
- Test guest disconnection/reconnection, upload recovery, late joins, removal,
  and interrupted transcription on physical devices.
- Measure TinyASR speed, memory, heat, battery use, and English accuracy.
- Build/test a release APK, configure private release signing, and perform the
  clean-install/non-technical organiser test. Current release signing is debug
  signing for local testing only.
- Review dependencies/model notices and select a repository-wide license before
  public distribution; no repository-wide license has been selected.

Follow `docs/TASKS.md` one task at a time, in order, unless the user explicitly
requests a different scoped change. Stop at human CHECKPOINTs; request evidence
from real phones rather than marking them done from unit tests or an emulator.
Malayalam/Manglish, summaries, live captions, and iOS are later work.

## Code map

| Path | Responsibility |
|---|---|
| `lib/main.dart` | Welcome/consent, solo/room UI, capture status, history, transcript actions |
| `lib/src/capture_service.dart`, `capture_task_handler.dart`, `capture_protocol.dart` | Foreground capture coordination and consent/start gates |
| `lib/src/audio_chunk_recorder.dart` | Durable PCM chunks |
| `lib/src/room_server.dart`, `room_client.dart`, `room_discovery.dart` | Room lifecycle and LAN transport; solo uses the lifecycle without sockets |
| `lib/src/message_protocol.dart`, `local_network.dart` | Message validation and local-address rules |
| `lib/src/local_store.dart`, `chunk_vault.dart`, `chunk_uploader.dart` | SQLite metadata, chunk storage, upload/retry |
| `lib/src/time_alignment.dart`, `audio_attribution.dart`, `bleed_removal.dart` | Provisional multi-phone audio heuristics |
| `lib/src/asr_engine.dart`, `tinyasr_engine.dart` | ASR interface, PCM conversion, TinyASR FFI/model extraction |
| `lib/src/transcript_processor.dart`, `session_archive.dart` | Processing/checkpoints and session deletion |
| `native/tinyasr/` | App-owned Rust FFI crate |
| `native/vendor/tinyasr/` | Pinned third-party source and license |
| `scripts/build_tinyasr_android.sh`, `android/app/build.gradle` | Native Android build and Gradle integration |
| `models/tinyasr/README.md` | Model provenance and SHA-256 checksums |
| `test/` | Protocol, storage, alignment, ASR parsing, solo, and widget tests |
| `phase0/` | Optional laptop comparison harness |

Solo sessions currently use `Solo` as their stored room-code label and `host`
as participant ID. They preserve the explicit consent/start checks. Avoid adding
a second recording pipeline or bypassing those checks to implement solo features.

## ASR and build essentials

- TinyASR replaced sherpa-onnx; the old Dart dependency and tracked model files
  were removed. Keep `AsrEngine` as the boundary for future engines/languages.
- Upstream source is pinned at `c2e03f26442ab2e4b9e14c3919a85eede2f86d84`.
  Preserve vendored notices and document any local upstream-source changes.
- Bundled assets are `en-es-it-pt.tzf.gz` and `silero_vad.onnx.gz`, about 33 MB
  combined. They unpack into app-private storage on first use, without downloads.
- Android Gradle `preBuild` invokes the Rust script. The current script assumes
  a Linux x86_64 NDK host. Rust/Cargo must be on the build process's `PATH`.
- Required Rust targets: `aarch64-linux-android`, `armv7-linux-androideabi`,
  `i686-linux-android`, and `x86_64-linux-android`.
- Use README prerequisites and the checked-in Gradle files for versions.
  Do not assume temporary toolchains from earlier sessions still exist.

From the repository root, with prerequisites already installed:

```sh
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
```

The APK is `build/app/outputs/flutter-apk/app-debug.apk` (previously about
322 MB, a multi-ABI debug build). It is ignored by Git. Rebuild after code changes
and inspect the result before giving it to the user; an existing APK may be stale.
See README for a smaller ARM64 release build and installation commands.

## Hard rules

- No cloud, accounts, analytics, or internet calls at runtime. Consented room
  traffic over the local network is allowed.
- No audio is saved or sent before participant consent AND explicit Start
  (host Start in rooms; the user's Start in solo mode).
- Show an on-screen recording indicator and persistent notification whenever
  the microphone is on. Arming must leave the microphone off.
- Keep recognition English-only for now and preserve the ASR interface.
- Before adding a package, check current documentation/maintenance; do not
  invent APIs.
- Unit-test alignment, bleed removal, and message-protocol changes. Test
  consent/start behavior and single-track preservation when changing solo mode.
- Run analysis/tests before marking implementation done; build an APK for
  Android/native changes. Record commands, failures, and limits honestly.
- If a documented decision proves wrong, explain it and propose a change first.

## Protect the user's development machine

**Do not modify `~/.profile`, `.bashrc`, `.zshrc`, other shell startup files,
system configuration, or global environment settings for project setup without
explicit permission for that exact change.** This includes installer side effects.

A previous temporary Rust setup added a source line for
`/tmp/opencode/tinyasr-cargo/env` to the user's login profile. The user reported a
stuck system/login after reboot. The referenced file later disappeared; sourcing
a missing file can abort login startup. Do not repeat this setup.

- Keep toolchain environment variables scoped to individual build commands.
- If installing Rust with approval, use the installer's `--no-modify-path`
  option and verify it does not alter startup files.
- Never make persistent startup configuration depend on `/tmp` contents.
- Inspect available tools first. Missing tools are a setup blocker to report,
  not permission to silently change the machine.
- Do not delete or overwrite user configuration, recordings, or unrelated work.

## Git and handoff conventions

- The user pushes manually. **Do not push.** Commit only when requested, in
  meaningful groups with descriptive messages.
- Keep secrets, signing keys, local SDK configuration, recordings, session
  databases/sidecars, native build output, and APKs out of Git.
- Flutter's `GeneratedPluginRegistrant.java` is generated and intentionally
  untracked. Keep Gradle wrapper files, dependency lockfiles, required model
  assets, and attribution documentation tracked.
- Check `.gitignore` before adding model documentation: only explicitly allowed
  files under `models/tinyasr/` are tracked.
- Update `docs/STATUS.md` and relevant checklists when implementation or verified
  results change. Distinguish source implementation, automated checks, and
  physical-device acceptance. End handoffs with remaining blockers and APK paths
  when applicable.
