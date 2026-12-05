# Hermes Mobile

A native iPhone app that mirrors the [Hermes Agent](https://github.com/nousresearch/hermes-agent) running on your Mac: read every thread, talk to the agent, control its bots, see what it knows about you.

The phone talks straight to Hermes on the Mac over Tailscale. Nothing goes through a third-party server.

It is laid out for the **iPhone Duo**. Closed, on the outer display, each tab is a single column beside the system's control strip. Open, on the inner display, each tab is two columns: its list on the left and whatever you open on the right. It is the same running screen in both cases, so that opening or closing the phone keeps the open thread, your place in it and anything you were typing. On any other iPhone it is the single-column app.

## What is in it

| Tab | What it does |
|---|---|
| **Threads** | Every conversation, on every paired Mac, wherever it started (Telegram, the desktop app, the terminal, webhooks, scheduled jobs). Search titles and message text, filter by origin, pin, archive, rename, delete. Open a thread to read it, send a message (with photos and files from the **+** button, or dragged in from another app such as Photos beside it on the open Duo), watch the reply stream, stop it, and answer approval prompts. Scheduled-job runs are hidden by default; the filter menu shows them. |
| **Bots** | Each bot (Hermes profile): model, persona, whether it is running. Start, stop and restart its service. Channels (Telegram and any others you connect) with their live state. Access requests. Pause new sub-agents. |
| **Automations** | Scheduled jobs in plain language ("Mon–Thu at 10:00 AM, 1:00 PM and 4:00 PM"), next run, last result, delivery failures with the reason. Pause, resume, run now, create, delete. Run history opens as threads. Webhooks. |
| **Brain** | What Hermes knows about you, its own notes, its skills (including the ones it taught itself) and its outside tool connections. Edit or forget a memory, switch skills on and off. |
| **System** | Whether everything is healthy, in one line, and what is wrong when it is not. Usage and cost estimates, logs, the Mac's vitals, version and updates. |

## Put it on your iPhone

You need Xcode with your Apple ID signed in. A free Apple ID works, but the app then expires every 7 days and has to be re-run from Xcode; a paid developer account lasts a year.

Once, before the first install:

1. Xcode → Settings → Accounts → add your Apple ID.
2. Plug the iPhone into the Mac, unlock it, and accept "Trust This Computer".
3. On the iPhone, turn on Settings → Privacy & Security → Developer Mode.

Then:

```sh
./scripts/install-on-phone.sh
```

It finds your signing team and the connected iPhone, builds, installs and opens the app, and says what is missing if it cannot. The first time, iOS may refuse to open the app until you trust your developer certificate: Settings → General → VPN & Device Management.

**Which Xcode builds it matters on a Duo.** The inner display is only used in full by apps built with the iOS 27.1 SDK or later; built with an older SDK the app runs there at an ordinary iPhone's size. The script picks whichever Xcode on this Mac has the newest iOS SDK (the selected one, or any in `/Applications`, `~/Applications` or `~/Downloads`) and says which it used. An Xcode beta that is too new to open on this macOS can still build from the script, once its license has been accepted: `sudo DEVELOPER_DIR=<the beta>/Contents/Developer xcodebuild -license`.

To do the same by hand, open `HermesMobile.xcodeproj`, pick your **Team** under the HermesMobile target's Signing & Capabilities, choose the iPhone as the run destination and press Run. If Xcode says the bundle identifier is taken, change `com.example.hermesmobile` to anything unique (or pass `--bundle-id` to the script).

## Connect it to your Mac

Hermes Desktop does not hand out a pairing code for client apps, so this project ships one. On the Mac:

```sh
./mac/hermes-mobile pair
```

That creates an access token, starts a small background service (`hermes serve`, bound to this Mac's Tailscale address on port 9797), and opens a page with a QR code. In the app, tap **Scan pairing code** and point the phone at it. Tailscale has to be connected on the phone.

### More than one Mac

The phone can be paired with several Macs, each running its own Hermes. Run the same `./mac/hermes-mobile pair` on the other Mac, then in the app go to **System → Macs → Add another Mac** (or just open that Mac's pairing link) and scan its code. A new Mac is added beside the ones already paired; a code from a Mac that is already paired (an address in common, or the same Hermes install) renews that Mac's pairing instead of adding it twice.

Every paired Mac keeps its own connection. One of them is the Mac **in use**: Bots, Automations, Brain and System show that one, and new threads start there unless you pick another. The Threads tab lists threads from every Mac that answers, in a part per Mac; a Mac that is offline says so in one line. With more than one Mac paired, the connection badge at the top of every tab names the Mac in use and switches to another. System lists every Mac with its status, address and version; tap one to use it, or remove it from the phone from its menu.

Other commands:

| Command | What it does |
|---|---|
| `hermes-mobile status` | Is the service running, and at which address |
| `hermes-mobile stop` / `start` | Turn phone access off and on (pairing is kept) |
| `hermes-mobile rotate` | New token: every paired phone must scan again |
| `hermes-mobile uninstall` | Remove the service, the token and its settings |
| `hermes-mobile logs` | Show the service log |
| `hermes-mobile pair --lan` | Also allow the local network (see the warning below) |
| `hermes-mobile pair --show-link` | Also print the pairing link, to paste instead of scan |

The service is a launchd agent: it starts at login and is restarted if it stops.

### What the pairing code grants

The code is a key to Hermes on this Mac: whoever holds it can read your threads and memories and can make the agent act, including running commands. Treat it like a password.

- The token lives in `~/Library/Application Support/HermesMobile/token` (owner-only) on the Mac and in the Keychain on the phone. Nothing under `~/.hermes` is edited.
- By default the service listens only on the Tailscale address, so the traffic is inside Tailscale's encrypted tunnel and only your own devices can reach it.
- `--lan` binds every interface and sends plain HTTP on your local network, token included. Use it only on a network you trust.
- Lost phone, or shared the code by mistake: `hermes-mobile rotate`.

## How it is built

```
HermesMobile.xcodeproj      one iOS app target, iOS 18+, Swift 6
HermesMobile/
  App/                      AppModel (paired Macs, which one is in use), HermesInstance (one Mac's
                            connection and live socket), Loader, tab shell,
                            ColumnLayout (the one-or-two-column container every tab sits in)
  Design/                   colors, type, layout, shared components, MarkdownText
  Features/
    Pairing/ Threads/ Bots/ Automations/ Brain/ System/
Packages/HermesKit/         networking, no UI: REST client, live socket, chat engine, models
mac/
  hermes-mobile             the pairing command (Python 3, standard library only)
  qr.swift                  QR encoder used by it
scripts/
  install-on-phone.sh       build, install and open the app on a connected iPhone
  dev/                      sim.sh and duo.sh: look at layouts at Duo sizes, in simulators and on the phone
```

`HermesKit` speaks the same protocol Hermes Desktop uses in its remote mode: REST under `/api/...` with the `X-Hermes-Session-Token` header, and a JSON-RPC WebSocket at `/api/ws?token=…` for streaming replies, approvals and change events. The Xcode project uses a synchronized folder, so new files under `HermesMobile/` need no project edits.

## Developing

```sh
# Package tests (fixtures only, no network)
cd Packages/HermesKit && swift test

# Simulator build
xcodebuild -project HermesMobile.xcodeproj -scheme HermesMobile \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build
```

To run against real data without opening anything to the network, start a loopback backend with a throwaway token and pair the simulator with it by launch argument (the simulator shares the Mac's loopback):

```sh
HERMES_DASHBOARD_SESSION_TOKEN=dev-token hermes serve --isolated --host 127.0.0.1 --port 9777 --skip-build

xcrun simctl launch booted com.example.hermesmobile \
  -debugPairingLink "hermesmobile://pair?v=1&name=Mac&url=http%3A%2F%2F127.0.0.1%3A9777&token=dev-token" \
  -debugTab threads
```

That backend serves your real Hermes data, so anything you do in the app is real. Stop it with Ctrl-C; do not use `hermes serve --stop`, which stops every Hermes backend on the Mac, including ones the desktop app is using.

Debug builds accept `-debugTab <threads|bots|automations|brain|system>` and `-debugRoute <path>` to open a specific screen at launch; each feature documents its routes in its `*Debug.swift` / `*Launch.swift` / `*Route.swift` file. Most have `sample/...` routes that show made-up data and touch nothing on the Mac.

Two more debug arguments exist for the Duo, because a simulator cannot fold and the Mac cannot see the phone's screens. `scripts/dev/sim.sh` and `scripts/dev/duo.sh` wrap them (run either with no arguments for its commands):

- `-debugFrame duo-inner` (on an iPad Pro 13-inch simulator, built with `TARGETED_DEVICE_FAMILY=1,2`) and `-debugFrame duo-outer` (on an iPhone 17 Pro Max simulator) lay the app out in a box the size of each Duo display. See `App/DebugFrame.swift` for the measurements.
- `-debugSnapshot <name>` makes the app photograph its own window, with its size, size classes, safe area and hinge state, into `Documents/snapshots/` every time the window or the fold changes. Launch it on the phone and pull the pictures back:

  ```sh
  xcrun devicectl device process launch --device <id> --terminate-existing -- com.example.hermesmobile -debugSnapshot check -debugTab threads
  xcrun devicectl device copy from --device <id> --domain-type appDataContainer \
    --domain-identifier com.example.hermesmobile --source Documents/snapshots --destination ./snapshots
  ``` `HermesKit` also has live tests that run when `HERMES_LIVE_BASE_URL` and `HERMES_LIVE_TOKEN_FILE` are set.

## Known limits

- **No notifications.** Hermes only pushes events to a connected client, so the phone hears nothing while the app is closed. Telegram stays the way Hermes reaches you.
- **Attachments go one way.** Photos and files can be sent (up to 25 MB each; HEIC and very large pictures are sent as JPEG). Pictures in stored messages, including ones sent from Telegram, show as a named tile rather than the picture, and files Hermes sends back are not shown. No voice, slash commands or per-thread model switching yet.
- **Replies in channel threads.** A message sent from the phone into a thread that started in Telegram is answered in the app; it may not appear in Telegram.
- **Live view of work started elsewhere.** A reply being produced for Telegram or the desktop shows up when Hermes saves it, not token by token.
- **What has been checked on a real Duo.** Every tab on both displays, closed and fully open, with a thread, a job, Usage and Skills opened. The hand-over when the phone opens or closes with a screen open or text typed, and sheets with the keyboard up, have so far only been checked in Duo-sized simulators. How the layout should treat the fold when the phone is partly open has not been worked out yet.
- **One bot assumed in places.** Brain shows the default bot's knowledge; Threads and Automations show all bots.
- **Not built:** kanban, projects, group chats, the skills hub, emergency stop (`hermes pause` has no remote API).
- **Hermes version.** Built and tested against Hermes 0.23.5. The backend API is not a public contract and can change between releases.
