# WIP notes: christmas-theme (1.7.0, 2026-12-08)

Branch `christmas-theme` from main @ 8f76a51. A seasonal (winter/Christmas) theme around the film.
Built and tested on the mac-mini only; **not installed anywhere**. PR opened, not merged.

- `SameSofaCore/Seasonal.swift`: the setting (`SeasonalThemeSetting`: automatic / alwaysOn / off, stored by
  name in UserDefaults `seasonalTheme`), the date rule (1 Dec to 6 Jan inclusive, local calendar), the
  greeting line, and `Reactions` (the six standard ones plus 🎄 ⛄ 🎁 ❄️; festive ones offered only with the
  theme on, always accepted). Wire format unchanged: `reaction(emoji:)`; 1.4 to 1.6 drop unknown emoji.
- `SameSofa/SeasonalViews.swift`: `Seasonal` (@Observable singleton; `Theme.accent` and `Theme.festive`
  read it, so views follow a change without any plumbing; refreshes on NSCalendarDayChanged), the
  backdrop, snow (CAEmitterLayer plus a one-off set of falling CALayers so the screen doesn't start empty;
  paused through the host layer's speed when the window is occluded; `StillSnow` with Reduce Motion),
  fairy lights (Canvas, static), snow caps (`.snowCap`, clipped inside the shape), the greeting.
- Launch options for scripted runs: `--seasonal on|off|auto` (never stored), `--keep-snowing` (ignore
  occlusion: the mini's screen is locked, which pauses the snow), `--show settings-appearance`, script
  action `say=<text>` (chat).
- Tests: `SeasonalTests.swift` (date rule, settings, greetings, reaction compatibility);
  `--call-test` checks a festive reaction arrives. Checked by hand: the 1.6.1 release as guest gets
  🎄 ⛄ 🎁 ❄️ from 1.7, ignores them, keeps going and shows a heart sent after them.

---

# WIP notes: features-1.6 (2026-12-03)

Branch `features-1.6` from `stats-1.5` @ 05fb412 (1.5.3). Chat, GIFs, Sofa sparkles. Built and tested
on the mac-mini only; **not installed anywhere, not run against a real call**. No PR opened.

## What's in it
- **Chat** (`SameSofaCore/Chat.swift`, `SameSofaKit/ChatSession.swift`, `SameSofa/ChatViews.swift`):
  new optional `ControlMessage` cases `chatHello`, `chat`, `chatGifPart`, `chatTyping` (protocol version
  stays 3). Words, links and typing go on "control"; GIF announcements + 32 KB parts go on a new
  `"chat"` data channel the host opens only after the guest said `chatHello`, so a 1.5.x peer never
  sees it and playback messages never queue behind a GIF. Parts are paced (only while the channel's
  buffer is under 64 KB). Receiver: `GifAssembler` (size cap 2 MB, ≤4 in flight, part sizes checked,
  SHA-256 checked, GIF magic checked, stalled ones dropped after 30 s). `ChatMessage.sanitized()` caps
  text (1000), drops non-http(s) links and silly GIF descriptions, clamps future timestamps.
  UI: 💬 button with unread badge (next to the heart), T toggles, panel bottom-left, peek toast when
  closed, typing dots, times. Kept per call in memory only (not written to disk).
- **GIFs**: drop a .gif / choose / paste a GIF / paste a GIF's https address (GIPHY page URLs mapped
  to media.giphy.com). The **sender's** Mac fetches a pasted address (ephemeral session, 2 MB cap,
  must be a GIF) and sends the bytes; the receiver never fetches anything; non-GIF addresses are sent
  as clickable links. **No search**: `SameSofaKit/GifSearch.swift` has the provider protocol + a
  Keychain store (`GifSearchKey`, service `app.samesofa.gif-search`) and the steps to plug in a
  Tenor/GIPHY provider once there is a key.
- **Sofa sparkles** (`SameSofaKit/SofaSparkles.swift`, prompts in `SameSofaCore/Sparks.swift`):
  Settings ▸ Sofa sparkles (off by default; confirmation dialog; disabled with the reason where
  Foundation Models isn't available). Chat ✨ menu: conversation spark (film title from the file name
  via `FilmTitle.clean`, else sweet generic prompts; built-in list as fallback) and film trivia (labelled
  "AI-generated on this Mac: may be wrong"); both shown only locally until "Ask"/"Share".
  After-call report: `ConversationNotes.evening`, one sweet line, only when notes exist (both partners
  consented) and sparkles is on. Model is told the film title only (never chat); evening line sees the
  notes summary (or transcript when there's no summary).

## Tests (mac-mini, macOS 27.0.1)
- `swift test`: SameSofaCoreTests 166/166 (20 new in ChatTests.swift: round trips, **unknown messages
  decode to nil and are dropped**, older messages keep their wire shape, part size < 64 KB, sanitizing,
  input/GIPHY parsing, GIF bytes, assembler order/damage/limits/stall, log unread/typing/GIF memory cap,
  typing signal, burst cap, time labels, film titles, prompts, evening line back-compat).
- SameSofaVideoTests: 7/8. `testFrameTimeBudget` (Vision blur mask ≤ 25 ms) fails on the mini today
  (28–33 ms) **and fails identically on an untouched checkout of 05fb412**: environmental, not 1.6.
- New integration: `samesofa-itest --chat-test film.mp4` (33 checks, see Sources/samesofa-itest/ChatSuite.swift),
  `--sparkles-test 1` (real on-device model). Full ~/samesofa/w-stats-run/tests.sh results in the report.

## Worth checking by hand
- Chat between two real Macs (1.6 ↔ 1.6) and 1.6 ↔ 1.5.3 (should say "needs 1.6 for chat", nothing else changes).
- Dragging a GIF out of Safari/Messages onto the chat; Paste GIF after "Copy Image" in a browser.
- The T shortcut and that typing in the chat box never triggers player shortcuts (space, arrows, M, C...).
- Sparkles on a Mac with Apple Intelligence; the toggle disabled with a reason on one without.

---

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

