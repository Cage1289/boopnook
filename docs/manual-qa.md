# Manual QA checks

None of these have been run by hand. Record Mac model, macOS version and display setup with each result.

## 0. Setup

1. Make a stable signing identity once, so grants survive rebuilds: Keychain Access → Certificate Assistant → Create a Certificate → name `Boopnook Dev`, type **Code Signing**.
2. `scripts/test.sh` must pass.
3. `scripts/build.sh --sign "Boopnook Dev" && open build/Boopnook.app`
4. No permission prompt appears at first launch. Clipboard, Window Snapper, Per-app Volume and Drop are off.

## 1. Panel, modules and permissions

| # | Do | Expect |
|---|---|---|
| 1.1 | Click the menu bar icon, click elsewhere, click the icon twice | Opens, closes, opens, closes; never flickers back open |
| 1.2 | Turn on **Window Snapper** without Accessibility | System prompt and the Accessibility list; the row says what is needed, with **Allow…**, which opens the list and shows Boopnook in Finder every time |
| 1.3 | Grant it, wait 3 s | Row clears and the Windows section appears, without a relaunch |
| 1.4 | Turn every feature off and on ten times | No duplicate islands or shortcuts; memory settles |
| 1.5 | Turn everything off, wait 2 minutes | CPU 0.0%; no island |
| 1.6 | Pick each accent colour, relaunch | Panel and island follow; choice is remembered |

## 2. Scenes, focus, keep awake

| # | Do | Expect |
|---|---|---|
| 2.1 | Click **Deep Work** | Timer in the island with the rim filling; `pmset -g assertions` shows Boopnook holding the display |
| 2.2 | Click it again | Timer and assertion both gone |
| 2.3 | Click **Present** | Island disappears; panel says clipboard and shelf are hidden |
| 2.4 | Start **Breather** and wait 5 minutes | "Focus session done"; the chip deselects |
| 2.5 | Start a 25-minute session, sleep 30 minutes, wake | Session has ended |

## 3. Windows and event tap

| # | Do | Expect |
|---|---|---|
| 3.1 | Each panel zone, with another app's window in front | That window moves; thirds meet without gaps |
| 3.2 | Snap twice, then the put-back button or ⌃⌥↓ | Original position and size |
| 3.3 | Drag a window to the left, right and top edges | Left half, right half, fill |
| 3.4 | Drag a **file** from Finder to each edge | The Finder window does not move |
| 3.5 | `kill -STOP $(pgrep -x Boopnook)`, type and click for 30 s, then `kill -CONT $(pgrep -x Boopnook)` | Input never stalls; 3.3 works again within 30 s |
| 3.6 | **Remove** Boopnook from Accessibility while the snapper is on | Keyboard and mouse keep working; "Needs Accessibility" within 2 s |

## 4. Displays

Run with a notched MacBook and an external monitor, then on a notchless Mac.

| # | Arrangement | Expect |
|---|---|---|
| 4.1 | Monitor left of, right of, above and below | Snapping keeps the window on its own display, inside the menu bar and Dock |
| 4.2 | Monitor **above** | Island stays on the notch; the shared edge does not snap; the lower display's side edges snap at the very top row |
| 4.3 | Lid closed, then opened | Island moves to the monitor and back |
| 4.4 | Unplug and replug five times | One island, correctly placed |
| 4.5 | Notchless display | Centred virtual notch with a thin accent thread |
| 4.6 | Change scaling; auto-hide the menu bar | Island stays centred and flush |

## 5. Clipboard, shelf, privacy

| # | Do | Expect |
|---|---|---|
| 5.1 | Turn on Clipboard Vault | Earlier copies are not listed |
| 5.2 | Copy passwords from Passwords, 1Password, Bitwarden and a browser extension | None listed |
| 5.3 | Copy in a password manager and ⌘⇥ away at once, five times | None listed |
| 5.4 | `printf 'export API_KEY=abcd1234efgh' \| pbcopy`, then `printf 'max_tokens = 4000' \| pbcopy` | Only the second is listed |
| 5.5 | Run the command below | `hunter2hunter2` not listed |
| 5.6 | Pin an item, copy 100 more things | Pinned item remains |
| 5.7 | Turn on link cleaning, copy `https://example.com/?utm_source=a&id=1`, then `https://example.com/?token=x&utm_source=a` | First is cleaned; second is untouched |
| 5.8 | Drop files and a folder on the menu bar icon; drag one out of the panel | Listed; drag delivers the file |
| 5.8a | Press ⌃⌥⌘V, type a few letters, use ↑↓, ↩; open again and press a number, then escape | Opens over the current app; filters; copies the chosen item; closes and leaves that app in front |
| 5.9 | Mirror displays; share in Zoom, Teams and Webex apps | Island hides and panel content is withheld. **Record any app where it is not** |
| 5.10 | Share from Google Meet in a browser | **Known gap:** nothing hides |
| 5.11 | Launch Boopnook during a share | The island never flashes into view |

