# Failure-mode audit

Date: 2026-12-25. Audited: the Boopnook scaffold, then the audio engine added after it, against bugs documented in Vorssaint's `CHANGELOG.md` and source comments, Veylit's `CHANGELOG.md` and [open issue #6](https://github.com/code-savan/veylit/issues/6).

**How to read "evidence":** *Red first* means a test was run against the unpatched code and failed. *Hardware* means a check on a real Mac failed. *Review* means it was found by reading the code; its test, if any, was written with the fix and never seen failing.

## 1. Fixed

| # | Severity | Problem | Fix | Evidence |
|---|---|---|---|---|
| 1 | Critical | A disabled event tap was re-enabled immediately every time, even after Accessibility was withdrawn. Vorssaint records keyboard freezes from listeners left running after permissions were cleared | Re-arm once, then 0.5 s doubling to 30 s; reset after 60 quiet seconds. If the grant is gone, remove the tap. Re-check on the accessibility-change notice and rebuild after wake | Red first (backoff, revocation). Wake rebuild: review |
| 2 | High | **A password could be recorded.** Types and text were read separately, so a password copied between the two reads carried the earlier copy's unmarked types | A read is discarded if the change count moved during it | Review |
| 3 | High | **A password could be recorded** by copying in a password manager and switching away before the 0.5 s poll | Excluded-app check covers every app in front during the last 1.5 s | Review |
| 4 | High | Link cleaning rewrote signed and single-use links | A link with any signature, token, code or similar parameter is left byte-for-byte | Red first |
| 5 | High | Link cleaning could overwrite a newer copy, or flatten formatted content | Rewrite only plain copies, only if nothing newer arrived | Review |
| 6 | High | Discord, Teams, FaceTime, Webex and audio routers were not exempt from tapping | Added to the bypass list | Red first |
| 7 | High | Audio engines lived through sleep and were rebuilt into devices still settling | Stop before sleep; rebuild 2 s after wake; on device change stop stale engines at once and rebuild after 0.3 s | Review |
| 8 | High | The island could appear briefly at launch during a screen share | Privacy starts first and the island starts hidden | Review |
| 9 | High | **Per-app volume would never have applied.** macOS refuses to change a live tap's mute setting (`'!hog'`) | Build a second, muting tap once the app has been heard | Hardware |
| 10 | High | A tap that kept failing was rebuilt forever: building it changes the device list, which reset the retry count | Strikes per exact tap, cleared after 30 quiet seconds or when you move the slider | Red first |
| 11 | Medium | Screen-share detection polled every second | Event driven | Review |
| 12 | Medium | `max_tokens = 4000` was treated as a secret | Only known suffixes; value of 8+ characters that is not just digits | Red first |
| 13 | Medium | On stacked displays the shared pixel row could go to the upper one | Half-open containment matching the coordinate flip | Red first |
| 14 | Medium | The island was not re-laid out after wake | Re-layout on wake | Review |
| 15 | Low | Replaced timers left dead handles that accumulated | Scopes prune cancelled handles | Review |
| 16 | Low | Drag and release could reach the main thread out of order | Delivered on the main queue | Review |
| 17 | Low | Two copies of Boopnook could run at once | Second copy exits | Review |
| 18 | Low | A shortcut that could not be bound was silently dropped | The panel says which | Review |
| 20 | High | A paused Safari song went on showing as "Safari, playing": a site that drops the title when paused fell back to the bare app | A vanished title or a stopped sound is a pause; paused tracks fade after 8 s | Tests; live test of WebKit's output after a pause |
| 21 | Medium | A walking pet cost 7% of a core, almost all of it moving its window 60 times a second | The window stands still and Core Animation slides the pet; music sway likewise | `--pet-walk`: 1.6% |
| 22 | Low | The notch eyes and pet face sat tilted a few degrees | The bop animator is only present with music | Review |
| 23 | High | Clicks could pass through the drawn pet to the app behind: the window server does not reliably see drawn layers as solid | The pet's window takes the mouse only while the pointer is on the pet; the ball and bubble say so outright | `--pet-check`, three runs |
| 24 | Medium | An always-animating pet with a soft shadow cost 30 to 36% of a core in the window server | Painted shading, short bursts while sitting, still when you are away | `--pet-compare` |
| 25 | Low | While a permission was missing, Boopnook asked macOS about it every 2 s for as long as it ran | Closely for 2 minutes, then once a minute; asking again or turning a feature on starts over | Test |
| 26 | Low | The clipboard was checked twice a second with nobody at the Mac | Once a second after 10 s without a key or click | Test |
| 27 | Low | Memory freed when the island or panel closed was kept by the allocator | Handed back 3 s after closing | Review |
| 28 | Medium | Confetti, petals, leaves, snow, hearts and bubbles slid sideways: a line emitter measures angles from its own normal | Angles set from there | Pictures (`--look-sheet`) |
| 29 | Low | Upside down in a flip, a long-eared pet reached below its window and was cut off | It rises as it turns | Pictures cut to the window's size (`--pet-sheet`) |
| 30 | Low | A click on a soap bubble could fall through: the bubble had drifted on before the window server knew its window takes clicks | The window takes the mouse from 24 pt before the pointer reaches a bubble | `--pet-tricks`: 30 ms |
| 31 | High | "Send to Windows PC…" was on show for anyone who had once switched Drop to Windows on, and always failed; the feature is hidden in Settings, so it could not be switched off | Unfinished features are not registered | Self-test; review |
| 32 | Medium | The output list offered devices macOS will not send sound to (Microsoft Teams Audio) and left out Multi-Output Devices | Only devices that can be the default; aggregates unless private | `--live-check` failed, then passed |
| 33 | Medium | The Sound page has room for three outputs and took them in device order, so headphones could be missing | Headphones first, virtual devices last | Test |
| 34 | Medium | Per-app sliders did nothing on virtual, aggregate and AirPlay outputs, and did not say so | The panel and the Sound page say why | Test |
| 35 | Medium | Gemini opened its website with the Gemini app installed | The app is known | Test; `--live-check` |
| 36 | Low | Settings and Welcome were centred while still a point wide in the built app | Sized first | `--smoke` now reports size and centring |
| 37 | Low | Quit sat right above Settings in the panel's corner, easy to hit by mistake | Quit is at the foot of the panel | Pictures |
| 38 | High | After the calendar was allowed, Boopnook went on saying it was not until relaunched: macOS keeps answering a running app "not asked" | The reply to the request counts | Live, with a throwaway identity: before, stuck for 28 s; after, noticed at once |
| 39 | Medium | **Allow…** did nothing for Accessibility once its alert had been dismissed: macOS holds the alert back for a while, and an entry from an older build looks switched on and does nothing | The list is opened every time and Boopnook is shown in Finder to drag in; the row says so, and what to do about an old entry | macOS answered "unknown" for Boopnook while an old entry was listed, and logged that entry being removed; not yet seen through to a grant |
| 40 | High | The music helper carried the folder it was built in, user name included, in every copy | It has a name of its own, and release copies are stripped | `--share` searches the finished app |
| 41 | High | A build signed with a personal Apple Development certificate holds its owner's name and email | `--share` signs ad hoc and stops if it finds the builder's name, email or folders | Search of the app and the zip |
| 42 | Low | Boopnook declared Bluetooth and local network use for a feature it does not offer | Removed | Review |
| 19 | High | **Music started after Boopnook was never noticed** (reported with Safari), and the volume list missed apps that started playing. Core Audio never calls listeners on `IsRunningOutput` | Listen to `IsRunning` | Live: `--audio-check` now requires a call on both stop and start |

## 2. Audio safety design

- An app is muted only **after its audio has been heard** through a tap that leaves it audible. Without the permission macOS delivers silence, not an error, so muting on faith would silence the app.
- Five seconds of silence while muted hands the app its own output back.
- Only audio bound for the current output device is tapped.
- Microphone streams on headsets and interfaces are switched off and never read.
- Loopback, aggregate and AirPlay outputs are never tapped, and Boopnook never taps itself.
- The IO callback is C: no allocation, locks or reference counting on the realtime thread.

**Accepted costs:** when an app starts, or resumes after more than 5 s of silence, a fraction of a second plays at its own volume before the new level applies. Boost above 100% uses a soft clipper, which distorts loud material more than a look-ahead limiter would.

### Live test, 2026-12-25

One run of `--audio-check --live` on Apple Silicon, macOS 27.3, an output with one stream and no microphone:

| Step | Result |
|---|---|
| Tone heard through the listening tap | Within 0.1 s of starting |
| Muting tap built and the tone re-rendered at 20% | Level reaching the tap 0.050, the same as the tone played |
| Release and teardown | No temporary devices left |

This shows that capture and the two-tap switch work. The check cannot measure what reached the speakers, so the listener confirmed it: the tone got quieter, meaning the original was muted and the quieter copy played.

## 3. Open

| Severity | Item |
|---|---|
| High | **A screen share from a browser is not detected.** Use ⌃⌥⌘P. The helper list has not been checked against current Zoom, Teams or Webex |
| Medium | **Per-app volume** has been run by the test-tone check (below) and through the module on a separate player (`--grant-check`), not from the panel. Device switching, sleep and wake, and real apps with helper processes are unverified |
| Medium | Setup before listening took 3.3 s in the live run and 0.2 s without starting IO. The cause is not known (the permission prompt is one candidate). The engine is built on the main thread, so the panel could stall |
| Medium | The microphone-stream exclusion has not run on real hardware: the output tested has no input streams |
| Medium | Clipboard content is read on the main thread. A slow provider can stall the panel (not input) |
| Medium | The secret filter catches labelled credentials only |
| Medium | Carbon usually lets two apps register the same shortcut, so Boopnook beside Vorssaint or Rectangle may run both actions |
| Low | AirPlay outputs and outputs with several streams have no per-app volume |
| Medium | An ad hoc build loses its permissions at every rebuild. Naming a certificate in `.signing-identity` (one SHA-1 or name, kept out of git) ends that: two different builds carry the same designated requirement and satisfy each other's. A grant given to one build was honoured by the next, with no prompt (audio recording, 2026-12-30). The certificate's name, which can include an email address, is readable in every build signed with it |
| Medium | The real calendar has been read (`--grant-check`), but no countdown or Join seen for a real meeting. Nor have the mirror, sending by AirDrop, open at login, the brightness keys themselves or a headphone connection been tried |
| Low | Brightness is read through DisplayServices, a private framework, looked up at run time. If Apple removes it, only the brightness message goes |
| Low | A web page can offer a `boopnook://` link. Links can start a timer or scene, add a to-do (200 characters), play with the pet or open a page; none reads, deletes, sends or takes a file |
| Low | Meeting links come from other people's invitations. Only https links to known call services are offered, and they are checked again when clicked |
| Low | No interface for excluded apps |
| Unverified | Event tap and window moves with a real Accessibility grant; Developer ID signing and notarisation; the x86_64 slice on Intel |

**Idle measurement** (ad hoc release build, Apple Silicon, macOS 27.3, fourteen modules on with window snapping waiting for Accessibility, pet out): 0.30 s of CPU over 45 s, 25 MB footprint (42 MB peak). One run, so indicative only; the pet walks more in some minutes than others.

**Live check** (`--live-check`, 2026-12-30, macOS 27.3): every feature that needs no permission used through the app's own wiring, with what macOS reports read back. It uses made-up settings and a pasteboard of its own. If something is playing it leaves mute and the output alone. macOS writes "-close should not be called…" to the log at quit: AppKit closing its own popover window, not Boopnook.

With Today, reminders and outputs added (2026-12-30, seventeen modules, pet out): 0.13 s of CPU over 30 s and 36 MB after a normal start. Opening the panel or Settings raises memory to 50 to 60 MB, most of it freed space the allocator keeps (14 MB live, no leaks).

**Island motion** (debug build, scripted run over every state): 99% of main-thread ticks within 10 to 20 ms. Opening the island and first turning to the Jump page stalled for 75 to 165 ms, measured while other work held the load average above 18, so treat both numbers as rough and re-measure on a quiet machine. Frames for checking appearance come from the window server, because drawing the view into a bitmap shows some symbols as black.

**Roaming pet** (debug build, real screen): walking costs Boopnook under 1% of one core (`--pet-walk`, `--pet-check`); a ball game draws 60 frames a second at about 9% while it lasts (`--pet-games`). The window server was the larger cost: an always-moving pet with a soft shadow and masked gradients took 30 to 36% of a core of it. Painted shading, short bursts for a sitting pet and freezing it when you are away brought that down; one controlled run had always-on animation at about +13% over a frozen pet, and later runs were too noisy from other windows to resolve the few percent left (`--pet-compare`). Of the newer games (`--pet-tricks`), only the bubbles draw every frame: about 5% of a core for the 16 seconds they last. Box, bath and skateboard are moved by Core Animation and cost Boopnook under 1%. What they cost the window server has not been measured.

These checks need an awake display: when it sleeps, as it soon does behind the lock screen, the pet's clock stops and later steps fail. Each report says whether the display was awake and the screen locked. The climbing part of `--pet-games` holds the pet still first: left to itself it hops down one time in six, which failed the check now and then. Run `--pet-check` alone, since another check's pet can stand on the spot it clicks.

**Private now-playing service** (chosen by the project owner over public interfaces only). `Helpers/rim_media.m` runs inside `/usr/bin/perl` to reach MediaRemote, which since macOS 15.4 answers only Apple's programs. Risks: Apple can close it without notice; symbols may change; it rules out the Mac App Store; a hardened-runtime build has not been tried. The helper is Boopnook's own code, started with an empty environment, and ends when Boopnook's pipe closes. Measured on macOS 27.3: no measurable CPU, 6 MB.

**What Boopnook now reads and sends** (added with Now Playing sources, Jump Back In and the pet):

- From that service: the current app, title, artist, length, position, play state and cover, whatever is playing, while Now Playing is on. Nothing is stored or sent.
- How long since the last key, click, scroll or pointer move, every 30 s while the pet or reminders are on. A number of seconds only; no permission is involved.
- With **Calendar** on and allowed: events of the coming day, kept in memory. Title, times and the call link; the notes and place are searched for that link only.
- To-dos and the note, in `~/Library/Application Support/Boopnook/daybook.json` (mode 0600). A file that cannot be read is set aside, not overwritten.
- When the sound output changes to a wireless one: `system_profiler SPBluetoothDataType`, once, for that device's battery.
- The camera only while the mirror is open; there is no output to record from.
- With **Tell Me When Claude's Done** on, every 5 s: the names and dates of records under `~/.claude/projects`; for those written in the last 10 minutes, the working folder from the start and the last 128 KB, from which only who spoke last and the stop reason are used.
- Browser tabs (fallback only): only while that browser is making sound, only tabs on YouTube, Spotify web and SoundCloud, filtered inside the browser. macOS asks first. Private windows are not told apart.
- Session records under `~/.claude/projects` and `~/.codex/sessions`: names, dates, and the first 200 KB of the newest few, from which only the working folder is kept.
- **Resume** writes a short shell script to the temporary folder and opens it in Terminal. The folder is quoted and the session id must be a UUID.
- Network: covers from `i.ytimg.com` and Spotify's `scdn.co` hosts, without cookies. Nothing else is sent.

## 4. Sandbox, Gatekeeper and notarisation

**Why Boopnook ships unsandboxed.** The App Sandbox is required for the Mac App Store, not for Developer ID distribution. These features conflict with it:

| Feature | Under the sandbox |
|---|---|
| Moving other apps' windows (Accessibility) | Not available |
| Event taps that modify input | Not available (listen-only taps are possible with Input Monitoring) |
| Running `brew`, inspecting `~/Library` for leftovers | Blocked by the container |
| Private frameworks and helper processes | Not acceptable or restricted |

**What notarisation needs instead:** a Developer ID Application signature, the hardened runtime, a secure timestamp, and a successful `notarytool` run. `scripts/build.sh --sign "Developer ID Application: …" --notarize <profile>` does all of these; it has not been run.

**What the hardened runtime still requires:** an entitlement for each protected resource (Boopnook declares calendars, the camera and Apple events) plus the usage strings in `Info.plist`. Whether audio process taps also need `com.apple.security.device.audio-input` under the hardened runtime has **not been verified** (QA 6.1).

**The trade-off.** Without a sandbox, a compromised Boopnook has everything the user has, plus any grants. Keep private APIs, subprocesses and network listeners to a minimum, and never add a root helper casually.

**Gatekeeper in practice**

- An ad hoc or self-signed build is rejected (`spctl -a` says `rejected`, confirmed here). A downloaded copy needs System Settings → Privacy & Security → **Open Anyway**.
- The music helper still loads into `perl` when marked as downloaded (tried on macOS 27.3). Opening a really downloaded copy through **Open Anyway** has not been tried.
- A shared copy run with no saved settings asked for no permission and made no network connection in 12 s (2026-12-31).
- A quarantined app run from Downloads may be translocated to a random path.
- Permission grants follow the signature. An ad hoc signature changes every build, so grants are lost; a stable identity keeps them.
