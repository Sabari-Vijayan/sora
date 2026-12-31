# Conversation Capture

An Android app prototype for recording a group discussion with each
participant's phone and producing a locally processed, speaker-labelled
transcript. A host creates a room; guests join over the same local Wi-Fi network
or hotspot. Runtime cloud services, accounts, analytics, and internet access
are not part of the design.

> **Prototype status:** the implementation and automated tests are present, but
> the app has not passed real-phone acceptance checks. The English ASR model and
> speaker-attribution/alignment heuristics are provisional. Do not rely on it
> for important recordings yet.

## Current capabilities

- Single-device podcast/voice-note recording with offline transcription.
- Host-created room with QR invitation and six-character room code.
- Guest consent, host approval/removal, and guest leave flow.
- Local microphone capture in 30-second chunks, with an Android foreground
  service and visible recording status/notification.
- Authenticated, retryable chunk transfer to the host over the local network.
- Clock alignment, provisional bleed suppression/speaker attribution, and
  on-device English transcription using TinyASR.
- Transcript editing, Markdown sharing, and local session/audio deletion.

Recording is intended to begin only after participant consent and host start.
Nearby non-participants may still be picked up by microphones; everyone in the
room should be told to join.

## Record on one phone

Enter your name, tap **Record solo**, and agree to the recording notice.
Once the microphone is ready, tap **Start recording**, then **Stop recording**
when finished. Tap **Transcribe available audio**, then **Open transcript** to
edit or share it. Saved sessions also appear in **Transcript history**.

Solo mode needs no Wi-Fi or room invitation. It labels all speech with your
name; it does not distinguish multiple people sharing one microphone. Audio
capture and TinyASR processing stay on the phone.

## Requirements

- Flutter stable with Dart SDK `>=3.12.0` (see `pubspec.yaml`).
- JDK 17.
- Android SDK Platform 36, Build Tools 36.0.0, and NDK 28.2.13676358.
- Rust stable plus the Android Rust targets listed below (TinyASR is built as
  an Android native library during Gradle's `preBuild` task).
- An Android phone for real-device testing; enable USB debugging to install
  directly with ADB.
- Python 3.10+ and FFmpeg are needed only for the optional Phase 0 experiment.

The Android Gradle Plugin/Gradle/Kotlin versions are pinned in
`android/settings.gradle` and `android/gradle/wrapper/gradle-wrapper.properties`.
The Gradle wrapper downloads its own Gradle distribution.

Install Rust with [rustup](https://rustup.rs/), then add the Android targets:

```sh
rustup target add \
  aarch64-linux-android \
  armv7-linux-androideabi \
  i686-linux-android \
  x86_64-linux-android
```

TinyASR source is vendored from
[`dkaraush/tinyasr`](https://github.com/dkaraush/tinyasr) at commit
`c2e03f26442ab2e4b9e14c3919a85eede2f86d84` under Apache-2.0. This keeps native
builds reproducible and avoids fetching source during the app build. The
English-capable model and Silero VAD model are bundled as gzip assets and
expanded into the app's private support directory on first use; transcription
does not require a network connection.

## Build and test

From the repository root:

```sh
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
```

The debug APK is written to
`build/app/outputs/flutter-apk/app-debug.apk`. With an Android phone connected
and authorized:

```sh
adb install -r build/app/outputs/flutter-apk/app-debug.apk
```

For a smaller device-specific release APK, use (for example, for most current
Android phones):

```sh
flutter build apk --release --split-per-abi --target-platform android-arm64
```

Release builds currently use debug signing for local installation. They are not
publication-ready; configure a private release key before distributing a
release. First builds can take several minutes while Gradle downloads
dependencies and compiles Android/native components.

## Phase 0 audio experiment

The optional local laptop experiment compares multi-phone alignment and bleed
suppression against a center-phone recording. Follow [`phase0/README.md`](phase0/README.md).
Keep consented source recordings and generated reports local; the repository
ignores `phase0/input/` and `phase0/output/`.

## Model assets and repository size

Only TinyASR's English-capable compressed model and Silero VAD assets referenced
by `pubspec.yaml` are committed (about 33 MB together). Full-precision models,
alternate experimental models, archives, and sample recordings under `models/`
are intentionally excluded. TinyASR and its model files are Apache-2.0; its
README records training-data and Silero VAD provenance.

## Validation status

See [`docs/STATUS.md`](docs/STATUS.md) for the latest automated-check results
and [`docs/TEST_CHECKLIST.md`](docs/TEST_CHECKLIST.md) for required human tests.
Automated tests do not replace checks on real Android phones, including
screen-locked recording, hotspot networking, disconnect recovery, battery/heat,
and transcript quality.

No repository-wide open-source license has been selected yet. Review the
vendored TinyASR license and model provenance before public distribution.
