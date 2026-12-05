# Hermes Mobile: engineering notes

A native SwiftUI iPhone app (iOS 18 minimum, Swift 6) that mirrors a Hermes Agent install
running on a Mac. `README.md` covers what the app does, how to install it, how pairing
works and how the code is laid out. This file is the engineering context that is not in the code.

## Target layout: iPhone Duo and standard iPhones

Every screen is built to work on both standard iPhones and the **iPhone Duo** (Apple's folding
iPhone), across both displays:

- **Outer display (closed):** window 461 x 678 pt, compact width. Safe area top 0, bottom 34,
  **trailing 84**. The system puts the tab bar (a vertical capsule) and toolbar buttons in that
  trailing strip, so the app gets about 377 x 644 pt.
- **Inner display (open, flat):** window 951 x 669 pt, regular width and height, same safe area and
  strip. The hinge reports fully open at 180 degrees and no reserved "division" region while flat.
  The idiom is still phone.
- Not yet measured: the half-folded poses and the open display rotated a quarter turn.

Height is scarce on both (about 640 pt). The shell (`HermesMobile/App/ColumnLayout.swift`) puts each
tab in a `NavigationSplitView`: one stack when the width is compact, list plus detail (about 340 +
527 pt) when it is regular. Keep one navigation state per tab and never branch into different view
hierarchies by layout, so opening or closing the phone keeps the open screen, scroll position and
typed text. Read `@Environment(\.showsDetailColumn)` inside a tab, not `horizontalSizeClass`.

Layout rules: lay out by size class and available space; never check the device model, idiom,
orientation or `UIScreen.main`; no fixed widths tied to one screen; do not override
`horizontalSizeClass`; respect the trailing safe area; use standard toolbars (the system moves them
into the strip).

## Building

- The inner display is only used in full by apps built with the **iOS 27.1 SDK or later**. With an
  older SDK the app runs there at an ordinary iPhone's size.
- `./scripts/install-on-phone.sh` picks whichever Xcode on the Mac has the newest iOS SDK and installs
  to the connected iPhone. An Xcode beta that is too new to open on the Mac's macOS can still build
  from the command line once its license is accepted
  (`sudo DEVELOPER_DIR=<beta>/Contents/Developer xcodebuild -license`).
- Code that uses iOS 27.1 APIs (`onHingeChange`, `ReservedRegion`, `ArrangementView`,
  `toolbarVerticalEdge`) must sit behind `#if compiler(>=6.4)` and `#available(iOS 27.1, *)`, so an
  older Xcode still builds the simulator target.
- Signing is automatic with an empty team in the project; the script passes the team it finds in
  Xcode's accounts. Use the same Apple developer team across builds so the app keeps its Keychain
  entry (the pairing) across reinstalls.

## Checking a layout

Two scripts wrap everything below; run either with no arguments for its commands.
`scripts/dev/sim.sh` builds, launches at Duo sizes in two stand-in simulators and tiles the
screenshots. `scripts/dev/duo.sh` builds with the newest iOS SDK, installs on the connected phone,
launches with snapshot arguments and fetches the pictures (`duo.sh tour` records every pose the
phone is put in while it runs).

- Simulator: `-debugFrame duo-inner` on an iPad Pro 13-inch simulator (build with
  `TARGETED_DEVICE_FAMILY=1,2`) and `-debugFrame duo-outer` on an iPhone 17 Pro Max simulator lay the
  app out at Duo sizes. See `HermesMobile/App/DebugFrame.swift`.
- Real phone: `-debugSnapshot <name>` makes a debug build photograph its own window, with size,
  size classes, safe area and hinge state, into `Documents/snapshots/` on every change of size or
  pose. Launch and fetch with `devicectl` (commands in the README). Note the `--` before the bundle
  id in `devicectl device process launch`, and that the phone must be unlocked.
- Every tab has debug launch routes, including `sample/...` routes with made-up data that touch
  nothing on the Mac. They are documented in each feature's `*Debug.swift`, `*Launch.swift` or
  `*Route.swift`. Use sample routes for anything that changes something.
- A simulator shows real data only if it is paired: pass
  `-debugPairingLink "<link>"`, where the link comes from `./mac/hermes-mobile pair --show-link
  --no-open` on the Mac that runs Hermes. That link is a key to the agent; never print or commit it.

## Remaining layout work

Still to verify on physical folding hardware:

1. Open and close the phone with a thread open, a job open and text typed in the composer, and
   confirm nothing is lost.
2. Record the half-folded (laptop, book) and quarter-turn poses with `-debugSnapshot`, then decide
   how the columns should treat the fold. Nothing uses the hinge APIs for layout yet.
3. Sheets (new job, memory editor, thread details) at the Duo's real sizes with the keyboard up.

Several paired Macs (per-Mac links, the Mac switcher in the toolbar badge, Macs in System, threads
from every Mac) exist but are unverified on the real phone; see `App/InstancesDebug.swift` for sample routes.

## Safety

- The phone talks to the Mac over Tailscale through `./mac/hermes-mobile`. Never run
  `hermes serve --stop` or kill Hermes processes; never edit `~/.hermes` without being asked.
- Screenshots of a live install contain private data. Always use `sample/...` or `showcase` routes
  for screenshots that will be shared, and never commit pairing links, tokens, or real addresses.
