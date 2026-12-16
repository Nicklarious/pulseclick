# PulseClick

Native macOS auto clicker (Swift + SwiftUI). App Sandbox stays off so it can post mouse clicks.

- Rate cap of **200 clicks per second**
- **Fn / Globe** always stops, even when another app is focused
- **Press U twice** starts and stops
- **Scripts** with click, wait, repeat, loop, burst, and fixed points
- Dedicated high-priority click thread (not a UI `Timer`)

Some games and workplaces treat auto clickers as cheating or a policy violation. Check the rules first.

## Build

Command Line Tools are enough:

```bash
./build.sh
open build/PulseClick.app
```

The script writes `build/PulseClick.app` and ad-hoc signs it with bundle id `com.pulseclick.app`. It does not install anywhere else.

If Gatekeeper blocks the app (it is ad-hoc signed, not notarized):

```bash
xattr -cr build/PulseClick.app
open build/PulseClick.app
```

## Run

1. Open `build/PulseClick.app`.
2. Allow **Privacy & Security → Accessibility**. The app’s Info.plist includes the required privacy purpose strings. Without those, macOS ignores the request and PulseClick never appears in the list.
3. Turn PulseClick on in that list. The app header shows **Allowed** once it has permission.
4. If the header still says **Needs Accessibility**, quit completely (**Cmd-Q**) and open it again.
5. Move the cursor where you want clicks and press **Start** or press **U** twice.
6. Press **Fn** to stop.

## Scripts

Scripts live in `~/Library/Application Support/PulseClick/Scripts/` as `.click` files. Example scripts in this folder are copied into the app bundle at build time.

```
name "Follow cursor"
cps 40
button left
follow-cursor

loop
  click
endloop
```

```
name "Two points"
cps 12
repeat 40
  click 300 300
  wait 150
  click 700 420
  wait 150
endrepeat
```

`cps` cannot exceed 200. Press Fn at any time to abort a running script. Many apps drop clicks past ~100 CPS.

Coordinates are Quartz-style: origin at the top-left of the main display. Use **Pick Point** on the Clicker tab to read a position.

## License

MIT. Copyright (c) 2026 Nicklarious. See [LICENSE](LICENSE).

## See also

- [PulseReplay](https://github.com/Nicklarious/pulsereplay) — record and play back keys and mouse
- [FrameLock](https://github.com/Nicklarious/framelock) — cap the whole Mac’s frame rate