```sh
swift -e 'import AppKit; let p = NSPasteboard.general; p.clearContents(); p.setString("hunter2hunter2", forType: .string); p.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))'
```

## 6. Per-app volume (6.1 passed once on 2026-12-25, ad hoc build; the rest not run)

Start with the volume low. Quitting Boopnook always returns every app to normal.

| # | Do | Expect |
|---|---|---|
| 6.1 | `open -n build/Boopnook.app --args --audio-check /tmp/rim-live.txt --live`, allow the prompt, run it again. Repeat with a Developer ID hardened build | `audio check passed`; you hear a quiet tone drop much lower for about 3 s and return |
| 6.2 | Turn on Per-app Volume, play music, drag its slider to 30% | That app only gets quieter within half a second |
| 6.3 | Before granting permission, drag a slider | The app keeps playing normally; the row says "Waiting to hear it" |
| 6.4 | Drag to 0%, 100%, 200% | Silent; normal; louder without harsh clipping; no clicks while dragging |
| 6.5 | Pause 2 s, resume; pause 30 s, resume | No jump after the short pause; a brief one is acceptable after the long pause |
| 6.6 | With an app at 30%, quit Boopnook; then repeat with `kill -9` | App returns to full volume, never stays muted |
| 6.7 | Connect and disconnect AirPods, USB and HDMI audio while playing | Follows within 1 s; no silence, doubling or howl |
| 6.8 | Use a USB headset with a microphone | No microphone indicator; you never hear yourself |
| 6.9 | Start a call on Bluetooth headphones (they change format) | Level re-applies; no distortion |
| 6.10 | Sleep 5 minutes while playing, wake | Level restored within 3 s |
| 6.11 | Share audio on a Discord or Teams call | Row says "Left alone"; no echo |
| 6.12 | Select a Multi-Output or virtual device (BlackHole) or AirPlay | No tap; no feedback |
| 6.13 | Play from Chrome, Safari and Spotify at once, adjust each | Three rows with sensible names, independent levels |

## 7. Island, battery, now playing, drop

| # | Do | Expect |
|---|---|---|
| 7.0N | Look at the island at rest, with music and with a timer, over a light and a dark wallpaper | It reads as part of the notch; only a hairline shows, in the cover's or theme's colour; no glow, no gap at the top corners |
| 7.0a | Move the pointer toward the notch, onto it, then away | Eyes, then open after about 0.2 s, then closed about 0.5 s after leaving; no flicker at the edges |
| 7.0b | Flick the pointer to the very top of the screen at the notch | Opens |
| 7.0c | With the island closed and open, click things just beside and below it | The click reaches the app behind |
| 7.0d | Click the island; move away; then click elsewhere, or press escape | Stays open with a pin; then closes |
| 7.0e | Visit each tab | The highlight glides; no blank frame, clipping or stutter |
| 7.0f | Drag a file from Finder to the notch, drop it, drag it out again | Opens on the Shelf; the file is listed and can be dragged out |
| 7.0g | Drag a volume slider past the island's edge | Stays open until the button is released |
| 7.0h | With music playing, press play, pause and skip on the island | macOS asks once to control the player; the buttons then work |
| 7.0i | Watch it over a full-screen app and on each Space | Stays at the notch; closes when the Space changes |
| 7.0j | Start a song in Music **before** launching Boopnook | It appears within a second or two, after macOS asks once |
| 7.0k | Play a YouTube video in Safari, then a second tab with another | Title and thumbnail after permission; a peek when the video changes; "Safari" when it cannot tell which tab |
| 7.0l | Refuse the Safari permission | The island shows "Safari" and does not ask again until relaunch |
| 7.0m | With music playing, start a 25-minute focus session | A bubble pulls away with the minutes; clicking it opens the island |
| 7.0n | Drag the progress bar in Music's player | The song moves; the bar and times agree with Music |
| 7.0o | Pick each pet; click it; leave Boopnook alone after 11 pm | The island changes at once; hearts; the pet sleeps |
| 7.0p | Turn on Jump Back In; switch between apps; click one | Listed newest first; clicking brings it forward |
| 7.0q | Press **Resume** on a session | Terminal opens in that folder with that conversation |
| 7.0r | Launch Boopnook and watch for a few minutes | The pet drops from the notch onto the Dock, says hello once, then walks, runs, grooms, stretches, yawns, rolls, dances, naps, and sometimes climbs a window |
| 7.0G | Click it; try Ball, then throw the ball yourself | It chases and bats it; the ball follows your hand and flies when let go |
| 7.0H | Go through all four pages of its menu | Each does what it says and ends by itself; the menu opens on the page you left |
| 7.0O | Bubbles: click some; click between them | They pop with a splash; a click between them reaches the app behind |
| 7.0P | Hide & seek: find it; the next time leave it hidden | It jumps out and dances; it gives itself up after four places |
| 7.0Q | High five: click the raised paw | Stars and a spin, and no menu |
| 7.0R | Ask for a flip while it sits on a window | It lands back on the window |
| 7.0J | In the panel, choose each theme, then open the island and the clipboard history | All three follow at once; text stays readable; the popover's arrow matches |
| 7.0K | Choose each friend and outfit, then let the pet out | The same pet in the same outfit in the panel, the notch and on screen |
| 7.0L | Click the pet in the panel's landscape | Hearts and a trick, then it sits again |
| 7.0M | Finish a focus session; again while mirroring; again with Reduce Motion | Confetti from the notch; none; none |
| 7.0I | While it sits on a window: move it, minimise it, switch Space, go full screen | It rides along, then drops; never left floating |
| 7.0s | Click the pet; choose each thing it offers | Hearts; focus starts and stops; Mac stays awake; history opens; **Go home** flies it to the notch and switches roaming off |
| 7.0t | Pick it up, carry it across both screens, flick it | Dangles, falls, bounces, lands; never ends up off screen |
| 7.0u | Drag a file from Finder onto it | It holds the paper, says it is on the shelf, and it is |
| 7.0v | Click the desktop and windows just beside the pet | Clicks reach what is underneath |
| 7.0w | Put the Dock on a side, hide it, change resolution | The pet stays on the floor of the screen with the notch |
| 7.0x | Watch over a full-screen app; start mirroring | Not shown over full screen; gone while sharing |
| 7.0y | Turn on **Tell Me When Claude's Done**; give Claude a long task and look away | One message when it ends, naming the project |
| 7.0z | Start a song in Safari **after** Boopnook is running | The island shows it within a second or two |
| 7.0A | Pause a song in the Safari page | Within about 10 s the island shows it paused; 8 s later the notch is clear; hovering still offers it |
| 7.0B | Press play, pause, next, back and drag the bar in the island for a Safari song | The page obeys with no permission asked; the button flips at once; the cover shows |
| 7.0D | Pause in the Safari page itself | The island shows paused within a second |
| 7.0E | Quit Boopnook; look for `perl` in Activity Monitor | No helper left behind |
| 7.0F | Rename `librimmedia.dylib` inside the app, relaunch | The old ways take over: tab titles and app names |
| 7.0C | Pause in the island, wait a minute, press play | The same song resumes (not Music launching) |
| 7.1 | Change volume; switch output and change again | Boopnook fills to the level; gone after about 2 s |
| 7.2 | Plug and unplug power | Charging / battery message with the level round the rim |
| 7.3 | Play, pause, skip and quit in Music and Spotify | Island and panel follow |
| 7.4 | On the Sound page, click a Multi-Output Device; move an app's slider | The sound moves; the page says app volumes cannot be set there |

