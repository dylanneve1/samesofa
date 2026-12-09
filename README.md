# SameSofa

Watch a film together when you are not in the same place. One of you opens a
room, the other types a six-character code, and you see and hear each other.
Pick a video file on the host's Mac whenever you like and you both watch it in
sync, with the call in a little floating bubble over the film.

- **The room does not depend on the film.** Start a room with no film at all
  and just be together; choose a film later, change it, or close it. The call
  never drops while you do: only **Leave** ends it.

- **Play, pause and seek from either side.** Both players follow one shared
  timeline and correct themselves so they stay within a fraction of a second.
- **Only one of you needs the file.** It is streamed to the other Mac directly
  (peer to peer) at original quality and decoded locally.
- **MKV, AVI, WebM and friends work too.** MP4 and MOV are shared exactly as
  they are; other films are turned into MP4 on the host's Mac first, usually by
  just rewrapping them (seconds, no quality loss), otherwise by converting them
  with the Mac's video encoder. Subtitles inside an MKV, or a `.srt` with the same
  name next to the film, come along and can be switched on.
- **Video call bubble** over the film: drag it anywhere, make it bigger or
  smaller, hide it. Mute and camera-off buttons. Controls fade away while the
  film plays.
- **The film at full quality.** Its sound goes straight from the player to the
  Mac's sound output, bit for bit as decoded; nothing of the call touches it.
  Surround tracks are folded down by macOS with the standard coefficients.
