# Boopnook

A small macOS 14+ utility that lives in two places: a menu bar **panel** and an **island** around the notch. The island is drawn to look like part of the Mac: solid black, continuous corners, and an edge no more than a hair wide.

**[See it move](https://boopnook.pages.dev)** · macOS 14 or later · no account, no tracking

## Install

There are two ways. Building it yourself takes a few minutes, and macOS does not stop an app that was built on the same Mac.

### Build it yourself

You need [Xcode](https://apps.apple.com/app/xcode/id497799835), which is free, opened once so that it finishes setting up. Apple's smaller command line tools are not enough: they leave out a part of SwiftUI. It is built and tested with Swift 6.4.

```sh
git clone https://github.com/Cage1289/boopnook.git
cd boopnook
scripts/build.sh --release --toolchain swiftc
cp -R build/Boopnook.app /Applications/
open /Applications/Boopnook.app
```

There are no packages to fetch: everything it is built from is in this repository and in macOS.

### Download it

Get the zip from [boopnook.pages.dev](https://boopnook.pages.dev), where its checksum is too.

1. Unzip `Boopnook-<version>.zip` and move **Boopnook** to Applications.
2. Open it. macOS stops it the first time, because this build is not notarized by Apple.
3. Go to System Settings → Privacy & Security, scroll down and press **Open Anyway**.

Needs macOS 14 or later, Apple silicon or Intel. After an update, macOS may ask for Boopnook's permissions again.

## Privacy

Boopnook has no account, no analytics and no server. It goes online for one thing: the cover of what is playing, when macOS does not supply it, from YouTube's or Spotify's picture servers. Those servers then see your address and which cover was asked for.

- **Kept on your Mac:** settings, and your to-dos and note in `~/Library/Application Support/Boopnook`.
- **Kept only while Boopnook runs:** copied text, meetings and song names.
- **Off until you turn them on:** the calendar, clipboard history, Jump Back In, Claude alerts and window snapping. macOS asks before Boopnook can use the calendar, the camera, other apps' sound or other apps' windows.

[The audit](docs/audit.md) lists everything Boopnook reads.

## Working on it

The code still uses the name it started with, Rim.

```sh
scripts/build.sh                    # build/Boopnook.app, debug, ad hoc signed
open build/Boopnook.app                  # click its icon in the menu bar
scripts/test.sh                     # tests, swiftc parity build, self-test
scripts/build.sh --release --universal
scripts/build.sh --share            # a zip for other people, checked for your name, email and folders
```

`scripts/build.sh --help` lists signing and notarisation options. To keep macOS permissions between builds, put a certificate from `security find-identity -v -p codesigning` in `.signing-identity`. Debug builds also have:

```sh
build/Boopnook.app/Contents/MacOS/Boopnook --snapshot panel.png --scene panel --accent ember
build/Boopnook.app/Contents/MacOS/Boopnook --look-sheet sheets/               # the panel and island in every theme, from real windows
build/Boopnook.app/Contents/MacOS/Boopnook --pet-sheet sheets/ --only fox,panda,sit,walk,crown   # pets, poses and outfits
build/Boopnook.app/Contents/MacOS/Boopnook --pet-tricks out/                 # a minute of games and tricks on this screen, clicked and checked
build/Boopnook.app/Contents/MacOS/Boopnook --today-check out/                # types a to-do and a note into the real island (takes the keyboard for 7 s)
build/Boopnook.app/Contents/MacOS/Boopnook --live-check out/                 # 20 s: uses each feature on this Mac; briefly changes volume, mute, brightness and output, and puts them back
build/Boopnook.app/Contents/MacOS/Boopnook --smoke report.txt                # opens the panel, history, settings and welcome, then quits
build/Boopnook.app/Contents/MacOS/Boopnook --film frames/                    # plays the island off screen, saving every frame
build/Boopnook.app/Contents/MacOS/Boopnook --film timing/ --time-only        # times the same run on screen, all but invisible
build/Boopnook.app/Contents/MacOS/Boopnook --audio-check report.txt          # silent, no permission
open -n build/Boopnook.app --args --audio-check /tmp/rim-live.txt --live  # asks for audio recording, plays a quiet tone that drops and returns
```

## The island

It continues the notch in the same black. A hairline fades in down its sides so that it still has an edge on a dark wallpaper; it takes the cover's colour while music plays and the theme's while a timer runs. Progress shows in rings and bars inside, never round the outline. It becomes what you need:

| You | It |
|---|---|
| Do nothing | Your pet is out on your screen (see below). If it is not roaming it sits in a small wing; with "Just eyes" the island stays notch-sized |
| Play music | Cover on one side, a waveform on the other, in the cover's colour |
| Run a focus session beside music | The timer pulls away into its own bubble |
| Bring the pointer near | The pet climbs down and watches it, in headphones if something is playing |
| Click the pet | Hearts |
| Rest on it | Opens after about a fifth of a second: **Home** (a player while something plays), **Today**, **Jump**, **Sound**, **Shelf** and **Clips**. With a meeting close it opens on Today |
| Click it | Stays open until you click elsewhere or press escape |
| Change volume, mute, brightness or power, or a track changes | Peeks out briefly with it |
| Put headphones on | Their name and battery |
| Have a meeting in 10 minutes | Counts down in the notch; a minute before, peeks out with **Join** |
| Drag a file onto it | Opens the Shelf to take it |

Everything around the island lets clicks through. With Reduce Motion on it changes size quickly and without a bounce.

### Today

⌃⌥⌘T opens it ready to type, and escape hands the keyboard back.

- **Up next:** your next three events in the coming day, with **Join** for Zoom, Meet, Teams, Webex and other known call links. Off until you turn it on, because macOS asks to share your calendar.
- **To-dos:** type, Return, tick. Finished ones sink, and are gone the next day. Clearing the list gets confetti.
- **Note:** one scrap of paper that is there next time.

To-dos and the note are kept in `~/Library/Application Support/Boopnook/daybook.json`, readable only by you. Neither shows while you share your screen.

### Also on the island

- **Sound** has a row of outputs when there is more than one: click to move the sound there. It shows three, headphones first. On outputs macOS cannot adjust per app, such as a Multi-Output Device, the page says so.
- The **player** skips back and forward 10 seconds.
- The **mirror** (camera button on Home) shows you the camera before a call. The camera runs only while you look, and nothing is recorded.
- The **Shelf** sends its files by **AirDrop**. A file dragged off it is copied, then leaves the shelf (a setting).

## Friends, outfits and themes

The panel opens on a little landscape with your pet standing in it. Click the pet and it does a trick, a different one each time. Under it are three pages:

| Page | Choices |
|---|---|
| Friends | Mochi the cat, Biscuit the dog, Pudding the bunny, Maple the fox, Dumpling the panda, Peanut the hamster, Bubbles the axolotl, or just the eyes |
| Outfits | Just fur, bow, flowers, crown, glasses, beanie, party hat, scarf. They take the theme's colours and are worn everywhere, roaming included |
| Themes | Night: Aurora (stars), Ember (sparks), Lagoon (bubbles), Lullaby (stars), Graphite (nothing moves). Day: Sakura (petals), Matcha (leaves), Honey (hearts), Cotton Candy (clouds), Snow Day (snow) |

A theme changes the panel, the clipboard history, the pet's bubble, its toys and paw prints, and the open island. The island at rest stays black, to go on being part of the notch. Finishing a focus session drops confetti from the notch, except while you share your screen. Confetti, paw prints and drifting things hold back when Reduce Motion is on.

## Your pet

It hops out of the notch and lives along the top of the Dock. On its own it walks, runs, waves, grooms, stretches, yawns into a nap, scratches, rolls over, dances, spins, flips, sings and hops, and now and then jumps up onto a window, sits on top, rides along if the window moves and drops if it closes. Every eight minutes or so it finds something to play with: a butterfly, a box, bubbles, its skateboard or a cup of cocoa. Music puts its headphones on. It leaves paw prints that fade behind it, and sometimes a thought pops up over its head.

Click it for hearts and its menu, which has four pages and remembers the one you were on:

| Play | What happens |
|---|---|
| Ball | A ball drops in (yarn for the cat). It runs after it and bats it about, five swats. You can pick the ball up and throw it |
| Butterfly | One flutters across; it chases and pounces |
| Bubbles | Ten soap bubbles drift up. It jumps to pop them, and you can click them too |
| Box | It climbs into a cardboard box, ducks, peeks and pops up |
| Hide & seek | It vanishes and looks out from below the edge somewhere else. Click it to find it. After four places it gives itself up |
| Skate | Off to the far end on a skateboard, and a twirl |

| Care | What happens |
|---|---|
| Treat | Its favourite falls (fish, bone, carrot, strawberry, bamboo or a sunflower seed); it runs over and eats it |
| Cocoa | A mug with marshmallows, held in both paws |
| Bath | A tub, foam and a rubber duck, then a good shake |
| Brush | It leans into it, and shines after |
| Cuddle | It hugs a heart |
| Nap | Cushion and blanket, until you want it |

| Tricks | What happens |
|---|---|
| Dance, Spin, Flip, Sing | As they say; a flip lands back where it stood, window tops included |
| High five | It holds up a paw. Click it to meet it |
| One of its own | Cat: kneads a cushion. Dog: digs a hole. Bunny: a binky. Fox: dives into snow. Panda: a sneeze that surprises it. Hamster: its wheel. Axolotl: blows bubbles |

**Help** starts or stops a 25-minute focus session, keeps the Mac awake, opens the clipboard history, and has it follow your pointer, climb onto the front window or go home.

| You | It |
|---|---|
| Pick it up | Dangles and kicks. Let go and it falls; flick it and it flies, bounces and lands |
| Drop a file on it | Takes it to the Shelf |
| Finish a focus session, or drop to 20% battery | It says so |
| Leave the Mac for 3 minutes | It naps and holds still |

Faces, ears and outfits are drawn once (`PetFeatures.swift`) and used by the panel, the island and the roaming pet. Each roaming pet is a set of layers that Core Animation moves (`PetRig.swift`), and so is everything it holds, wears or sits in (`PetProps.swift`), so walking and tricks cost Boopnook next to nothing. A sitting pet moves in short bursts, a blink, a tail flick or a breath, because a movement that never stops keeps macOS redrawing. Climbing reads where windows are, never their names, and needs no permission.

### Friendship and reminders

Playing, caring, finishing focus sessions and ticking off to-dos bring you closer: New friends, Pals, Good friends, Best friends, Inseparable. A day counts only so far, so there is nothing to grind; a missed day is forgiven, and time away never loses you anything.

It can remind you to stretch (every 50 minutes, on), drink water or rest your eyes (both off). Reminders count only time at the Mac, wait for focus sessions, meetings and screen shares to end, and never come two at once. With no pet out, the island says them.

**Go home**, or the **Let … roam and play** switch in the panel, sends it back to the notch; the island then offers **Let … out**. It is hidden while you share your screen and stays off full-screen apps.

**Tell Me When Claude's Done** is a separate switch, off by default. When a Claude Code turn that ran for 20 seconds or more ends, the island and the pet say which project, with **Resume** (needs Jump Back In) or **Open Claude**. It reads the end of the session's record to see who spoke last and why they stopped, and keeps nothing else.

### What it can tell you is playing

Boopnook asks the Mac's own now-playing service, the one Control Centre uses. For any app or web page that tells macOS what it is playing, you get the title, artist, cover and progress, with play, pause, next, back and seek. A pause shows at once. No permission is needed.

That service is private, and since macOS 15.4 it answers only Apple's programs, so Boopnook loads a small library of its own (`Helpers/rim_media.m`) into `/usr/bin/perl` and talks to it over pipes. **Apple can close this in any update**, and an app doing it cannot go on the Mac App Store.

If the helper cannot run, or hears nothing while an app is plainly playing, Boopnook falls back to public interfaces:

| Source | What shows | How |
|---|---|---|
| Music, Spotify | Title, artist, cover, position; play, skip and seek | Their notices, and AppleScript |
| YouTube, YouTube Music, Spotify web or SoundCloud in Safari or Chrome | Title, and YouTube's thumbnail | AppleScript reads the tabs on those sites only |
| Any other app | Its name and icon | Core Audio reports who is making sound |

Controls for the last two rows press the Mac's media keys, which needs Accessibility.

A paused or stopped track stays beside the notch for 8 seconds, then tucks away; opening the island still offers it.

### Jump Back In

Off until you turn it on from the island's second page. It lists the apps you were in lately, the AI tools installed (Claude, ChatGPT, Cursor, Wispr Flow, Perplexity, Ollama, LM Studio, Gemini; Grok, and Gemini without its app, open on the web) and your newest Claude Code and Codex sessions. **Resume** opens Terminal and runs `claude --resume` in that project. To name a session's project Boopnook reads the start of its record and keeps only the folder. Nothing is saved.

## Settings, Shortcuts and links

The first launch opens a welcome: choose a friend and which of the optional features to start with. After that, **Settings** is behind the gear in the panel and in the icon's right-click menu: open at login, theme, which display has the island, every feature with a line on what it does, your friend and its reminders, and all shortcuts.

Boopnook answers `boopnook://` links, so Shortcuts (**Open URLs**), scripts and other launchers can drive it:

| Link | Does |
|---|---|
| `boopnook://focus/25`, `boopnook://focus/stop` | Starts or ends a focus session |
| `boopnook://scene/deep-work` (`present`, `breather`) | Starts or ends a scene |
| `boopnook://awake/on` (`off`, `toggle`) | Keeps the display awake |
| `boopnook://todo?text=Buy%20milk` | Adds a to-do |
| `boopnook://pet/ball` | Any game, treat or trick |
| `boopnook://open/today` (`home`, `jump`, `sound`, `shelf`, `clips`), `boopnook://settings` | Opens a page, or Settings |

Any web page can offer such a link too, so none of them reads, deletes or sends anything.

## What it does

| Feature | Notes | State |
|---|---|---|
| Scenes | **Deep Work** (25 min timer, display awake), **Present** (content hidden, display awake), **Breather** (5 min). One click applies, one click undoes | Checked live: `--live-check` |
| Roaming pet | See above. On by default | Checked by tests and live runs on a real screen: lands, clicks, pick-up, flick, clicks passing beside it, walk, ball, treat, butterfly, bubbles, box, hide and seek, skate, high five, flip, bath, follow, climbing a moving and closing window, home. The rest of the menu looked at in pictures. **Throwing the ball by hand and a file dragged from Finder not yet tried** |
| Themes and outfits | See above | Every theme, pet and outfit looked at in pictures of real windows. **Choosing them by hand in the panel not yet tried** |
| Claude's done alerts | See above. Off by default | Logic tested against fakes; the watcher reads this Mac's real records and a made-up one correctly, and a made-up session ending raises the message. **No real alert seen yet** |
| Island | See above. Spring motion; hairline outline in the cover's or theme's colour | Filmed from the real window; hover, click and drag not yet checked by hand |
| Today | See above | Typing, ticking, the note, escape and handing the keyboard back checked in the real island on this Mac. Meetings tested against a made-up calendar, and a real one read; **no countdown to a real meeting seen yet** |
| Brightness and headphone messages, output switcher | Brightness is read through a private Apple framework; without it, only that message is missing | Checked live by changing the brightness and moving the sound to two other outputs. **Not yet tried with the keys or headphones** |
| Mirror, AirDrop, open at login | See above | macOS says AirDrop will take a shelved file. **Not yet tried by hand** |
| Friendship and reminders | See above | Tested against fakes |
| Settings, welcome, links | See above | Looked at in pictures of real windows and opened by the smoke run; links checked live, one of them through macOS with the release build |
| Per-app volume | 0 to 200% per app, no virtual driver. Call and pro audio apps are left alone | Live test-tone check passed and was confirmed by ear; a separate player turned down and let go. **Not yet tried from the panel** |
| Now playing | See above | The private route checked live on macOS 27.3 against a test player: title, cover, pause, resume, seek, next. **Not yet seen by hand with Safari or Music.** The fallback is tested against fakes |
| Jump Back In | See above. Off by default | Lists real apps and sessions in the smoke run. **Resume not yet tried** |
| Window snapping | Halves, thirds, quarters, centre, fill, and put back. ⌃⌥← → ↩ C ↓, or drag to an edge | Needs Accessibility; not yet run with it |
| Clipboard | Recent and pinned copies, passwords left out, optional tracking removal. ⌃⌥⌘V opens a history you drive from the keyboard: type to search, ↑↓ or 1–9, ↩ to copy | Off by default. History checked by tests and the smoke run |
| Shelf | Drop files on the island or menu bar icon, drag them out again | Tested against fakes; dragging not yet checked by hand |
| Keep awake, battery, CPU | Panel tiles | Checked live against `pmset` |
| Hide while sharing | Mirroring and meeting-app helpers, plus ⌃⌥⌘P | Browser shares are not detected |
| Drop to Windows | Interface and state machine | **Transports are stubs**, so the app leaves it out |
| Homebrew and uninstaller | Builds commands and lists leftovers; runs and deletes nothing | No interface yet, so the app leaves it out |

On first launch only features that need no permission and record nothing are on.

## Layout

| Path | Contents |
|---|---|
| `Sources/RimRealtime` | The audio IO callback, in C |
| `Sources/RimCore` | Module registry, permission broker, event bus, state, event tap hub, shortcuts, geometry, clipboard and link rules |
| `Sources/RimModules` | Features and the panel's data, written against protocols |
| `Sources/RimSystem` | The only code that calls macOS services |
| `Sources/RimShells` | Panel, island, settings, history window, icon, snapshot and film tools |
| `site/` | The web page, with no libraries |
| `docs/` | [Audit](docs/audit.md), [manual QA](docs/manual-qa.md) |

## Adding a module

Conform to `RimModule` (static `id`, `title`, `requiredPermissions`, `estimatedIdleCost`; `start()`, `stop()`), take timers, shortcuts, taps and subscriptions through the `ModuleContext`, and register it in `Sources/Rim/Composition.swift`. Disabling a module releases the object and everything it took.

## Licence

[MIT](LICENSE): use it, change it and share it, in paid apps too, as long as the licence text goes along.

Two open-source projects were read before this was written, [Vorssaint](https://github.com/vorssaint/vorssaint-utils) (GPL-3.0-or-later) and [Veylit](https://github.com/code-savan/veylit) (MIT). No code was copied from either: this is independent code, not a legal clean room. The audio engine was written from Apple's headers and documentation.
