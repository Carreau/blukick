# Blukick

A small macOS menu bar app that keeps chosen Bluetooth headsets **paired but
disconnected** from the Mac.

macOS reconnects paired audio devices on its own. With a multipoint headset
that means the Mac grabs the audio from your phone, and when you walk away
from the Mac the headset complains about the lost link. Blukick disconnects
the headsets you tick as soon as they connect, so they stay free for the phone
but are still one click away on the Mac.

## Build and run

Requires macOS 13+ and Xcode (Swift 5.10+). No dependencies.

```sh
./build.sh                 # produces build/Blukick.app (ad-hoc signed)
open build/Blukick.app
cp -r build/Blukick.app /Applications/   # optional, recommended for Launch at Login
```

On first launch macOS asks for Bluetooth permission. Because the app is
ad-hoc signed, a rebuild changes its signature and macOS may ask again.

## Menu

- **Device list**: every paired device; tick the ones to keep disconnected.
- **Connect … Now** (one per ticked device): connects it and leaves it alone
  until it next disconnects, then guards it again. While connected this way
  the item reads **Disconnect …**.
- **Pause (allow connections)**: stop guarding everything; the icon greys out.
- **Recent (last 24h)**: read-only list of each connection of a ticked device
  and what happened: `✓` disconnected, `✗` still connected after 3 tries or
  could not connect, `–` allowed (paused) or connected on request. Kept across
  relaunches.
- **Show Log**: opens `~/Library/Logs/Blukick.log`.
- **Launch at Login**, **Quit**.

## How it works

- **Event-driven, not a polling loop.** Blukick registers for IOBluetooth
  connect notifications. When a ticked device connects it waits 1s (closing a
  link mid-setup is sometimes ignored), calls `closeConnection()`, and checks
  2s later whether the device actually dropped, retrying up to 3 times. Success
  is judged by the device state, not the return code, since some headsets
  bounce straight back.
- **Safety nets:** a sweep every 15s and 5s after wake catches connections a
  notification missed.
- **Launch order:** the first IOBluetooth call initialises a coordinator that
  blocks until the main loop runs, so calling it on the main thread during
  launch hangs the app (no icon, nothing logged). Blukick makes that first call
  from a background thread, then registers for notifications on the main
  thread. Learned the hard way in a sibling project.

### Sleep

No app runs while the Mac is asleep. A sleeping Mac usually doesn't hold an
audio link; on wake, macOS reconnects and Blukick kicks the headset within a
few seconds. A connection made during a Power Nap dark wake may last until the
next sweep or real wake. Disabling Power Nap (`sudo pmset -a powernap 0`)
reduces those.

### Telling manual from automatic connections

macOS doesn't say who asked for a connection, so a click in the native
Bluetooth menu can't be told apart reliably from an auto-reconnect. Each
connection logs `incoming=true/false` (whether the headset initiated the link)
to find out whether that flag is a usable hint. Until then, use **Connect …
Now** or **Pause**.

## Development

```sh
swift test       # unit tests (Swift Testing)
./build.sh       # app bundle
```

The Bluetooth and AppKit code can't run in CI, so everything that can be
tested without hardware (history, retry policy, formatting) lives in
`BlukickCore` and is covered by `Tests/`.

CI (GitHub Actions):

- **CI**: `swift test` and `./build.sh` on macOS for every push to `main` and
  every pull request.
- **zizmor**: static security audit of the workflows. Run it locally with
  `zizmor --persona pedantic .`.
- **Dependabot**: weekly grouped updates of the workflows' actions, with a
  7-day cooldown before adopting a new release.

Workflows pin actions to full commit SHAs, start from `permissions: {}` and
grant each job only `contents: read`, and check out without persisting
credentials.

## Layout

```
Sources/Blukick/          the app (needs Bluetooth and AppKit)
  main.swift              app delegate: watching, disconnecting, menu
  Log.swift               file logger
Sources/BlukickCore/      pure logic, unit tested
  History.swift           last-24h connection history
  Policy.swift            retry policy, address and error-code formatting
Tests/BlukickCoreTests/   tests for BlukickCore
Resources/Info.plist
build.sh                  builds the .app bundle
.github/                  CI, zizmor and Dependabot configuration
```

## License

MIT, see [LICENSE](LICENSE).
