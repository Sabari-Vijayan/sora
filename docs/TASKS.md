# Tasks

## Phase 0: prove the idea (laptop script, not the app)
- [ ] Record one English discussion on 3 phones, plus 1 phone in the middle of the table
- [ ] Align tracks, remove bleed, and transcribe with the currently selected local TinyASR English model
- [ ] Compare with the single-phone transcript: wrong words, wrong speaker labels
- **CHECKPOINT:** multi-phone must be clearly better. Keep or revisit the provisional model choice.

## Phase 1: single phone
- [ ] Flutter project, record to 30 s chunks with screen locked (foreground service)
- [ ] Run the chosen model on device; measure time, memory, heat
- **CHECKPOINT:** 30-minute recording on a real phone

## Phase 2: room
- [ ] Create room, QR join, consent screen, participant list, remove/leave
- [ ] Typed code join via discovery
- [ ] Clock offset, start/stop, late join
- **CHECKPOINT:** 3 phones on a hotspot, mobile data off

## Phase 3: pipeline
- [ ] Chunk upload with retry and resume
- [ ] Alignment, then bleed removal, with tests using Phase 0 audio
- [ ] Transcription with progress bar, resumable if the app is closed
- **CHECKPOINT:** disconnect a guest mid-recording; nothing is lost

## Phase 4: finish
- [ ] Transcript screen, edit names and text, share as text/Markdown
- [ ] Delete session
- [ ] Release APK
- **CHECKPOINT:** non-technical organiser test, timed
