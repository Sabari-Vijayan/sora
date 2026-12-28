# Agent instructions

Android app that records a group discussion using each participant's own phone and produces a speaker-labelled, timestamped transcript. Everything runs locally.

## Read first
1. `docs/STATUS.md`: current implementation and validation state
2. `docs/PRD.md`: what to build
3. `docs/ARCHITECTURE.md`: how to build it
4. `docs/TASKS.md`: what to do next

## Hard rules
- No cloud services, accounts, analytics or internet calls at runtime.
- No audio is saved or sent before the participant consents AND the host starts.
- A recording indicator is visible on screen and in the notification whenever the mic is on.
- English only for now. Keep the ASR engine behind an interface so Malayalam/Manglish can be added.
- Android only. Flutter and Dart.

## How to work
- Do one task from `docs/TASKS.md` at a time, in order. Stop at each CHECKPOINT for a human test on real phones.
- Before adding a package, check its current docs and that it is maintained. Do not invent APIs.
- Unit-test time alignment, bleed removal and the message protocol.
- Run `flutter analyze` and `flutter test` before marking a task done.
- Never claim a device behaviour works if it was only tested on an emulator.
- If a decision here proves wrong, say so and propose a change before making it.
