# Product requirements

## Problem
Discussions at talks and meetups are rarely recorded, and one phone on a table cannot reliably tell voices apart.

## Users
- **Host:** not technical. Must set up a session in under 5 minutes, including install.
- **Guest:** joins with their own Android phone.

## Flow
1. Host opens the app, enters their name, taps **Create room**.
2. App shows a QR code and a 6-character room code.
3. Guest scans or types the code, enters their name, reads the consent text, taps **I agree**.
4. Host sees the participant list and taps **Start**.
5. Every phone shows a red recording state. Late guests join the same way.
6. Host taps **Stop**. Phones finish uploading; host phone processes.
7. Transcript appears. Host can edit names and text, then share it.

## Must have
- Real discussion of 2+ minutes with several speakers (target: 30 minutes, 5 phones)
- Timestamped transcript with the speaker's name on each line
- Installable APK
- Consent from every participant, with time recorded
- Guests can leave at any time
- Works with mobile data off
- Delete a session and its audio

## Later
Malayalam and Manglish, summaries, live captions, iOS.

## Limits to show users
People who have not joined may still be picked up by nearby phones. The consent screen and host screen must say that everyone present should join.

## Done when
A non-technical person installs the app and records a real discussion, unaided, in under 5 minutes of setup.
