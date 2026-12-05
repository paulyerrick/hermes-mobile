#!/bin/sh
# Look at the app at iPhone Duo sizes in simulators, without the phone.
#
#   scripts/dev/sim.sh setup                    create (once) and boot the two stand-in simulators:
#                                               an iPad Pro 13-inch for the inner display and an
#                                               iPhone 17 Pro Max for the outer display
#   scripts/dev/sim.sh build                    Debug simulator build (iPhone + iPad family, so the iPad can run it)
#   scripts/dev/sim.sh inner <name> [args...]   launch on the inner stand-in at 951 x 669 with args, screenshot
#   scripts/dev/sim.sh outer <name> [args...]   launch on the outer stand-in at 461 x 678 with args, screenshot
#                                               e.g.  sim.sh inner job -debugTab automations -debugRoute sample/full/job/first
#   scripts/dev/sim.sh look <out.png> <shot.png>...   tile screenshots, cropped to the Duo-sized box, into one picture
#   scripts/dev/sim.sh appearance dark|light
#   scripts/dev/sim.sh text-size large|accessibility-large|...
#   scripts/dev/sim.sh off                      shut both simulators down
#
# Screenshots land in build/sim-shots/. The simulators use the selected Xcode (the simulator
# does not need the iOS 27 SDK; the layout box supplies the Duo's sizes).
#
# Without a pairing link the app starts unpaired, so set HERMES_PAIR_LINK_FILE to a file that
# holds one (from `./mac/hermes-mobile pair --show-link --no-open` on the Mac that runs Hermes)
# to see real data, or use the `sample/...` debug routes, which need the app paired too.
# The link is a key to the agent: keep that file out of the repository.
#
# Env: SIM_WAIT (seconds before the screenshot, default 8), HERMES_PAIR_LINK_FILE.
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BUNDLE="com.example.hermesmobile"
DD="$ROOT/build/sim"; SHOTS="$ROOT/build/sim-shots"; WORK="$ROOT/build/sim-work"; mkdir -p "$SHOTS" "$WORK"
INNER_NAME="HM-duo-inner"; OUTER_NAME="HM-duo-outer"
nap() { python3 -I -c "import time,sys;time.sleep(float(sys.argv[1]))" "$1"; }
udid() { xcrun simctl list devices available | grep -E "^ +$1 \(" | head -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/'; }
runtime() { xcrun simctl list runtimes | grep -E "^iOS " | tail -1 | sed -E 's/.* - (com\.apple\.CoreSimulator\.SimRuntime\.[^ ]+).*/\1/'; }
ensure() { # name, device type
  id="$(udid "$1")"
  [ -n "$id" ] || id="$(xcrun simctl create "$1" "$2" "$(runtime)")"
  xcrun simctl boot "$id" 2>/dev/null; xcrun simctl bootstatus "$id" >/dev/null 2>&1
  echo "$id"
}
shoot() { # simulator name, preset, shot name, launch args...
  id="$(udid "$1")"; [ -n "$id" ] || { echo "Run: scripts/dev/sim.sh setup"; exit 1; }
  preset="$2"; name="$3"; shift 3
  APP="$DD/Build/Products/Debug-iphonesimulator/Hermes.app"
  [ -d "$APP" ] || { echo "Run: scripts/dev/sim.sh build"; exit 1; }
  stamp="$WORK/installed-$id"
  if [ ! -f "$stamp" ] || [ "$APP/Hermes" -nt "$stamp" ] || [ "$APP/Hermes.debug.dylib" -nt "$stamp" ]; then
    xcrun simctl terminate "$id" "$BUNDLE" 2>/dev/null
    xcrun simctl install "$id" "$APP" && touch "$stamp"
  fi
  set -- -debugFrame "$preset" "$@"
  if [ -n "${HERMES_PAIR_LINK_FILE:-}" ] && [ -f "$HERMES_PAIR_LINK_FILE" ]; then
    set -- -debugPairingLink "$(cat "$HERMES_PAIR_LINK_FILE")" "$@"
  fi
  xcrun simctl terminate "$id" "$BUNDLE" 2>/dev/null; nap 0.5
  xcrun simctl launch "$id" "$BUNDLE" "$@" >/dev/null || { echo "launch failed"; exit 1; }
  nap "${SIM_WAIT:-8}"
  xcrun simctl io "$id" screenshot "$SHOTS/$name.png" >/dev/null 2>&1 && echo "$SHOTS/$name.png"
}
cmd="${1:-help}"; [ $# -gt 0 ] && shift
case "$cmd" in
  setup)
    ensure "$INNER_NAME" com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB >/dev/null
    ensure "$OUTER_NAME" com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro-Max >/dev/null
    echo "ready: $INNER_NAME, $OUTER_NAME" ;;
  build)
    xcodebuild -project "$ROOT/HermesMobile.xcodeproj" -scheme HermesMobile -configuration Debug \
      -destination 'generic/platform=iOS Simulator' -derivedDataPath "$DD" TARGETED_DEVICE_FAMILY=1,2 build > "$WORK/build.log" 2>&1
    code=$?
    grep -E "error:|warning: |BUILD (SUCCEEDED|FAILED)" "$WORK/build.log" | grep -v appintentsmetadataprocessor | sed "s|$ROOT/||g" | sort -u | head -30
    exit $code ;;
  inner) shoot "$INNER_NAME" duo-inner "$@" ;;
  outer) shoot "$OUTER_NAME" duo-outer "$@" ;;
  look)
    [ -x "$WORK/sheet" ] && [ "$WORK/sheet" -nt "$ROOT/scripts/dev/sheet.swift" ] || xcrun swiftc -O -o "$WORK/sheet" "$ROOT/scripts/dev/sheet.swift" || exit 1
    out="${1:?look needs an output file}"; shift
    # iPad shots are 2064 px wide, iPhone shots 1320: crop each kind to its Duo-sized box.
    case "$(sips -g pixelWidth "$1" 2>/dev/null | awk '/pixelWidth/{print $2}')" in
      2064) SHEET_CROP=0.93x0.56 "$WORK/sheet" "$out" 951 "$@" ;;
      *)    SHEET_CROP=0.87x0.83 "$WORK/sheet" "$out" 400 "$@" ;;
    esac ;;
  appearance) for n in "$INNER_NAME" "$OUTER_NAME"; do id="$(udid "$n")"; [ -n "$id" ] && xcrun simctl ui "$id" appearance "${1:-dark}"; done ;;
  text-size) for n in "$INNER_NAME" "$OUTER_NAME"; do id="$(udid "$n")"; [ -n "$id" ] && xcrun simctl ui "$id" content_size "${1:-large}"; done ;;
  off) for n in "$INNER_NAME" "$OUTER_NAME"; do id="$(udid "$n")"; [ -n "$id" ] && xcrun simctl shutdown "$id" 2>/dev/null; done; echo "simulators off" ;;
  *) sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//' ;;
esac
