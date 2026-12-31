# Validation checklist

The implementation is not considered release-ready until the checks below are
completed. TinyASR integration passes `flutter analyze`, `flutter test`, Android
native cross-builds, and a debug APK build. No real-phone behavior has been
verified; the release APK has not been built.

## Single-device recording

- [ ] With Wi-Fi and mobile data off, enter a name and select **Record solo**.
- [ ] Cancel consent: no recording starts. Accept: microphone stays off until
  **Start recording** is tapped.
- [ ] Record English speech, lock the screen, and verify the recording
  notification stays visible. Stop and confirm the final audio is retained.
- [ ] Transcribe, check timestamps and the single speaker name, edit/share,
  reopen from history, and delete the session.
- [ ] Confirm a normal multi-phone room still requires an approved guest to
  enable Start recording.

## Automated checks

Run from the repository root when Flutter is available:

```sh
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```

The current suite includes tests for message validation, local-network address
checks, ping/envelope clock alignment, 100 ms speaker-frame assignment and
suppression, chunk persistence/upload idempotency, session deletion, local-store
consent authorization, and resumable transcription. The suite passes, but it
does not yet use representative Phase 0 audio fixtures for alignment and
bleed-removal regression tests; synthetic unit tests alone do not validate the
audio pipeline.

## Required human/device checks

- [ ] **Phase 0 evidence:** obtain consent and record an English discussion on
  three participant phones plus one center/table phone. Run the experiment
  with the selected local TinyASR English model; inspect/listen to outputs,
  count wrong words and speaker labels against the center-phone baseline, and
  keep the multi-phone approach only if it is clearly better.
- [ ] **Android foreground capture:** on supported physical Android versions,
  confirm notification/microphone permissions, visible mic-off armed state,
  and that no audio file/chunk is created until consent and host Start. Confirm
  the on-screen and persistent notification indicators agree while recording.
- [ ] **Long capture:** record for 30 minutes with screen locked; check chunk
  boundaries, sequence continuity, disk use, battery/heat, and final partial
  chunk flushing on Stop.
- [ ] **Room network:** use three physical phones on a host hotspot with mobile
  data disabled. Verify QR join, consent, host approval/removal, start/stop,
  status updates, and behavior when a guest joins late.
- [ ] **Disconnect/resume:** disconnect a guest during capture, reconnect or
  leave, and verify all locally saved chunks remain and retry without duplicate
  host chunks. Verify guest removal revokes upload authorization.
- [ ] **Local processing:** transcribe a completed session on the host; close
  and reopen during processing and confirm progress resumes without duplicate
  transcript segments. Check timestamp ordering and speaker attribution against
  the source audio.
- [ ] **Finish flow:** edit transcript text and speaker names, share Markdown,
  delete a session, and confirm the audio files and metadata are removed.
- [ ] **Release usability:** install the release APK on a clean phone and have
  a non-technical organiser complete setup and recording unaided; time setup.

## Known implementation gaps to resolve before release

- Phase 0 comparison has not been conducted; the bundled English model remains
  provisional.
- Typed room-code UDP discovery and low-RTT clock offset estimation are now
  implemented, but their behavior on physical hotspots has not been verified.
- Frame-level loudness attribution is wired into transcription, but it is a
  provisional heuristic. 100 ms envelope cross-correlation is wired to refine
  ping offsets by up to 500 ms; both alignment and bleed thresholds still need
  validation/tuning against consented Phase 0 audio.
- Flutter analyzer and test suite pass. The Android release build has not
  completed; Android Gradle Plugin 9.1.1 / Gradle 9.3.1 / Kotlin 2.2.20 are now
  configured. Physical-device checks and private release signing remain
  outstanding.