- **No echo** of the film through the other person's microphone: SameSofa
  removes the film and your partner's voice from your microphone itself
  (WebRTC's AEC3, details below). On speakers, Apple's voice processing (as in
  FaceTime) removes your partner's voice first, with the film not turned down
  (*Settings → Audio → Echo cancellation*; new in 1.4.1). Separate film and
  voice volume sliders.
- **Damaged files repaired.** Films whose video timing information is missing
  (frames would jump back and forth) are fixed on the host before sharing,
  without re-encoding.
- **A film you have (partly) received is not sent twice.** If the same film
  is shared again within a day, only what is missing travels.
- **Private by design**: no accounts, no analytics, nothing stored on a server. The stats and the optional conversation notes (1.5) stay on each Mac.

![Joined and ready to play](docs/screenshots/guest-joined.png)

| | |
|---|---|
| ![Welcome: join, start a room, or host a film](docs/screenshots/welcome.png) | ![Typing the code](docs/screenshots/join.png) |
| ![A room without a film: your partner fills the window](docs/screenshots/hangout.png) | ![The guest while the host picks another film](docs/screenshots/choosing.png) |
| ![The host's code](docs/screenshots/host-waiting.png) | ![Playing, controls hidden](docs/screenshots/playing.png) |
| ![Up next: the card both see when a film ends](docs/screenshots/up-next.png) | |

| | |
|---|---|
| ![Preparing an MKV while the code is shown](docs/screenshots/preparing.png) | ![The guest sees the host's progress](docs/screenshots/guest-preparing.png) |

![A converted MKV playing with its subtitles](docs/screenshots/playing-subtitles.png)

| | |
|---|---|
| ![Watching alone while waiting: the code moves to a chip; the ⓘ button shows what is being played and how](docs/screenshots/quality.png) | ![Acknowledgements](docs/screenshots/acknowledgements.png) |
| ![Settings](docs/screenshots/settings.png) | ![About](docs/screenshots/about.png) |

*(Screenshots use a generated test film and a generated stand-in camera
picture.)*

### Interface sounds: Classic

SameSofa has a small voice of its own: short beeps, boings, clicks and chimes in
the spirit of a 1980s Mac. **Settings ▸ Sounds**: *Interface sounds* Off or
Classic (Classic unless turned off), a *Volume* of Quiet or Normal, and a
*Listen* button.

| Sound | When | How it's made | Length, peak |
|---|---|---|---|
| hello | the app opens | a tiny pulse-wave blip, then G4, D5, A5 and B5 rolled 75 ms apart in triangle waves with a slow vibrato, a quiet square under the first note | 1.3 s, -23 dBFS |
| knock | your partner joins the room | two 25 % pulse-wave blips up a major sixth (E5, C♯6), each starting a touch sharp | 0.34 s, -21 dBFS |
| bye | your partner leaves | two triangle notes down a fifth (A5, D5) | 0.40 s, -23 dBFS |
| link | the call connects | a two-operator FM tone sliding up from 330 to 990 Hz, then a sine ting at E6 | 0.32 s, -21 dBFS |
| reel | a film is loaded | three 12.5 % pulse ticks at 1.76 kHz with a breath of noise, then a triangle ping at D6 | 0.46 s, -22 dBFS |
| play | play | a 25 ms square chirp rising from 900 Hz | 0.06 s, -26 dBFS |
| pause | pause | two square clicks with a noise edge, 700 then 520 Hz | 0.09 s, -26 dBFS |
| tick | a seek or skip while paused | a 15 ms square click at 2 kHz | 0.035 s, -28 dBFS |
| send | you send a message | a sine sliding up from 520 to 1560 Hz | 0.14 s, -21 dBFS |
| receive | a message arrives | two triangle notes down a fourth (E6, B5) with a little square edge | 0.30 s, -21 dBFS |
| boing | a reaction, sent or received | a low triangle (about 250 Hz) whose pitch springs down and wobbles at 15 Hz | 0.42 s, -21 dBFS |
| fin | the film reaches its end | A4, D5, then F♯5 and A5 together, triangle waves, a pulse-wave D4 under them | 0.78 s, -22 dBFS |
| nope | can't do that | two buzzy square notes falling a tritone (G3, C♯3) | 0.27 s, -25 dBFS |
| drop | the connection drops | a triangle stepping down an octave in eight steps | 0.50 s, -23 dBFS |
| back | the connection is back | a triangle stepping up an octave in five steps, then a small ping | 0.46 s, -22 dBFS |

All made in code (`ClassicSound` in Core): drawn at 22,050 Hz, rounded to 8
bits, doubled to 44,100 Hz and set to a low peak level. None is a recording,
and none copies or imitates the sounds or start-up chime of any computer. They
are played with `NSSound` at half volume on the default output, apart from the
call's audio engine, the echo canceller and the film's sound; nothing ducks,
pauses or changes the film or the call.

- **With the festive sounds**: while the Christmas theme is on and *Festive
  sounds* is on, the festive set takes over the welcome (once a day, instead of
  hello), your partner arriving (instead of knock) and the six festive
  reactions; everything else stays Classic. *Off* means no sounds at all,
  festive ones included.
- **During a film** only a reaction, a message from your partner, a pause click
  and the connection dropping or coming back make a sound, at half the volume.
  Play, seeking, sending a message and everything else are silent. Nothing loops.
- **Never** when the Mac is muted or *Play user interface sound effects* is off.
- **Nothing is sent**: each Mac plays its own sounds from what it already knows
  (the partner's play or pause, a message, a reaction).
- **On speakers** a sound can reach the microphone and be heard faintly by your
  partner: the echo canceller only knows the film and the partner's voice, not
  these. That is why they are short and quiet.

![Settings ▸ Sounds](docs/screenshots/settings-sounds.png)

### New in 1.7.1

The winter look, more of it (still only around the film, still each person's own):

- **A winter night on the screens without a film**: a deep blue sky with a few
  stars, snow at three depths (a few big, soft flakes drift past in front), soft
  drifts of snow along the bottom, the warm glow of a fire low on the left, and
  (where the window is wide enough) a little tree on the right with twinkling
  lights and a star.
- **The waiting screen is the cosiest**: the same scene with presents under the
  tree, a lantern with a flickering candle standing in the snow, fairy lights
  along the top, and snow with a string of lights on top of the code card.
- **Fairy lights that live**: every light brightens and dims slowly on its own
  cycle (no blinking, no chasing), the wire hangs in natural swags, and each
  light throws a faint glow of its colour. With *Reduce Motion* they stand still.
- **The call before the film**: snow with a little more body settled on top of
  your partner's picture, with a string of lights along it (above the picture,
  never into it).
- **A Christmas countdown** under the name: "Happy December, you two · 17 sleeps
  till Christmas", "Happy Christmas Eve, you two · one more sleep". On Christmas
  Day the line is bigger, between two stars, the tree's star shines and there
  are presents under it.
- **Six festive reactions that each do something** for a moment, in the same
  lane and as briefly as the others: the snowflake drifts and spins down, the
  present hops, lands with a squash and pops sparkles, the tree's lights come on,
  the snowman wobbles, and two new ones: a **bell** that swings and rings and a
  **hot chocolate** that steams. SameSofa 1.7.0 shows the first four (without
  the flourishes) and 1.6 none; both simply ignore the ones they don't know.
- **Festive sounds** (Settings ▸ Sounds ▸ Festive sounds, on unless turned
  off, only while the theme is on and the interface sounds aren't Off): a short, soft sound with each festive
  reaction, sent or received (sparkle, pop, chime, snow crunch, sleigh bells,
  spoon clink), a quiet two-note chime when your partner arrives while you wait,
  and a short welcome the first time the app opens each day. All made in code
  (sine partials and filtered noise; no recordings), peaks at -20 to -24 dBFS,
  played at half volume with `NSSound`, apart from the call's audio engine, the
  echo canceller and the film's sound (nothing there changes). None when the Mac
  is muted or *Play user interface sound effects* is off. Nothing is sent: each
  Mac plays its own from the reaction it shows.
- **Small touches**: snow on the sofa above the name, a snowflake in the chat's
  divider, "Say something merry…", a pinch of snow on the send button, and snow
  and lights on the **Dock icon** (set while the app runs; the signed app and
  its icon file don't change).
- **Still cheap**: snow, lights and the candle are run by Core Animation in the
  window server and stop while the window can't be seen; nothing in the theme
  moves while a film plays (a reaction is the only thing over the film).

| | |
|---|---|
| ![The first screen in December](docs/screenshots/winter-welcome.png) | ![Waiting for your partner](docs/screenshots/winter-waiting.png) |
| ![The call before the film](docs/screenshots/winter-call.png) | ![Christmas Day](docs/screenshots/winter-christmas-day.png) |
| ![Festive reactions on their way](docs/screenshots/winter-reactions-171.png) | ![The chat in winter](docs/screenshots/winter-chat.png) |

### New in 1.7

- **A winter look** (Settings ▸ Appearance ▸ Seasonal theme): *Automatic* (the
  default) has it on from 1 December to 6 January by this Mac's own date; or
  *Always on*, or *Off*. It is only for the screens around the film:
  - gentle snow behind the first screens, the waiting screen and the call
    without a film (never on a screen with the film); it stops while the window
    can't be seen, and with *Reduce Motion* it stands still;
  - a string of fairy lights along the top of the first screens and the About box;
  - a little snow resting on the top edge of the cards, the call's picture, the
    bubble and the chat, inside their frames;
  - a warm candle-gold accent instead of the lamp-light orange (lighter, so text
    in it and on it reads at least as well), a faint evergreen glow at the
    bottom, and a line under the name ("Happy December, you two", "Happy
    Christmas, you two" on the 25th and 26th, "Happy New Year, you two");
  - four festive reactions in a second row of the reactions (R): 🎄 ⛄ 🎁 ❄️.
- **Nothing is drawn over the film** while it plays (only what was there before:
  the bubble, which now has its bit of snow inside its own frame, and any
  reaction sent). No sounds. Nothing changes in the sound, sync or connection.
- **The setting is each person's own** and is never sent: your partner's
  SameSofa follows theirs. Festive reactions are shown on a partner's 1.7
  whatever their theme; SameSofa 1.6 or older simply doesn't show them (it
  ignores reactions it doesn't know, as it always has).
- Snow and lights are drawn in code (Core Animation and SwiftUI shapes); the
  falling snow is run by the window server, so the app itself uses next to no
  CPU for it.

| | |
|---|---|
| ![The first screen in December](docs/screenshots/winter-welcome.png) | ![Waiting for your partner](docs/screenshots/winter-waiting.png) |
| ![Reactions, with the festive row](docs/screenshots/winter-reactions.png) | ![The chat in winter](docs/screenshots/winter-chat.png) |
| ![Settings ▸ Appearance](docs/screenshots/winter-settings.png) | ![The film playing: nothing festive on the picture](docs/screenshots/winter-playing.png) |

### Also in 1.7: on-device AI (Sofa moments, film helpers, the sofa diary)

Everything here runs on your Mac with Apple's own on-device frameworks
(SoundAnalysis, Speech with on-device recognition required, Foundation Models).
Nothing goes to a server; where a Mac can't do something on-device, it is hidden.

- **Sofa moments 😂** (Settings ▸ AI on this Mac; off until *both* of you switch
  it on, like conversation notes; "😂 Sofa moments on" shows on both screens, and
  either of you can stop it for both). While a film plays, each Mac listens to its
  own person's microphone (after echo cancelling, never while muted) for laughs
  with Apple's built-in sound classifier, and counts how long you chat. The two
  Macs swap only the film positions of the laughs. The report after the film shows
  the moments **you both laughed** as marks on the film's timeline ("You both
  laughed at 42:10"), how long the film was paused, and how much of it you spent
  chatting, added up for the two of you. A laugh of only one of you is never
  shown, and nothing compares the two of you. No sound is kept.
- **Sofa diary** (Window ▸ Our Sofa): each film's recap is kept with the evening,
  with up to four quotes you chose to keep from your conversation notes (only when
  you both had notes on). Delete one entry there, or everything with *Delete Sofa
  Diary and Notes…* in Settings.
- **What did they just say?** (W, or the button over the film): the last 20
  seconds of dialogue, from the film's subtitles or, without subtitles, from its
  own sound through on-device speech recognition. **Previously…** (P, offered when
  you come back to a film part-way): a short, spoiler-free catch-up of the film up
  to where you are, written by the on-device model from the dialogue *before* that
  point only. Only on your screen; nothing is kept. Settings ▸ AI on this Mac ▸
  Film helpers switches them off.
- **The connection in words**: the report after a call says in two or three
  sentences how the connection did ("The call dropped twice (at 21:14 and 21:40)
  and was back within 6 s each time."). It is about the connection, never about
  the two of you.
- A partner on an older SameSofa doesn't understand the new messages and drops
  them; Sofa moments then simply don't start (it needs both), and everything else
  works as before.

### New in 1.6

- **Chat** (T, or the 💬 button next to the heart): a small panel at the bottom
  left of the call with bubbles, times, an unread badge on the button, a peek at a
  message that arrives while it's closed, and "… is typing". Messages travel only
  over the call's own encrypted connection, straight between your two Macs; they
  are kept for the call and forgotten when it ends.
- **GIFs in the chat**: drop a GIF on the chat, choose one (GIF ▸ Choose a GIF…),
  paste one (GIF ▸ Paste GIF), or paste a GIF's web address (a GIPHY page works
  too). GIFs up to 2 MB are sent as pictures and play in the bubble. A GIF's web
  address is fetched by *your* Mac, the one you pasted it into, and the picture is
  sent; your partner's Mac never fetches anything. Anything else is sent as a link
  they can click. There is no GIF search yet: it needs a Tenor or GIPHY key (the
  code is ready for one, kept in the Keychain).
- **Sofa sparkles ✨** (Settings ▸ Sofa sparkles; off until you switch it on, and
  only on Macs with Apple Intelligence): in the chat's ✨ menu, a *conversation
  spark* (a light question about the film you're watching, or a sweet one when
  there's no film) and *film trivia*, marked as AI-generated and possibly wrong.
  Both appear only on your screen until you send them. With conversation notes on,
  the report after a call also gets one sweet line about your evening. All of it is
  made by Apple's on-device model on your Mac; it is told only the film's title
  (and, for the evening's line, the notes you both agreed to), never your chat.
- Partners on 1.5 or older see none of it and nothing changes for them; the chat
  says "Nyika's SameSofa needs 1.6 for chat".

### New in 1.5

- **Our sofa** (Window ▸ Our Sofa, ⇧⌘Y, or the link on the first screen): time
  spent together in calls, the films you watched together (with dates and how far
  you got), total watching time, your longest evening, a weekly streak, your
  favourite reaction, hearts sent and received, a calendar of evenings and a
  "this week" card. Your partner's name comes from pairing.
- **A short report after every call**: how long, which film(s) and how far, the
  connection (average and worst round trip, lost packets, reconnects) and one
  line in plain English: "Smooth call", "Bluetooth mic switched mid-call", "Echo
  canceller working hard: try headphones", "Shaky connection". It is dismissed
  with a click and kept under *Recent evenings*.
- **Stats for nerds** (I, or the switch in the ⓘ panel): round trip, jitter,
  packet loss, video size, frame rate and bitrate both ways, the voice codec and
  bitrate, the path (same network, direct over the internet, or a TURN relay), the
  film transfer's speed and time left, how far apart the two films are (ms),
  the echo canceller (echo removed, its delay, Apple voice processing on or off),
  SameSofa's CPU use and what camera effects cost per frame. From WebRTC's
  statistics report, the sync clock, the audio engine and the effects engine,
  read once a second and only while the overlay is on screen.
- **Conversation notes, only if you both want them** (Settings ▸ Conversation
  notes, off by default). They run only in a call where both of you have them on;
  both see "📝 Notes on" while they do and either of you can stop them for both.
  Each Mac writes down only what its own person says, with Apple's on-device
  speech recognition (`requiresOnDeviceRecognition`: if a Mac can't do it
  on-device, notes are simply unavailable; nothing ever goes to Apple's servers),
  and the two exchange the lines over the call's encrypted data channel. After
  the call the Mac sums it up with Apple Intelligence's on-device model
  (Foundation Models, macOS 26 or later): a short summary, topics, things you
  said you'd do, favourite moments and the film. Without Apple Intelligence the
  transcript is kept and the notes say why there is no summary. No sound is ever
  recorded or kept. Notes live with your evenings and can be deleted one call at
  a time or all at once; *What you talk about* in Our sofa counts topics month by
  month, on the Mac.
- **Everything stays on this Mac**: the stats are a small versioned JSON file in
  `~/Library/Application Support/SameSofa/Stats/`; nothing is sent to the server
  or to your partner. *Settings ▸ Our sofa* switches them off and has *Clear
  Stats*. A file written by a newer SameSofa is read but never overwritten; one
  that can't be read is moved aside, not deleted.
- **Fixed:** at the smallest window (820 × 520) with subtitles the control bar
  no longer pushes the ⓘ and full-screen buttons off the edge: the two volume
  sliders fold into one button, then the ±10 s buttons (← and → still work) and
  the bubble button (B) give way.

| | |
|---|---|
| ![Our sofa](docs/screenshots/our-sofa.png) | ![Our sofa: what you talk about, recent evenings](docs/screenshots/our-sofa-evenings.png) |
| ![The report after a call, with conversation notes](docs/screenshots/session-report.png) | ![Stats for nerds](docs/screenshots/stats-for-nerds.png) |
| ![Conversation notes on, for both](docs/screenshots/notes-on.png) | ![The control bar at 820 × 520 with subtitles](docs/screenshots/narrow-controls.png) |
| ![Settings: Our sofa and conversation notes](docs/screenshots/settings-our-sofa.png) | |

### New in 1.4

- **Resize the video bubble** by pulling any corner or edge (its shape
  follows your partner's picture; between 160 points and 60% of the window).
  Its size and place are kept with the window. In a room without a film your
  own picture can be dragged to any corner and resized the same way.
- **Camera effects, like FaceTime's**, on what you send (the wand button, or
  E): blur your background (with a strength slider), put one of five built-in
  backgrounds behind you (drawn in code: Lamplight, Dusk, Sea, Studio, Moss),
  or a picture of your own; and a look: warm, cool, black & white or a light
  touch-up. Person segmentation is Vision's
  (`VNGeneratePersonSegmentationRequest`, on the Neural Engine), the rest Core
  Image on the GPU; with no effect on, the camera's frames go out untouched.
  It keeps within half a frame interval: under load it computes the person
  mask on every second frame, then uses the faster model, then halves the
  frame rate, and steps back up when there is room. The panel shows your
  picture as your partner sees it and what a frame costs. Your choice is
  remembered.
- **macOS's own video effects** (Portrait, Studio Light, Background on macOS
  15 and later, Center Stage) apply to SameSofa's camera: the camera format
  is chosen among those that support them, the panel says which are on, and
  *Video Effects…* opens the system's panel.
- **Reactions.** The heart button (R; H sends a heart straight away) opens
  one row, ❤️ 😂 😮 😢 👏 🍿: a tap sends one and closes the row. It floats up
  on both screens, over the film and the call, for three seconds (in place,
  without moving, with Reduce Motion). macOS's camera reactions (hearts,
  balloons, fireworks, confetti…) are not in that row: with a camera that can,
  they start from hand gestures, as in FaceTime, and macOS draws them into your
  video. Partners on 1.3 simply don't see the emoji reactions.
- **Turning the camera on works in a call that started with it off** (it
  used to stay dark until the next call).
- **More keys:** C camera, E effects, R reactions, H heart, B bubble.
- **Remember each other.** In a call, either of you can choose *Remember
  each other*; the other one is asked, and from then on your two Macs know
  each other. The first screen shows "● Sam is online" whenever your partner
  has SameSofa open, with a *Call Sam* button.
- **Joining by itself.** When both of you have SameSofa open, a call starts
  by itself after a five-second countdown that either of you can cancel
  (*Settings ▸ Partner ▸ Join automatically…*, on by default). It happens once
  per opening of the app: after you leave a call nothing starts again until
  one of you presses *Call* or reopens SameSofa. Camera and microphone start
  as you last left them, and the countdown says so.
- **Nothing personal on the server.** Each Mac makes a key pair when it pairs
  (the private key stays in your Keychain); the two public keys and the names
  you go by are swapped over the call's encrypted connection. The room server
  only sees the two public keys, a hash of them and a signature, never a name
  (see [The room server](#the-room-server)). *Settings ▸ Partner ▸ Unpair*
  forgets both sides.

### New in 1.3

- **Rooms without a film.** *Start a room* opens a room with nothing to
  watch: your partner joins with the code and you see and hear each other,
  their camera filling the window, yours small in the corner. The host
  chooses a film when you are ready (the button, a file dropped on the
  window, File ▸ Open… or ⌘O).
- **Changing film never drops the call.** The host can pick another film at
  any time, or close the film (⇧⌘W) to go back to just being together. The
  connection, the call and the room code stay as they are; only the film
  starts over. The guest sees "Your partner is choosing another film…".
- **Leave is the only thing that ends the call.** It is a labelled button now;
  closing or changing the film does not leave the room.
- **Resume.** The guest's copy of a film, complete or not, stays on their Mac
  for 24 hours (up to 20 GB, the oldest first; Settings ▸ Films changes the
  limit, switches it off or removes the kept films). When the same film is
  shared again, after a change of film, or after either of you reopened the
  app, only the missing parts are sent, and the seek bar shows at once what
  is already there. A finished copy is checked against a hash of the whole
  film. Films the host had to convert are kept the same way, so they are not
  converted twice.
- **Up next.** The host can queue films (the *Up next* button on the film, or
  File ▸ Add to Up Next…). The next one is got ready in the background and,
  once the current film has arrived completely, sent ahead to the partner at
  a limited rate, so it starts without waiting. When a film ends, both see
  "Up next: …" for five seconds; either can cancel, otherwise it starts by
  itself.
- **A press of a button no longer vanishes** when the other side's player
  changes the timeline at the same instant (for instance the automatic
  restart after buffering).
- **Clock sync under load.** The guest's estimate of the host's clock is no
  longer thrown off by a film that fills the link in one direction.
- **Match display to film** never takes a switch on trust: if the display
  does not report the new mode, falls out of it, or the picture does not
  come back, the original mode is put back and the ⓘ readout says so.
- With a partner on 1.2.1 or older everything works as before; the host is
  told "Your partner needs SameSofa 1.3 for rooms without a film" and what to
  do instead.

### New in 1.2.1

- **A dropped connection comes back by itself.** Both sides show "Connection
  lost. Trying to reconnect…", the film waits, and the call is set up again in
  the same room; what the guest has received is kept and the film resumes
  from where the first side stopped. "Try again" (also after a first
  connection that failed) really tries again.
- **Seeking ahead of the download** holds both sides at once, fetches from the
  new place first, and the seek bar shows on both sides which parts the guest
  already has. The transfer line shows bytes, speed and time left on both sides.
- **Call audio:** a crash when the microphone and the loudspeaker callbacks
  overlapped is fixed, microphones with any sample rate and channel count
  work (several channels are mixed), a sound device that changes mid-film is
  followed, and the ⓘ readout says why a microphone isn't working.
- **Damaged video timing** (B-frames without reorder information) is repaired
  by copying in more cases: films that do not start at zero, uneven frame
  durations, MPEG-TS.
- **Match display to film in full screen** (Settings ▸ Video): a TV or monitor
  with a fixed refresh rate is switched to a rate that suits the film while
  SameSofa is in full screen, and back afterwards.
- **Test connection** (Settings ▸ Connection) checks the room server and the
  TURN relay; a relay can be baked into a build.
- **Different versions** can watch together; the newer copy says "Your partner
  has an older SameSofa. Some things may not work until they update."
- VoiceOver: every control in the first screens, Settings, About,
  Acknowledgements and the readout has a name and a hint; the room code is one
  field.

---

## Install (for the person who just wants to watch)

1. Open the **SameSofa .dmg** (or .zip) you were sent and drag **SameSofa** into
   **Applications**.
2. Open SameSofa from Applications. The first time, macOS will say it can't
   check the app for malicious software, because SameSofa isn't sold through
   Apple. That's expected:
   - Click **Done** (or **OK**) on that message.
   - Open **System Settings → Privacy & Security**, scroll down, and next to
     *"SameSofa was blocked…"* click **Open Anyway**. Enter your Mac password
     if asked, then click **Open Anyway** once more.
   - On macOS 14 you can instead right-click (or Control-click) SameSofa in
     Applications, choose **Open**, then **Open**.

   You only have to do this once. (For the technical one of you: running
   `xattr -dr com.apple.quarantine /Applications/SameSofa.app` in Terminal
   does the same thing.)
3. When SameSofa asks to use the **camera** and **microphone**, click **Allow**,
   so your partner can see and hear you. (If you clicked *Don't Allow* by
   mistake: System Settings → Privacy & Security → Camera / Microphone → turn
   SameSofa on, then quit and reopen SameSofa.)

### Watching

- **If you're joining:** click **Join** and type the code your partner reads to
  you. That's it. You see and hear each other straight away; a film appears
  and starts as soon as your partner has chosen one and enough of it has
  arrived.
- **If you're hosting:** click **Start a room** to just be together first, or
  **Host a film** to pick the film straight away (or drop it on the window),
  and read the code on screen to your partner.
- **Another film, or none:** the host clicks **Change film** or **Close film**
  at the top of the film (or drops another file on the window). You stay
  connected. **Leave** (top left) is what ends the call; when the host leaves,
  the room closes.
- Either of you can press **Play together**, pause, or skip. Move the mouse to
  bring the controls back. Double-click the film (or press **F**) for full
  screen. **Space** plays/pauses, **←/→** skip 10 seconds, **M** mutes you.
- Speakers and headphones both work, both play the film untouched, and there
  is no setting to choose between them. The **ⓘ** button in the controls
  shows what is being played and how.

---

## What files work

The host picks (or drops) a film; the guest needs nothing but the app.

- **MP4, M4V, MOV** that macOS plays are shared byte for byte, as before.
- **MKV, WebM, AVI, MPEG-TS (`.ts`, `.m2ts`), FLV, WMV/ASF, MPEG-PS (`.mpg`,
  `.vob`), Ogg, 3GP, RealMedia** and MP4/MOV files macOS can't play are first
  turned into an MP4 on the host's Mac ("Preparing film… 43%"). The room and
  its code are there straight away; your partner can join while it runs.

Each stream is handled on its own:

| Rewrapped (copied, seconds, no quality change) | Converted (re-encoded on the host) |
|---|---|
| Video: H.264 (8-bit 4:2:0), HEVC/H.265 Main and Main 10 | Video: MPEG-4 ASP (Xvid, DivX), VP8, VP9, AV1, MPEG-2, MPEG-1, VC-1/WMV, H.263, Theora, MJPEG, H.264 High 10/4:2:2/4:4:4, and anything else FFmpeg reads → H.264, or HEVC for 10-bit/HDR and above 1080p, with the Mac's VideoToolbox encoder at the same size and frame rate, at bit rates chosen to be visually transparent (1080p: 10 Mbit/s H.264, 7.5 Mbit/s HEVC; 4K HEVC: 21 Mbit/s and up; more for 60 fps, 10-bit and HDR; never less than the source used). 10-bit, colour tags and HDR10 metadata are kept |
| Audio: AAC, AC-3, E-AC-3 (Dolby Digital/Plus), ALAC, FLAC | Audio: MP3, DTS, Opus, Vorbis, MP2, WMA, … → AAC-LC from Apple's encoder (stereo 256 kbit/s, 5.1 448 kbit/s; 7.1 is mixed to 5.1 at 640 kbit/s). Lossless stereo (PCM, TrueHD, DTS-HD MA) → Apple Lossless; lossless surround → AAC at the rates above. Levels are never changed |
| Subtitles: the first text track (SRT, ASS/SSA, WebVTT) or a same-named `.srt`, as an MP4 text track | |

Measured on a 2020 Mac mini (M1, 16 GB) with 10-minute 1080p24 test films:

| Film | Path | Time | Speed |
|---|---|---|---|
| MKV, H.264 8 Mbit/s + AAC (607 MB) | rewrap | 1.3 s | 456× real time |
| AVI, Xvid 1080p + MP3 (1.06 GB) | convert video and audio | 70 s | 8.5× real time |
| WebM, VP9 + Opus (330 MB) | convert video and audio | 71 s | 8.5× real time |

Both conversions are limited by the hardware H.264 encoder (about 200 frames
a second at 1080p on an M1); the rewrap figure had the film in the disk cache
(from a cold SSD, expect a few seconds per GB). So a two-hour MKV that only
needs rewrapping is ready in well under a minute, and a two-hour 1080p film that needs converting takes
roughly 14 minutes on an M1 (faster on newer Macs, slower on Intel Macs
without a recent hardware encoder).

**Damaged timing.** Some MP4/MKV files carry video with B-frames but no
reordering information (every frame's presentation time equals its decode
time). FFmpeg-based players hide this; AVFoundation shows the frames in decode
order, which looks like the picture flickering back and forth. SameSofa
checks for it when you pick a film (it decodes three short stretches and
compares the decoder's picture order with the file's times) and repairs it by
copying the streams with rebuilt presentation times (FFmpeg's `dts2pts`, plus
exact times for the last few frames, which that filter cannot work out). The
result is checked again before sharing; if it doesn't hold up, the picture is
re-encoded instead and the app says so.

Only the default (or first) video and audio track are kept, to keep the
transfer small. What doesn't work: picture-based subtitles (Blu-ray PGS, DVD
VobSub), DRM-protected files, and files FFmpeg itself can't read. The host is
told straight away if a film can't be used.

---

## How it works

```
   Host Mac                                               Guest Mac
 ┌────────────────────────┐                        ┌────────────────────────┐
 │ AVPlayer (local file)  │  control channel: play/pause/seek, heartbeats,  │
 │ SyncEngine ◄───────────┼─ clock ping/pong, chunk requests, which film ──►│ SyncEngine
 │ FileSender ────────────┼─ one channel per film: original bytes (64 KiB) ►│ FileReceiver → sparse file (kept 24 h)
 │                        │                                                 │   → AVAssetResourceLoader → AVPlayer
 │ AudioHub (call audio,  │◄─── WebRTC audio + video (camera, mic) ───────►│ AudioHub
 │  AEC3 on the mic)      │        all peer to peer, DTLS/SRTP encrypted    │
 └──────────▲─────────────┘                                                 └──────────▲─────────────┘
            │  WebSocket: "create room" / "join ABC123" / relay offer, answer, ICE        │
            └──────────────────────► server/ (tiny Node room server) ◄──────────────────┘
```

### The room, the call and the film are separate things

A room is two people and a peer connection: camera and microphone both ways
and a "control" data channel. A film is something the host adds to it and
takes away again:

- Every film gets **a data channel of its own** on the same peer connection
  (no renegotiation, the call is not touched). When the host changes or
  closes the film, that channel is closed: what was still queued on it is
  dropped, and whatever is already on its way arrives on a channel nobody
  listens to any more, so no byte of one film can end up in another. (The
  first film of a connection uses the channel named `file`, which is what
  versions before 1.3 expect.)
- Every change gets **the next film number**. The host says "film 3 is being
  looked at", "film 3 is this: …" or "no film"; the guest answers "from here
  on I am talking about film 3". Until that answer arrives, the host ignores
  the guest's chunk requests, progress and play/pause/seek: they were sent
  for the film before.
- The **shared timeline starts afresh** for every film, paused at the start,
  and its sequence numbers jump by 1000 instead of starting again at zero. A
  play or seek that was under way for the old film, however late it arrives
  and from whichever side, is older than the new film's first timeline and
  is dropped by the ordinary "newer wins" rule.
- The host's Mac checks a newly picked file (and converts it if it has to)
  while the two of you keep talking; the guest sees "Your partner is choosing
  another film…", then the usual preparing and receiving messages.
- **Up next** builds on the same parts. The head of the host's queue is
  looked at and converted in the background (never while the current film is
  being converted). When the guest has all of the current film, the next one
  is sent on a further channel at 60 % of the rate the current film's
  transfer reached, straight into the guest's film cache. When its turn
  comes it is an ordinary change of film whose bytes happen to be there
  already. When the host's player reaches the end, the host pauses the
  shared timeline there, both show the card, and after five seconds the host
  changes film and presses play; a cancel from either side stops that.

### Getting the film to the guest: the original bytes, over a data channel

The host does **not** re-encode the film into a live video stream. It sends the
**original file** over a reliable, ordered WebRTC data channel, in 64 KiB chunks,
and the guest plays it from a local sparse file through
`AVAssetResourceLoaderDelegate` (a custom `samesofa-film://` URL). So:

- picture and sound are the original quality, and each Mac decodes locally,
  which is also what makes frame-accurate sync possible;
- the guest asks for chunks (a window of 64 in flight). Ranges the player is
  waiting for jump the queue on both sides; next come the last chunks of the
  file (MP4 files often keep their index at the end, so this makes them
  startable quickly), then everything from the playhead forwards, then the rest;
- the host never lets more than ~1 MB queue up inside WebRTC
  (`bufferedAmount` backpressure) so a seek redirects the transfer quickly;
- playback starts once about 8 seconds ahead are available. If the guest runs
  dry, **both** sides pause ("Waiting for your partner to catch up…") and the
  host restarts both together when the guest is ready again;
- the whole file keeps arriving in the background and is checked byte for byte
  in the integration test.

**Resuming.** The host describes each film with its size and a SHA-256 over
24 blocks sampled along the file (a *fingerprint*: cheap even for a 50 GB
file). The guest receives into `~/Library/Caches/app.samesofa.mac/Films/`,
one folder per fingerprint, and writes down which chunks have arrived (a bit
per chunk, every two seconds and when the film ends). When a film with a
known fingerprint is announced, the guest starts from that map: the seek bar
shows the kept parts on both sides before the first new chunk arrives, and
only the missing chunks are requested, none if the copy was complete. The
host also sends the SHA-256 of the whole file (worked out in the background);
a complete copy is compared with it, and if a resumed copy does not match,
the resumed part is fetched again. Kept films are removed after 24 hours
without use and, least recently used first, when they take more than the
limit (20 GB by default; a film bigger than the limit is received into a
temporary file and deleted with the session, as before 1.3). A film in use
is never removed. Converting with the Mac's hardware encoder does not give
the same bytes twice, so the host keeps the films it converted in the same
cache, keyed by the source's fingerprint and the exact conversion: sharing
the film again converts nothing and sends the very same bytes, which is what
lets the guest's copy match.

Re-encoding into a WebRTC video track would have been simpler to start but
loses quality, costs CPU on the host for the whole film, and makes the call and
the film fight over one congestion controller. It was not needed.

### Films macOS can't play: converted on the host, then shared

AVPlayer only understands MP4/MOV with a handful of codecs. Rather than
replacing the player, SameSofa makes the film fit it, on the host's Mac,
before sharing:

1. **Look.** The host's Mac asks AVFoundation whether it can play the file and
   runs the bundled `ffprobe` on it. A playable MP4/MOV is shared untouched.
2. **Decide, stream by stream** (`MediaPlanner` in `SameSofaCore`, unit
   tested): copy every stream AVPlayer can decode from an MP4 and re-encode only
   the rest (tables above). The default video and audio tracks are picked,
   cover art is skipped, HEVC is labelled `hvc1` (what AVFoundation wants), AVI
   timestamps are regenerated, interlaced video is deinterlaced when it has to
   be re-encoded anyway, 10-bit/HDR stays 10-bit (HEVC Main 10).
3. **Convert** with the bundled `ffmpeg` into a temporary MP4. Video is encoded
   by the Mac's own VideoToolbox (hardware) encoder at the source's size and
   frame rate with a keyframe every 2 seconds (so seeks stay quick for the sync
   engine), audio by Apple's AAC encoder (through FFmpeg's `aac_at`) or as
   Apple Lossless. The app shows real progress (from
   `ffmpeg -progress`) and a Cancel button; the room is already open and the
   guest sees "Your partner's Mac is preparing the film… 43%".
4. **Share** the MP4 exactly like any other MP4: same transfer, same sync,
   same sound path. The temporary file is deleted when the
   session ends or the app quits, and leftovers from a crash at the next launch.

Why this way round: the transfer, the sync engine and the echo cancellation
(which listens to the film's sound inside AVPlayer) all build on AVPlayer.
Playing MKV directly with VLCKit or libmpv on both Macs would have meant a
second sync implementation (their clocks, seeking and rate control behave
differently), a second way to get at the film's audio, a much larger LGPL/GPL
dependency on both sides, and the guest would need it too. Converting on the host keeps the guest's side
unchanged and costs seconds for the common case (MKV with H.264/HEVC + AAC/AC-3
just gets rewrapped). The price is a wait before sharing when a film has to be
re-encoded, and some loss of quality in that case (generous bit rates keep it
small).

Converting while already sharing (fragmented MP4, guest starting before the
host is done) was left out: the guest's transfer is built around a file whose
size is known up front and whose index can be fetched first, and a rewrap is
fast enough that it doesn't matter. For re-encodes it would be the next step.

FFmpeg runs as separate helper programs (`Contents/Helpers/ffmpeg`,
`ffprobe`) with their own LGPL shared libraries, built by
`scripts/build-ffmpeg.sh`; nothing from FFmpeg is linked into SameSofa itself.
See *Third-party software* below.

### Staying in sync

Both apps run the same `SyncEngine` (in `Sources/SameSofaCore`, unit tested):

- A **shared timeline** says "the film is at position *p* at shared time *t*,
  playing or paused". Any button press on either side creates a new timeline
  with a higher sequence number; simultaneous presses resolve the same way on
  both sides (higher sequence wins, host breaks ties).
- The guest measures the **clock offset** to the host NTP-style (ping/pong on
  the control channel). Each exchange measures the way there and the way back
  separately; the smallest of each over the last 30 exchanges are used, and
  they need not come from the same exchange. (Using the one exchange with the
  shortest round trip, as before 1.3, is off by half that round trip when the
  film fills the link in one direction: measured, 5 starts in 50 were off by
  7 ms on a saturated loopback link, none in 50 with the new estimate.) Times
  are taken the moment a message arrives, and the host says how long it held a
  ping before answering.
- If a button is pressed on the guest's side at the very moment the host
  changes the timeline (a person, or the host's player restarting after
  buffering), both timelines carry the same sequence number and the host's
  wins. The guest then gives its command again on top of the host's, so the
  press is not lost.
- Play is scheduled ~0.35 s in the future and started with
  `AVPlayer.setRate(_:time:atHostTime:)` so both start on the same instant.
- Every half second the guest compares its player with the timeline: gaps under
  35 ms are ignored; up to 0.25 s its playback speed is nudged by 0.2 to 1 %
  (plain resampling, at most a sixth of a semitone, so it cannot be heard)
  until the gap is under 10 ms; beyond that it restarts precisely in step.
  (Before 1.5.2: 60 ms, 0.35 s and 15 ms, which let a gap of up to a third of
  a second last for half a minute.)
- **Sound outputs with different latencies** (a USB headset on one Mac,
  Bluetooth headphones with 150 to 250 ms on the other): AVPlayer already
  starts its sound earlier by what the output reports, so what both people
  hear lines up by itself. Measured on 29 November 2026 from the two Macs'
  system logs: the Bluetooth side's player fed its sound ~0.3 s earlier than
  the USB side's for the same moment of the film. The engine can also keep
  the player ahead by an *extra* latency the output does not report
  (`defaults write app.samesofa.mac SameSofaAudioDelayMs -int 120`, 0 by
  default; for headphones whose sound still comes late).
- When the film stalls on one side (the guest's copy has not arrived yet),
  both pause at once (the player's stall notification, or half a second
  without progress) and restart together from where the film stopped.
- After a reconnect the guest measures the clock offset afresh instead of
  mixing the old connection's exchanges in (after a sleep, or over another
  route, they are wrong).
- The host never changes speed. If its own player slips, the timeline moves to
  where the player is and the guest follows. While nothing drifts, both players
  run at exactly normal speed.
- The host sends a heartbeat every second so a missed message is healed.
- **In the log.** Every 10 s while a film plays, figures only, subsystem
  `app.samesofa`, category `sync`:
  `log show --last 1h --predicate 'subsystem == "app.samesofa" AND category == "sync"'`
  shows each side's gap to the timeline and (guest) to the host's last
  heartbeat in ms, the clock offset, round trip and uncertainty, the player's
  speed, how many nudges, correction seeks, host re-anchors, holds and stalls
  there were, the sound output's kind and latency and the trim. Seeks (with
  their reason), stalls and their length, clock jumps and output changes get
  a line of their own. 99999 means "no figure".

### The film's sound, and echo cancellation

**The film** is played by AVPlayer straight to the Mac's sound output: no
audio engine of SameSofa's, no Apple voice processing, no resampling or level
change in between, whether or not a call is running. Its audio is set up once
per film and never touched again (spatial audio is switched off by default so
that surround and Dolby Atmos tracks are decoded to a plain multichannel
signal, which macOS folds down for stereo outputs: left and right at full
level, centre and surrounds at -3 dB, no LFE; *Settings → Audio → Spatial
audio: System* hands this back to macOS). Earlier versions pulled the film's
sound out of the player and replayed it through the call's audio engine,
which is where its quality problems came from.

**The echo problem:** both Macs play the film out loud. The guest's microphone
hears the guest's film and the host's voice, and without care the host would
hear their own voice and a second, delayed copy of the film. An echo canceller
can only remove what it has as a **reference**. WebRTC's own canceller only
knows the voice it plays; the film, played by AVPlayer, is invisible to it.

So SameSofa runs its own instance of the same canceller and tells it
everything the speakers play:

- `AudioHub` is a custom WebRTC audio device (WebRTC's `RTCAudioDevice`
  protocol; the macOS framework implements it but doesn't ship the header, so
  it is re-declared in `Sources/CWebRTCAudioDevice`). It plays the other
  person's voice and records the microphone through a plain `AVAudioEngine`,
  only while a call is running.
- Each 10 ms of microphone audio goes through WebRTC's audio processing module
  (AEC3 echo canceller, noise suppression, gain control; the stand-alone
  `webrtc-audio-processing` build, linked statically) before WebRTC gets it.
  WebRTC's built-in processing is switched off.
- The canceller's reference is the voice being played plus a **copy** of the
  film's sound: an `MTAudioProcessingTap` listens inside AVPlayer without
  changing anything (measured bit-exact, see Tests), the copy is folded down
  to stereo and lined up with the film's clock, so that the reference is what
  the speakers are playing at that moment, through pauses, seeks and sync
  nudges. AEC3 finds the remaining delay (speaker and room) itself.
- **One sound path** for speakers and headphones: the film is always in the
  reference. With headphones the microphone hears none of it, the canceller
  finds nothing to remove and leaves your voice alone (simulated: 0.25 dB,
  see Tests). SameSofa does not have to guess what the sound output is.
- **Apple's voice processing on speakers (1.4.1).** With 1.4.0, a MacBook on
  its own speakers sent the partner's voice back to them: AEC3 removes it
  almost completely in the simulation, not on that hardware. Since 1.4.1 the
  call's engine runs with Apple's voice processing (`setVoiceProcessingEnabled`
  on the engine's input and output) when the output is loudspeakers and a
  microphone is in use. It knows the voice the engine plays and removes it,
  tuned by Apple for the Mac's own speakers and microphones. It does not know
  the film (AVPlayer plays outside the engine), so AEC3 still runs after it
  with the film (and the voice) as its reference. Other sound is ducked at the
  minimum (`voiceProcessingOtherAudioDuckingConfiguration`: no advanced
  ducking, level `.min`) so that the film is not turned down. With headphones
  it stays off (there is no echo to remove, and it would only colour the
  sound). Plugging headphones in or out rebuilds the engine with it on or off.
  If it doesn't start on some device combination, the call's sound starts at
  once without it, and the ⓘ panel says so; if it keeps restarting the engine
  it is switched off for the rest of the call. *Settings → Audio → Echo
  cancellation: SameSofa only* gives 1.4.0's behaviour.
- **Which microphone (1.4.1).** *Settings → Audio → Microphone*: Automatic
  (the standard) records from the built-in microphone when the default one is
  a Bluetooth headset's (recording from the headset switches it to its
  telephone mode: the film sounds poor and the microphone often doesn't work),
  System default, or one particular microphone. The system's default input is
  never changed. The engine's input is connected with the chosen device's own
  format (its hardware side), never with what the node still shows from the
  previous device.
- **In the log.** Every 10 s while the partner's voice is playing, and each
  time the call's audio starts, a line with figures only (no device names,
  nothing of what is said) goes to the unified log, subsystem `app.samesofa`,
  category `echo`:
  `log show --last 10m --predicate 'subsystem == "app.samesofa"'` shows AEC3's
  echo reduction and delay estimate, the level of the voice played and of the
  microphone, whether the film is in the reference, the output kind and
  whether Apple's voice processing is on.
- If AirPods are both output and microphone, macOS switches them to telephone
  quality; SameSofa then records from the Mac's built-in microphone instead,
  so the film keeps its full quality.

Limits, honestly:

- The build machine has **no microphone**. The canceller was measured in an
  offline simulation (film through a synthetic room into the "microphone",
  plus a person talking: see Tests), not with real speakers and a real
  microphone. Expect it to behave like a browser video call that has music
  playing on the same computer.
- Loud film sound through laptop speakers while you talk is the hardest case:
  the canceller then also takes a little off your voice. Headphones avoid it
  (the microphone then hears no film).
- A film's echo that the canceller cannot model (very reverberant rooms,
  speakers far from the microphone, a Bluetooth speaker with a long delay)
  comes through faintly.
- Real Dolby Atmos content could not be tested (FFmpeg cannot create it).

### The room server

`server/` is ~350 lines of Node with one dependency (`ws`). It:

- creates a room with a random 6-character code (no `0/O/1/I/L`, so codes
  survive being read out), lets exactly one guest join, and relays WebRTC
  offers, answers and ICE candidates between the two;
- never sees audio, video or the film; keeps rooms only in memory; rooms expire
  after 12 hours; a guest can rejoin a room if they drop;
- closes a connection after 10 wrong codes, caps message size at 64 KB;
- logs only "room created/joined" lines with a timestamp (no codes, no IPs).

Once the two Macs are connected, the room server is no longer needed for that
session.

Since 1.4 it also tells two paired Macs when the other one is open
(`server/presence.js`). Older apps never send these messages, and everything
above is unchanged.

- Each Mac holds an Ed25519 key made when it paired. The pair ID is
  SHA-256(`samesofa-pair-v1` ‖ lower public key ‖ higher public key), worked
  out by the server itself from the two keys.
- To be online, a Mac asks for a challenge (`presence-hello` →
  `presence-challenge` with a random single-use nonce) and answers
  `presence-online` with its public key, its partner's public key, a random
  per-launch session string and an Ed25519 signature over
  `samesofa-presence-v1\n<pair ID>\n<nonce>`. A wrong signature, a replayed
  one, a key paired with itself or a pair ID that doesn't match the keys is
  refused; five refusals close the connection. So nobody can be online for a
  pair without one of its two private keys, and nobody else (with or without
  the pair ID) learns whether the two are online.
- The partner is told `partner-online` / `partner-offline`; the two can pass
  small notes to each other (`presence-relay`, at most 2 KB, 30 a minute) to
  agree on a call and hand over the room code. Nothing reaches anyone outside
  the pair. `presence-offline` goes offline without closing the connection.
- At most 10 000 pairs online at once; nothing is kept on disk or logged.

---

## Privacy

- Camera, microphone and the film go **directly between the two Macs** over
  WebRTC, encrypted with DTLS-SRTP (media) and DTLS (data channels). There is no
  SameSofa cloud.
- The **room server** you run sees: the room code, the two IP addresses that
  connect to it, and the WebRTC connection descriptions it relays (which include
  your network addresses). It keeps none of this beyond the open room in memory.
  For Macs that remember each other it also sees, while the app is open, two
  random public keys and when each is connected; never your names.
- **STUN** servers (by default Google's and Cloudflare's public ones) see your
  public IP address so your Mac can learn it. If you configure a **TURN** relay,
  that relay carries your encrypted traffic but cannot decrypt it.
- No accounts, no analytics, no crash reporting. What is written to disk: your
  settings in the app's preferences, and, so that a film can be resumed, the
  guest's copy of a film and films the host converted, in the app's caches
  folder (`~/Library/Caches/app.samesofa.mac/Films`) for 24 hours, 20 GB at
  most. *Settings ▸ Films* changes the limit, switches keeping off (films then
  go to a temporary file that is deleted with the session) or removes what is
  kept now.
- **Conversation notes, Sofa moments and the sofa diary** are kept only on your
  Mac, with your evenings (`~/Library/Application Support/SameSofa/Stats/stats.json`):
  text, times and counts, never sound or pictures. *Settings ▸ AI on this Mac ▸
  Delete Sofa Diary and Notes…* removes all of it at once.

---

## Run the room server

Both apps must use the same server, reachable over `wss://` (TLS) from the
internet. The server listens on plain HTTP/WebSocket; put it behind any
TLS-terminating reverse proxy.

**Docker**

```sh
cd server
docker build -t samesofa-signalling .
docker run -d --name samesofa --restart unless-stopped -p 127.0.0.1:8787:8787 samesofa-signalling
```

**systemd** (no Docker): see `server/samesofa-signalling.service` for a hardened
example unit; it expects the folder at `/opt/samesofa-signalling` and Node 18+.

**Reverse proxy**, e.g. Caddy (handles certificates and WebSockets automatically):

```
sofa.example.org {
    reverse_proxy 127.0.0.1:8787
}
```

nginx needs the usual WebSocket upgrade headers (`proxy_http_version 1.1;
proxy_set_header Upgrade $http_upgrade; proxy_set_header Connection "upgrade";`)
and a `proxy_read_timeout` above the server's 25-second ping interval.

Check it: `curl https://sofa.example.org/` should print `samesofa signalling ok`.

Environment variables: `PORT` (default 8787), `HOST` (default `127.0.0.1`; the
Docker image uses `0.0.0.0`).

### Point the app at it

Either:

- **Bake it in** (best for the non-technical side; nothing to type):
  `SAMESOFA_SERVER_URL=wss://sofa.example.org scripts/build.sh`, then send that
  build; or
- **Settings**: SameSofa ▸ Settings… ▸ *Server address*, on both Macs. Settings
  survive app updates.

Builds without a server show a friendly "this copy doesn't know its server yet"
message instead of trying `wss://CHANGE-ME.example`.

### When you need TURN

Most home connections work with STUN alone. Some networks (symmetric NAT,
carrier-grade NAT on mobile, strict office/hotel/university Wi-Fi) need a TURN
relay: run e.g. [coturn](https://github.com/coturn/coturn) and enter its
`turn:` / `turns:` URL, username and password under *Settings ▸ Advanced
networking* on both Macs.

A relay can also be baked in, like the server address:
`SAMESOFA_TURN_URL=turn:turn.example.org:3478 SAMESOFA_TURN_USERNAME=…
SAMESOFA_TURN_CREDENTIAL=… scripts/build.sh`. It is used while the TURN field
in Settings is empty; a relay entered there takes its place. Whatever is baked
in can be read out of the app by anyone who has that copy, so use a relay
account made for the purpose. The build script never prints these values.

*Settings ▸ Connection ▸ Test connection* checks the room server and, if a
relay is set (or baked in), that the relay hands out an allocation with those
credentials. One line each, with what to do when it fails.

---

## Build from source

Requirements: macOS 14+, Xcode 16 or newer (Swift 5.10+). Node 18+ for the
server.

```sh
scripts/build.sh            # universal (Apple silicon + Intel) app, .zip and .dmg in dist/
SAMESOFA_ARCHS=arm64 scripts/build.sh                     # faster, Apple silicon only
SAMESOFA_SERVER_URL=wss://sofa.example.org scripts/build.sh   # bake in your server
```

`scripts/build.sh` downloads WebRTC (checksum verified) into `Vendor/`, builds
the echo canceller library and the FFmpeg helper (below), builds with SwiftPM, assembles `build/SameSofa.app`
(Info.plist with camera and microphone usage strings, WebRTC.framework and the
FFmpeg helper embedded) and signs it:

- with `SAMESOFA_SIGN_IDENTITY="Developer ID Application: …"` it signs with the
  hardened runtime and `Resources/SameSofa.entitlements` (camera, audio input).
  It does not notarize; do that yourself with `xcrun notarytool` if you have an
  Apple Developer account, which removes the "Open Anyway" step;
- otherwise it **ad-hoc** signs (fine for personal use, needs the Gatekeeper
  step above).

**The echo canceller.** `scripts/build-apm.sh` (run by `build.sh`; run it
once yourself before `swift build` or `swift test`) downloads
webrtc-audio-processing 2.1 (pinned, SHA-256 checked; its Abseil dependency
comes from the pinned meson wrap inside), and builds it for arm64 and x86_64
into `Vendor/APM` as one static library (about a minute, once). It needs
`brew install meson ninja`.

**The FFmpeg helper.** `scripts/build-ffmpeg.sh` (run by `build.sh`) downloads
FFmpeg 8.1.3 and dav1d 1.5.4 (pinned, SHA-256 checked), and builds them for
arm64 and x86_64 into `Vendor/FFmpeg` (a few minutes, once; it is rebuilt only
when the script changes). It needs `brew install nasm meson ninja pkg-config`.
The configuration is LGPL only (no `--enable-gpl`/`--enable-nonfree`, no
x264/x265) and the script fails if that ever changes. `SAMESOFA_NO_FFMPEG=1
scripts/build.sh` leaves the helper out; that build can only host MP4/MOV.

### Tests

```sh
scripts/build-apm.sh                # once: the echo canceller library the package links
swift test                          # sync engine, conversion planner, timestamp repair logic, sound routing,
                                    # tile resizing, camera effects on synthetic frames (with timings)
(cd server && npm ci && npm test)   # room server
```

End-to-end test: two complete peers (host and guest) in one process, real
WebRTC, real AVPlayers, a real room server over loopback, synthetic camera and
microphone, no sound played:

```sh
(cd server && PORT=18787 node server.js &)
ffmpeg -f lavfi -i testsrc2=s=1280x720:r=24:d=180 -f lavfi -i sine=f=330:d=180 \
       -c:v libx264 -b:v 1500k -pix_fmt yuv420p -c:a aac test.mp4     # moov at the end
swift build --product samesofa-itest
.build/debug/samesofa-itest --server ws://127.0.0.1:18787 --film test.mp4 --soak 120
.build/debug/samesofa-itest --server ws://127.0.0.1:18787 --film test.mp4 --soak 90 --throttle 150000
```

It checks: room by code (typed in lower case with a dash), video and audio both
ways, guest playback without having the file, clock-offset discovery (the guest
pretends its clock is 1234.567 s off), play/pause/seek from both sides, recovery
from a forced drift (0.2 s closed by a speed change of at most 1 %, 0.7 s and
4 s by seeking), drift under 0.25 s for the soak period, that the host never
changes speed, that each film's sound is set up exactly once, that muting,
the volume and a change of sound devices leave the
film untouched (same speed, no break in its sound, no shift against the
timeline), the received file being byte-identical (SHA-256), and
leaving/rejoining. `--live-audio 1` runs the host with the real call audio
engine (silent) instead of the synthetic one. The
`--throttle` run caps the host's upload below the film's bitrate and checks that
both sides pause when the guest runs dry and resume together.

More modes of the same test program (each prints PASS/FAIL lines and a summary):
`.build/debug/samesofa-itest --server ws://127.0.0.1:18787 --call-test 1`
sends one side's picture through the camera effects (blur and the warm look,
then off, then a built-in background) and checks that it keeps arriving at
640x480 within the time budget, that a guest who joined with the camera off
can turn it on (and that "on" twice is still one camera), and reactions both
ways (only known ones, a festive one from 1.7 and one new in 1.7.1, bursts capped, gone after three seconds).

```sh
I=.build/debug/samesofa-itest; S=ws://127.0.0.1:18787
$I --server $S --film big.mp4 --throttle 5000000 --seek-test 1       # seeks into film that hasn't arrived
$I --server $S --film big.mp4 --throttle 5000000 --reconnect-test 1  # the call drops mid-film; Try again on each side
$I --server $S --film big.mp4 --throttle 1000000 --control-latency 1 # pause/play latency under a saturated upload
$I --server $S --room-test a.mp4,b.mp4           # 1.3: a room without a film, film A, change to B mid-transfer, close, A again (resumed)
$I --server $S --resume-test a.mp4,b.mp4,rewrapped.mkv,converted.mkv   # resuming across relaunches, converted films, a damaged copy, the size limit
$I --server $S --next-test short.mp4,b.mp4       # up next: sent ahead while the short film plays, the card at its end, auto-advance, cancel
$I --server $S --pair-test 1                     # 1.4: pair in a call, presence, a call by itself after a relaunch, Call, Cancel, a stranger and forged presence refused, unpair
$I --server $S --film big.mp4 --throttle 1000000 --control-stress 500  # 500 commands from both sides under a saturated upload; none may be lost
SAMESOFA_TEST_CONTROL_DELAY_MS=40 $I --server $S --film test.mp4 --tie-stress 100   # both press at the same moment (40 ms apart in network terms)
$I --server $S --film big.mp4 --clock-only 1     # clock offset while the film saturates the link (run it in a loop)
$I --connection-test $S              # Settings ▸ Test connection, with a stand-in TURN relay in the test
$I --timestamp-suite /tmp/ts         # damaged video timing: detection, repair, fallback
$I --timestamp-edge-suite /tmp/ts    # time bases, start offsets, variable rate, MPEG-TS, injected wrong repairs
$I --audio-thread-test 1             # the call's two audio threads against each other; microphone formats 8-192 kHz
$I --audio-engine-test film.mp4      # the real audio engine at zero volume (add --real-output-switch 1 to change the default output for real)
$I --display-mode-test 1             # simulated displays that refuse, ignore or lose a mode; this display's modes and the plan (add --switch 1 to switch and restore for real)
$I --receiver-folder-test 1          # two copies on one Mac keep their own films
$I --device-smoke 1                  # this Mac's real microphone and output, silently (see below)
```

`--device-smoke` is the one to run on a new Mac: it starts the call's audio
as in a call, without a partner and without playing anything, prints the
output and microphone by kind (built-in, USB, Bluetooth), the microphone's
format and level, opens every other microphone in turn, and exits 0 or 1
with a short table. `scripts/dev/ax-dump.swift <pid>` lists what VoiceOver
finds in a running copy's windows.

Conversion end-to-end test: generate the synthetic test films (each has a
white flash and a beep at 1, 4, 7, … s), then run every one through the host's
conversion, the transfer and synced playback:

```sh
scripts/dev/make-test-films.sh /tmp/films        # needs a full ffmpeg (e.g. Homebrew's) to *make* the films
T=/tmp/films
.build/debug/samesofa-itest --server ws://127.0.0.1:18787 --reference-ffmpeg "$(which ffmpeg)" \
  --convert-suite $T/h264-aac.mkv,$T/hevc10-ac3.mkv,$T/vp9-opus.mkv,$T/av1-opus.webm,$T/xvid-mp3.avi,$T/h264-mp3.avi,$T/two-audio-srt.mkv
.build/debug/samesofa-itest --convert-bench film1.mkv,film2.avi   # conversion speed only
```

For each film it checks the remux/transcode decision, that the code is shown
while the film is still being prepared, play/pause/seek from both sides with
drift under 0.25 s, that the film's sound reaches both audio engines, that the
guest's copy is byte-identical to the converted film, subtitles (on both sides,
toggling), and, decoding the guest's copy with AVFoundation, that every flash
and beep is where FFmpeg puts it in the source (within 5 ms for the picture and
12 ms for sound; AVI within a frame, see below) and that audio/video sync is
unchanged. It also cancels a running conversion and checks the partial file is
removed.

`.github/workflows/ci.yml` runs the server tests, the unit tests, the FFmpeg
helper build (cached, with an LGPL-only check) and an Apple-silicon app build
on GitHub's macOS runners. It is manual-only at the moment because GitHub
Actions isn't available for the account; the comment in the file shows how to
switch it back to running on every push.

Damaged timestamps: builds H.264 and HEVC clips with B-frames whose picture
carries the frame number, strips their presentation times (`pts = dts`), and
checks detection, the repair (every frame back at its original time, read
back from the picture as AVFoundation presents it; sound unmoved), the
fallback to re-encoding, and that healthy films raise no alarm:

```sh
.build/debug/samesofa-itest --timestamp-suite /tmp/ts --reference-ffmpeg "$(which ffmpeg)" --healthy film1.mkv,film2.mp4
```

The film's sound path, without playing a sound: plays each file with a real
AVPlayer (muted), compares what the player goes on to play with the decoded
source (it must be bit-exact, with no dropped or repeated samples, the film's
clock steady and the sound set up once), renders the same tap offline through
AVFoundation's stereo fold-down, and shows what SameSofa 1.1.0 did to the
same channels. The last step, the Mac's sound output itself, cannot be
captured without a loopback device:

```sh
.build/debug/samesofa-itest --audio-measure a.m4a,b.mp4 --seconds 60 --reference-ffmpeg "$(which ffmpeg)"
```

The echo canceller, simulated offline (film through a synthetic room into the
microphone, plus a talker; reports how much of the film is removed and how
much of the talker survives):

```sh
.build/debug/samesofa-itest --echo-sim film.wav,talker.wav     # 48 kHz stereo film, 48 kHz talker
```

Apple's voice processing on a Mac without a microphone: a Core Audio tap of
the Mac's own sound, made into an input device, stands in for the microphone
(no driver; the output is muted for the test). It checks that the engine runs
with voice processing on and off, that the film in the system's mix is not
turned down by it, how much of the voice and of the film it removes, and that
headphones switch it off and back on. The tap needs macOS's permission to
record system audio (*Privacy & Security → Screen & System Audio Recording*)
for the app the test is started from; without it the test stops after 10 s
and says so.

```sh
.build/debug/samesofa-itest --voice-processing-test film.mp4
```

`.build/debug/samesofa-itest --audio-check 1` starts the real call audio
engine at zero volume and reports whether it runs on that Mac and the sound
output it found.

### Layout

```
Sources/SameSofaCore      protocol messages, sync engine, clock sync, chunk map/scheduler, film conversion planner, timestamp checks, sound routing (pure Swift, unit tested)
Sources/SameSofaVideo     camera effects: person segmentation (Vision), backgrounds and looks (Core Image), the system's video effects (unit tested)
Sources/SameSofaKit       WebRTC call, data channels, file sender/receiver, playback controller, audio engine, FFmpeg helper runner
Sources/SameSofa          the SwiftUI app
Sources/samesofa-itest    end-to-end test runner
Sources/CWebRTCAudioDevice, CAudioTap, CEchoCanceller   small C/Objective-C/C++ headers and shims
server/                   room server (Node + ws), tests, Dockerfile, systemd unit
scripts/                  build.sh, fetch-webrtc.sh, build-apm.sh, build-ffmpeg.sh, make-icon.swift; dev/ test-film and screenshot helpers
```

---

## Known limits and what hasn't been tested

- **Interface sounds and the microphone**: on speakers, an interface sound can
  reach the microphone and be heard faintly by the partner, because the echo
  canceller has no copy of it. They are kept short and quiet; with headphones
  nothing reaches the partner.
- Tested on one Mac over loopback only: real NAT traversal between two homes in
  different countries, slow or lossy uplinks, and long (2-hour, multi-GB) films
  have not been exercised end to end. The throttled test simulates a slow
  uplink; real networks will add jitter.
- Echo cancellation with real speakers and microphones is untested (simulated
  only, see above), as is the switch to the built-in microphone with Bluetooth
  headphones. Apple's voice processing (1.4.1) has only been started on a Mac
  without a microphone (where it can't run and the call's sound falls back
  without it); on a MacBook it is untested so far, and so is whether it turns
  the film down despite the minimum ducking.
- Frame-rate matching is a request to the display: on variable-refresh displays
  (ProMotion, adaptive sync) macOS can follow it, on a display fixed at 60 Hz a
  24 fps film still alternates between two and three refreshes per frame. The
  build machine's display is fixed at 60 Hz, so the effect on a ProMotion
  display is untested. For displays with a fixed refresh rate that offer
  others at the same resolution, *Settings ▸ Video ▸ Match display to film in
  full screen* switches the display mode in full screen and back; the build
  machine's display has a single mode, so a real switch is untested (the
  choice of mode is unit-tested with mode lists of TVs and monitors).
- Real Dolby Atmos (E-AC-3 JOC) content was not available for testing.
- The timestamp repair handles the plain form of the defect (presentation time
  equal to decode time); other kinds of damaged timing fall back to
  re-encoding the picture.
- The real camera path (`RTCCameraVideoCapturer`) is untested here (no camera on
  the build machine); tests and screenshots use a synthetic camera (a cartoon
  person, which Vision's segmentation recognises well enough to show the
  effects). So are macOS's own video effects and camera reactions with SameSofa:
  they need a real camera; only the code paths that report them and open the
  system panel ran here. Effect timings were measured on an M1 Mac mini with
  synthetic 640x480 frames.
- The film transfer and the video call share the host's upload. On a slow
  uplink the call video is capped at 700 kbit/s, but a large file transfer can
  still make the call choppier until the guest has enough buffered.
- Reconnecting after a drop needs the room server: if that is unreachable
  too, or the app is quit, the guest has to join again (what it has of the
  film is kept and only the rest is sent).
- Rooms without a film, changing film and resuming were tested on one Mac
  over loopback, between two copies of 1.3 and against 1.2.1, 1.2.0 and 1.1.0
  in both roles. Not tested: two real Macs on two real networks, films of
  several GB (the fingerprint and the cache were exercised with films of
  10 to 570 MB), a disk that fills up in the middle of a film.
- A partner on 1.2.1 or older cannot be in a room without a film (their
  window shows "Getting the film ready" until the host picks one) and cannot
  follow a change of film: the host is told so, and the film buttons are
  switched off once that partner has a film.
- The audio engine test that really changes the default sound output
  (`--audio-engine-test … --real-output-switch 1`) fails now and then on the
  build machine, with 1.2.1 as with 1.3: the player sometimes stalls for a
  few tenths of a second at the change, and in about one run in ten the copy
  of the film's sound kept for the echo canceller is then silent for at least
  two seconds although the film's clock and the copy's position are right.
  Whether the player itself is silent in that moment (then there is nothing
  to cancel) could not be established without a microphone.
- Reconnecting, the output-device change and the microphone path were tested
  on one Mac without a microphone (simulated drops, a stand-in second output
  device, synthetic microphone formats). Run `samesofa-itest --device-smoke 1`
  on a Mac with a real microphone.
- A partner on 1.2.0 or earlier does not reconnect in place (it has to
  rejoin) and shows no version note.
- The guest needs free disk space roughly the size of the film.
- Up next sends only one film ahead, only after the current one has arrived
  completely, and only if the partner's Mac may keep it (Settings ▸ Films);
  otherwise it is sent when its turn comes. Its rate limit (60 % of the rate
  the current film's transfer reached) is a guess at what leaves the call
  alone, not a measurement of the line.
- Converting (not just rewrapping) a film takes minutes and the guest can't
  start before it's done. Re-encoded video loses a little quality.
- Only one audio track and one subtitle track are carried; picture-based
  subtitles (PGS, VobSub) are dropped. Subtitles are on/off per person.
- AVI can't store presentation times. With B-frames, players disagree by up to
  a frame about where the picture belongs; SameSofa's result was within one
  frame (≈ 40 ms) of FFmpeg's reading in the tests, and closer to the true
  timing than FFmpeg's own playback of the test AVIs.
- The conversion was tested on Apple silicon (M1) only. The x86_64 half of the
  FFmpeg helper is built but hasn't been run on an Intel Mac.
- Real-world MKV/AVI files (odd muxers, broken indexes, variable frame rate,
  very long films) were not available; the tests use generated films.

---

## Third-party software

| Component | Licence | Used for |
|---|---|---|
| [WebRTC](https://webrtc.org) M157, prebuilt by [stasel/WebRTC](https://github.com/stasel/WebRTC) | BSD-3-Clause (+ WebRTC patent grant) | calls, data channels (embedded `WebRTC.framework`) |
| `RTCAudioDevice.h` copied from WebRTC | BSD-3-Clause | custom audio device protocol |
| [webrtc-audio-processing](https://www.freedesktop.org/software/pulseaudio/webrtc-audio-processing/) 2.1 | BSD-3-Clause | echo cancellation, noise suppression, gain control for the microphone (linked statically) |
| [Abseil](https://abseil.io) | Apache-2.0 | support library of the audio processing (linked statically) |
| [FFmpeg](https://ffmpeg.org) 8.1.3 | LGPL-2.1-or-later | converting and repairing films on the host (separate helper programs) |
| [dav1d](https://code.videolan.org/videolan/dav1d) 1.5.4 | BSD-2-Clause | AV1 decoding, inside the FFmpeg helper |
| [ws](https://github.com/websockets/ws) | MIT | room server WebSocket |
| Apple SF Symbols | Apple's terms, via the system | icons in the app |

The full notices are in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md), which
is also copied into the app (SameSofa ▸ Acknowledgements…).

**FFmpeg (LGPL-2.1-or-later).** The app bundles FFmpeg 8.1.3, unmodified, as
separate helper programs (`Contents/Helpers/ffmpeg`, `ffprobe`) and shared
libraries (`Contents/Frameworks/libav*.dylib`, `libsw*.dylib`); SameSofa runs
them as processes and links none of it. Built by `scripts/build-ffmpeg.sh` from
https://ffmpeg.org/releases/ffmpeg-8.1.3.tar.xz (SHA-256 checked) with
`--disable-gpl --disable-nonfree --disable-version3`, VideoToolbox/AudioToolbox,
dav1d (BSD-2-Clause) for AV1, and only the encoders, muxers and filters
SameSofa needs; the full flags are in THIRD-PARTY-NOTICES.md and in the app at
`Contents/Resources/FFmpeg/BUILDINFO.txt`, next to the LGPL text
(`COPYING.LGPLv2.1`). You can replace the helper with your own FFmpeg build
(same file names and places, then re-sign the app).

## Disclaimer

In short (details in [DISCLAIMER.md](DISCLAIMER.md)):

- SameSofa is provided as is, with no warranty and no support. Use it at your
  own risk.
- The project offers no hosted service; the placeholder server address is not a
  service. You run your own room server and are responsible for it.
- You are solely responsible for the films you share and for having the right
  to share them with the other person. SameSofa is for watching your own media
  with one other person; it does nothing to get around DRM and can't open
  DRM-protected files.
- Camera and microphone are used only for the call, peer to peer. Nothing is
  recorded or collected by the project.
- SameSofa isn't affiliated with or endorsed by any streaming or watch-party
  product or company; product names are trademarks of their owners.
- Security issues: report them privately via GitHub (Security tab ▸ Report a
  vulnerability) or open an issue; there is no guaranteed response time.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Contributions are accepted under MIT-0
(inbound = outbound).

## Licence

[MIT-0](LICENSE) (MIT No Attribution): use, copy, modify and redistribute
freely, no attribution required. Third-party parts keep their own licences (see
above).
