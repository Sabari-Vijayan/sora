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

- Host-created room with QR invitation and six-character room code.
- Guest consent, host approval/removal, and guest leave flow.
- Local microphone capture in 30-second chunks, with an Android foreground
  service and visible recording status/notification.
- Authenticated, retryable chunk transfer to the host over the local network.
- Clock alignment, provisional bleed suppression/speaker attribution, and
  on-device English transcription using the bundled sherpa-onnx model.
- Transcript editing, Markdown sharing, and local session/audio deletion.

Recording is intended to begin only after participant consent and host start.
Nearby non-participants may still be picked up by microphones; everyone in the
room should be told to join.

## Requirements

- Flutter stable with Dart SDK `>=3.12.0` (see `pubspec.yaml`).
- JDK 17.
- Android SDK Platform 36, Build Tools 36.0.0, and NDK 28.2.13676358.
- An Android phone for real-device testing; enable USB debugging to install
  directly with ADB.
- Python 3.10+ and FFmpeg are needed only for the optional Phase 0 experiment.

The Android Gradle Plugin/Gradle/Kotlin versions are pinned in
`android/settings.gradle` and `android/gradle/wrapper/gradle-wrapper.properties`.
The Gradle wrapper downloads its own Gradle distribution.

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

Only the int8 Zipformer model files referenced by `pubspec.yaml` are committed.
Full-precision models, alternate experimental models, archives, and sample
recordings under `models/` are intentionally excluded. The committed int8
assets total about 68 MB before APK compression; they are not optional for the
current app build.

## Validation status

See [`docs/STATUS.md`](docs/STATUS.md) for the latest automated-check results
and [`docs/TEST_CHECKLIST.md`](docs/TEST_CHECKLIST.md) for required human tests.
Automated tests do not replace checks on real Android phones, including
screen-locked recording, hotspot networking, disconnect recovery, battery/heat,
and transcript quality.

No repository-wide open-source license has been selected yet. The bundled
Zipformer model has its own license/provenance information in its model
directory; review all dependency and model terms before public distribution.
