# WIP notes: stats-1.5 (paused 2026-11-29 19:46 at Dylan's request)

## Where it stopped
Everything in the brief is implemented, committed (844cee8) and tested; the work was paused
just before opening the pull request.

- Done: Our sofa window, session report, Stats for nerds overlay, conversation notes (item 5),
  the 820x520 control-bar fix, version 1.5.0, README "New in 1.5", screenshots in docs/screenshots.
- Full suite green on the mac-mini (see below). Worktree: ~/samesofa/w-stats; suite:
  ~/samesofa/w-stats-run/tests.sh (room server port 18841); screenshots: ~/samesofa/w-stats-run/pair.sh.
- Signed release built with the stable identity 1F0A695F… (not ad hoc): dist/SameSofa-1.5.0.zip,
  sha256 ecf44cdc89e2051585ad4ed79ad08abc49c5e5f10cabdc44441d03d2bdbe9665 (universal; FoundationModels weak-linked).
  Copied to the daemon host: ~/.talon/workspace/products/samesofa-1.5.0/. Not installed.

## What's left
1. Open the PR to main (not done: paused). Body below, ready to paste:
   `GH_TOKEN=$(gh auth token --user claudiusthebot) gh pr create -R dylanneve1/samesofa -B main -H stats-1.5 -t "SameSofa 1.5.0: Our sofa, session reports, Stats for nerds, conversation notes" -F <body>`
2. Worth trying by hand before release (not covered by the synthetic tests):
   - Conversation notes with real microphones on two Macs: the SFSpeechRecognizer path (SpeechTranscriber)
     only ran in the build, the tests feed scripted transcripts. Check the Speech Recognition permission
     prompt appears when the switch is turned on in the signed app, and that lines arrive after pauses.
   - The "Bluetooth mic switched" and "Echo canceller working hard" verdicts are heuristics (mic transport
     sampled every 10 s; ERLE >= 18 dB average on speakers with >= 5 min of film); tune with real evenings.
   - At window heights below ~600 pt the "Our sofa" link at the bottom of the first screen is pushed out of
     view (as "Drop a film here" was before); the menu item and Shift-Cmd-Y always work.
3. Remove this file before merging.

---

## SameSofa 1.5.0: Our sofa, session reports, Stats for nerds, conversation notes

