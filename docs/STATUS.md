# Project status

**Last updated:** 2027-01-01
**State:** Feature implementation is advanced, but the app is not verified or
release-ready.

## At a glance

- **Rough implementation estimate:** about 80% of planned software work is
  present. This is a qualitative estimate, not a test or acceptance score.
- **Real-device acceptance:** none of the required phone checkpoints have been
  run or passed.
- **Build/test environment:** Flutter 3.50.4 / Dart 3.14.4, JDK 17, Android
  SDK 36, Build Tools 36.0.0, NDK 28.2.13676358, Rust stable, and NumPy are
  available.
- **Automated checks:** TinyASR integration passes Flutter analysis/tests,
  Android native cross-builds, and a debug APK build.
- **Version control:** repository cleanup, TinyASR migration, and solo recording
  are recorded as separate local commits; pushing is handled manually.
- **Model choice:** TinyASR's English-capable INT4 profile is now selected for
  the app; its accuracy on discussion-room audio has not been validated.
- **Runtime design:** Android-only, local network and on-device storage/inference;
  no cloud, account, or analytics integration.
- **Solo recording:** the welcome screen offers Record solo for a single-device
  podcast or voice note. It uses no HTTP server or LAN discovery, preserves
  single-track audio without multi-phone suppression, and reuses local
  transcription, editing, sharing, deletion, and history. Phone validation is pending.
- **UI design pass:** the Flutter presentation layer now follows the supplied
  Hearthstone Audio design files for welcome, room lobby, guest waiting,
  recording, live-transcript presentation, history, and transcript screens.
- **Live transcript:** finalized audio chunks are now transcribed locally during
  active solo and room recording and streamed into the live transcript view.
  These rows are provisional; the final post-recording pass still recomputes
  the transcript with multi-track alignment and speaker heuristics.
- **First-run setup:** a persisted onboarding flow now collects the participant
  name and recognition language, requests recording permissions, prepares and
  validates TinyASR, and gates the home recording actions until setup succeeds.

Do not describe this as complete or claim Android behavior works until the
automated and physical-device checks below have been performed.

## Implementation by phase

| Phase | Implemented in code | Still outstanding |
|---|---|---|
| **0 — Prove the idea** | `phase0/run_experiment.py` and its instructions provide a local multi-track alignment, bleed-suppression, ASR comparison harness. | Record the consented 3-speaker-phone + center-phone discussion; compare TinyASR transcripts against the center-phone baseline. No input recordings/results exist yet. |
| **1 — Single phone** | 16 kHz mono PCM16 capture in durable 30-second chunks; microphone foreground-service lifecycle; arm with mic off, then start only after consent and host start; visible app-wide status and ongoing notification; TinyASR Rust/Android FFI integration and English-capable bundled model are implemented in source. | Build and install the TinyASR-enabled APK; verify native library loading, permissions/service behavior on physical Android; 30-minute locked-screen capture; measure inference speed, memory, battery, and heat. |
| **2 — Room** | Host room server; QR invitation with a random invitation token; typed-code LAN UDP discovery (port 43187); consent, pending join/host approval, remove/leave, late approval, room start/stop/status, ping-based clock offset. | Verify QR and broadcast discovery on real Wi-Fi/hotspots with mobile data off; check Android broadcast/foreground-service restrictions and late joins across phones. |
| **3 — Audio pipeline** | Authenticated/idempotent chunk transfer with retry/resume; local persistence; final chunk flush; host-time alignment from pings plus up-to-500 ms 100 ms-envelope refinement; provisional 100 ms loudness speaker attribution/suppression; resumable local transcription, progress, and ASR timestamps. | Test disconnect/recovery and data retention on phones; validate alignment and bleed thresholds with Phase 0 recordings; check speaker labels/timestamps against known audio. These audio heuristics are not empirically tuned. |
| **4 — Finish/release** | Transcript view, text/name editing, Markdown sharing, session/audio deletion; Android Gradle configuration and Gradle wrapper files. | Complete a TinyASR-enabled APK build and install; provision a private release signing key; run clean-install and non-technical organiser checks. |