### Today, settings and the rest

| # | Do | Expect |
|---|---|---|
| 7.5 | Turn on **Calendar**, allow it, make an event 11 minutes away with a Zoom link | It is under Up next with **Join**; from 10 minutes the notch counts down; a minute before, it peeks out with **Join**, and the pet offers it too |
| 7.6 | Move that event, then delete it | The countdown follows, then goes |
| 7.7 | In a text editor press ⌃⌥⌘T, type a to-do, Return, escape, type on | The to-do is kept; the rest lands in the editor |
| 7.8 | Write a note, quit Boopnook, open it again | The note is there |
| 7.9 | Press the brightness keys; sit while the room darkens | A message for the keys only |
| 7.10 | Connect AirPods | Name and battery; again only when they next connect |
| 7.11 | Sound page with two outputs: click the other | Sound moves; volume keys now show that output |
| 7.12 | Mute | "Muted" |
| 7.13 | Home, camera button | macOS asks once; then you, mirrored. The green light goes out when the page is left |
| 7.14 | Shelf: drag a file to Finder; drag one and let go over nothing; AirDrop | Copied and off the shelf; still on it; the AirDrop window opens |
| 7.15 | Settings: open at login, log out and in | Boopnook is there. Put the app in Applications first |
| 7.16 | Settings: choose another display, unplug it | The island moves there, and back |
| 7.17 | In Shortcuts, **Open URLs** with `boopnook://focus/25` | A session starts |
| 7.18 | Reduce Motion on, open the island | It changes size without bouncing |

## 8. Distribution

| # | Do | Expect |
|---|---|---|
| 8.1 | `scripts/build.sh --release --universal --sign "Developer ID Application: …" --notarize <profile>` | Notarisation accepted, ticket stapled |
| 8.2 | `spctl -a -vv -t exec build/Boopnook.app` | `accepted`, `source=Notarized Developer ID` |
| 8.3 | Download the zip on a second Mac and open it | Ordinary first-launch confirmation |
| 8.4 | Run `--snapshot` or `--audio-check` on a release build | Says they are debug only |
| 8.5 | Run on an Intel Mac, if supported | Sections 1 to 7 pass |