Everything new here lives **on each Mac only**. Nothing about your evenings goes to the server or to the partner (except the conversation-note lines, which travel over the call's encrypted data channel, and only while both have said yes).

### Our sofa (Window ▸ Our Sofa, ⇧⌘Y, or the link on the first screen)
- Time together in calls, films watched together (titles, dates, how far you got, ×n rewatches), total watch time, longest evening, a weekly streak (a week without a call *yet* doesn't break it), favourite reaction, hearts sent/received, a 32-week calendar heatmap, and a warm "This week" card that compares with last week. Partner name from pairing.
- *Recent evenings*: every call with its verdict; click one for the connection figures and its notes.
- Settings ▸ **Our sofa**: switch stats off (the call in progress is dropped too) and **Clear Stats…**.

### Session report after each call
Dismissable card on the first screen (also kept in history): duration, film(s) and how far, connection grade, average/worst round trip, reconnects, and one plain-English verdict: *Smooth call*, *One short drop, back within seconds*, *Bluetooth mic switched mid-call*, *Echo canceller working hard: try headphones*, *The film waited for the transfer now and then*, *Shaky connection (n reconnects): try being nearer the Wi-Fi*, *Your microphone had trouble…*.

### Stats for nerds (I, or the switch in the ⓘ panel)
RTT, jitter, packet loss, available send rate, path (same network / direct over the internet / TURN relay, with udp/tcp), video size·fps·codec and bitrate both ways, voice codec and bitrate both ways, film transfer speed + ETA, playback sync (this Mac vs. the shared timeline; on the guest also vs. the host's heartbeat, ms), sync-clock round trip, echo canceller (ERLE, delay, Apple voice processing on/off, output/mic kind), SameSofa CPU and camera-effects cost per frame + level.
Sources: WebRTC `RTCStatsReport` (new `CallSession.statistics`, parsed by the pure `CallStatsReader` in Core), the sync clock, `AudioHub.diagnostics()`, `VideoEffectsEngine.stats`. Full readings run **once a second only while the overlay is shown**; otherwise a light reading every 5 s for the session aggregates (none at all with stats off).

### Conversation notes (Dylan's item 5)
- **Off by default; runs only when both partners have it on** (each side's `NotesState` goes over the data channel; a partner that says nothing, e.g. 1.4, counts as no). "📝 Notes on" is shown to both, always on screen while active; **Stop** on either side stops it for both (the other sees "Sam stopped the notes"); Settings off stops it at once.
- **On-device only**: each Mac transcribes only its own user's cleaned microphone (after the echo canceller, never while muted) with `SFSpeechRecognizer` + `requiresOnDeviceRecognition = true`. If on-device recognition isn't available the feature is unavailable on that Mac (no cloud fallback). Lines go to the partner over the encrypted WebRTC data channel only while both said yes. **No audio is ever stored** (a 4 s lock-free ring feeds the recogniser and is drained every 100 ms).
- **Summary** with Apple's on-device Foundation Models (`@Generable` digest: summary, topics, to-dos, favourite moments; the film comes from the session), long evenings summed up in parts. Weak-linked, so the app still launches on macOS 14; without Apple Intelligence the transcript is kept and the notes say why (device not eligible / switched off / model not ready / macOS < 26).
- Stored with the evening in the stats file; **Delete these notes** per call and **Delete All Notes…** in Our sofa. *What you talk about*: topics month by month (from summaries, else a local word count with stop-words), shown only when notes exist.
- New usage string `NSSpeechRecognitionUsageDescription`; permission is asked only when the switch is turned on.

### Storage
`~/Library/Application Support/SameSofa/Stats/stats.json`: `{"version": 1, "sessions": [...]}`, dates ISO 8601 with milliseconds, written atomically, folder 0700. Migration-safe: every field but `start` is optional on read, unknown notes are skipped, a damaged entry doesn't cost the others, a file from a **newer** version is shown but never overwritten, an unreadable file is moved aside (`stats-unreadable-<date>.json`), not deleted. Scripted/test runs never touch the real file (memory, or `--stats-file`).

### Layout fix
At the 820×520 minimum window with subtitles the control bar no longer pushes ⓘ and full screen off the edge: `ControlBarLayout` (Core, unit-tested) folds the two volume sliders into one button, then drops ±10 s (← → remain), then the bubble button (B remains).

### Protocol
Protocol version stays 3: `notesState` / `noteLine` are optional messages older copies ignore.

### Tests (mac-mini, macOS 27.0.1, Xcode 27.2)
Full suite green: unit 147/147 (Core 139 incl. 20 new, Video 8), server 14/14, stats-test 30/30, notes-test 14/14 (Apple Intelligence summary ran on the mini), pair 42/42, call extras 16/16, connection 10 PASS, receiver folder 5 PASS, echo simulation PASS (worst film-only reduction 39.7 dB), audio engine 14 PASS, audio threads PASS, soak 29/29, live 30/30, throttled 13/13, reconnect 36/36, room 58/58, resume 43/43, up next 26/26, film sound path bit-exact.

New: `SofaStatsTests` (15: totals, films, reactions, this/last week, streaks, heatmap, verdicts, quality, store round trip + clear, memory store, older/partial file, newer file untouched, unreadable file moved aside, WebRTC report parsing incl. rates and loss deltas, connection paths, control-bar layout at 820 pt) and `ConversationNotesTests` (5: consent rule, messages, notes kept/deleted with no trace, top words, topics by month). Integration: `--stats-test` (30 checks: overlay off ⇒ no full readings; overlay on ⇒ RTT, path, video/voice both ways, loss, sync in ms, clock RTT, CPU, effects ms; off again ⇒ stops; reactions, a drop + reconnect, both evenings recorded with duration/film/how far/reactions/reconnect/quality/name/verdict, versioned JSON read back, summary, clear) and `--notes-test` (14 checks: one yes ⇒ nothing; both ⇒ lines both ways, each Mac only its own person; one stop stops both; nothing after; evening keeps transcript; Apple Intelligence summary on the mini; deleting leaves no word in the file).

### Screenshots
Synthetic parties and made-up evenings (`--stats-demo`), generated stand-in cameras.

| | |
|---|---|
| ![Our sofa](docs/screenshots/our-sofa.png) | ![What you talk about, recent evenings](docs/screenshots/our-sofa-evenings.png) |
| ![Report after a real synthetic call with notes](docs/screenshots/session-report.png) | ![Stats for nerds](docs/screenshots/stats-for-nerds.png) |
| ![Notes on](docs/screenshots/notes-on.png) | ![820×520 with subtitles](docs/screenshots/narrow-controls.png) |

Release zip built with the stable `SameSofa Code Signing` identity (not ad hoc). Not merged, not installed.

Note on the pre-flight lane: `npm run preflight` is Talon's lane and doesn't exist in this repo; the SameSofa suite above (unit, server, integration) is what gates this push.