## Automated checks and environment results

Latest TinyASR-switch results:

- `flutter pub get` — **passed**.
- `flutter analyze` — **passed:** no issues found.
- `flutter test` — **passed:** all 40 tests passed, including onboarding gating,
  solo consent/start
  gating, socket-free sessions, intact single-track audio, and timestamps.
- `cargo check --manifest-path native/tinyasr/Cargo.toml` — **passed**.
- Android Rust native builds — **passed** for arm64-v8a, armeabi-v7a, x86, and x86_64.
- `flutter build apk --debug` — **passed:** `build/app/outputs/flutter-apk/app-debug.apk` (322 MB); contains TinyASR and both compressed model assets.
- `flutter build apk --debug` after the Hearthstone UI pass — **passed:** fresh
  `build/app/outputs/flutter-apk/app-debug.apk` (about 337 MB). The build
  reused the previously checked-in ABI libraries because `cargo` is not
  installed in the current build environment; Rust was not rebuilt in this run.
- `flutter build apk --debug` after live transcript integration — **passed:**
  fresh `build/app/outputs/flutter-apk/app-debug.apk`. It used the same
  command-scoped native-artifact reuse because `cargo` remains unavailable.
- `flutter build apk --release` — **not run after the switch**; no release APK yet.
- `python3 -m py_compile phase0/run_experiment.py` — **passed**.
- `phase0/.venv/bin/python phase0/run_experiment.py --help` — **passed**.
- Android manifest XML parse — **passed**.
- Gradle wrapper JAR archive check — **passed**.
- `flutter doctor` — Android toolchain **passed**; no physical Android phone is
  connected for device checks.

The exact outstanding physical-device test list is in
[`TEST_CHECKLIST.md`](TEST_CHECKLIST.md). Keep its checkboxes open until tests
are actually performed; emulator-only results do not satisfy the real-phone
checkpoints.

## Known risks / decisions

1. **Audio quality is unproven.** The envelope alignment and loudness-based
   suppression are first-pass heuristics. Their thresholds can remove desired
   speech or retain bleed; use consented Phase 0 audio to assess them before
   treating speaker attribution as reliable.
2. **LAN discovery may be blocked.** UDP broadcast can fail on some hotspots or
   restricted networks; the QR invitation is the fallback.
3. **Foreground recording is platform-sensitive.** Verify notification and
   microphone permissions, service startup while foregrounded, screen lock, and
   stop/flush behavior on supported Android versions.
4. **Release signing is not configured.** The Gradle release build currently
   uses debug signing for local installable builds only. Do not publish that
   build.

## Key files

- `docs/PRD.md` — product flow and requirements.
- `docs/ARCHITECTURE.md` — intended architecture and local protocol.
- `docs/TASKS.md` — ordered phases and real-phone checkpoints.
- `docs/TEST_CHECKLIST.md` — exact remaining automated and device checks.
- `lib/main.dart` — room, consent, capture-state, and transcript UI.
- `lib/src/capture_service.dart`, `lib/src/capture_task_handler.dart` — Android
  foreground capture lifecycle.
- `lib/src/tinyasr_engine.dart`, `native/tinyasr/src/lib.rs` — TinyASR Dart FFI
  adapter and Android Rust bridge.
- `lib/src/room_server.dart`, `lib/src/room_client.dart`,
  `lib/src/room_discovery.dart` — local room protocol/discovery.
- `lib/src/time_alignment.dart`, `lib/src/audio_attribution.dart`,
  `lib/src/transcript_processor.dart` — timestamps, speaker selection, and
  resumable local ASR.
- `phase0/README.md` — how to collect and compare Phase 0 audio.

## Suggested next session sequence

1. Collect consented Phase 0 audio and use it to validate/tune alignment,
   bleed suppression, and model selection.
2. Run the physical-device checks in `TEST_CHECKLIST.md`, in task order.
3. Complete an APK build, then install it and perform the clean-install and
   organiser tests.
4. Configure private release signing before any public release.
