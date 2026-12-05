#!/bin/sh
# Check the app on a real iPhone Duo, whose screens the Mac cannot see: a debug
# build photographs its own window (with size, size classes, safe area and hinge
# state) and this script fetches the pictures.
#
#   scripts/dev/duo.sh build [Debug|Release]   signed device build with the newest iOS SDK on this Mac
#   scripts/dev/duo.sh install [Debug|Release] install the last build on the connected iPhone
#   scripts/dev/duo.sh shot <name> [launch arguments...]
#                                              relaunch the app taking snapshots called <name>, wait,
#                                              e.g.  duo.sh shot threads -debugTab threads
#                                                    duo.sh shot job -debugTab automations -debugRoute sample/full/job/first
#   scripts/dev/duo.sh pull                    copy the phone's snapshots into build/duo-shots/
#   scripts/dev/duo.sh tour [minutes]          wait for the phone to be unlocked, then cycle the five
#                                              tabs for that long; open, close, fold or turn the phone
#                                              meanwhile and each pose gets its own picture
#   scripts/dev/duo.sh normal                  relaunch the app without any debug arguments
#   scripts/dev/duo.sh state                   is the phone locked, is the screen on
#
# The phone must be plugged in (or on the same network and paired) and unlocked.
# Snapshot names carry the window size and the pose: threads-951x669-fullyOpen180.png.
# Snapshots of real data are private: build/ is not committed.
#
# Env: DUO_WAIT (seconds to wait after a launch, default 9), XCODE (an Xcode.app to build with),
#      HERMES_PAIR_LINK_FILE (a file holding a pairing link, to pair an unpaired debug build).
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BUNDLE="com.example.hermesmobile"
OUT="$ROOT/build/duo-shots"
WORK="$ROOT/build/duo-work"; mkdir -p "$WORK"
nap() { python3 -I -c "import time,sys;time.sleep(float(sys.argv[1]))" "$1"; }

device_id() {
  xcrun devicectl list devices --json-output "$WORK/devices.json" >/dev/null 2>&1
  python3 -I -c "
import json,sys
try: devices=json.load(open(sys.argv[1]))['result']['devices']
except Exception: devices=[]
for d in devices:
    if d.get('hardwareProperties',{}).get('deviceType')=='iPhone' and d.get('connectionProperties',{}).get('tunnelState')!='unavailable':
        print(d['identifier']); break" "$WORK/devices.json"
}
need_device() { ID="$(device_id)"; [ -n "$ID" ] || { echo "No iPhone connected. Plug it in and unlock it."; exit 1; }; }

# The Xcode with the newest iOS SDK: the Duo's inner display needs the iOS 27.1 SDK or later.
developer_dir() {
  sdk_of() {
    dev="$1/Contents/Developer"; [ -x "$dev/usr/bin/xcodebuild" ] || return 0
    version="$(DEVELOPER_DIR="$dev" xcrun --sdk iphoneos --show-sdk-version 2>/dev/null || true)"
    case "$version" in [0-9]*) printf '%s\t%s\n' "$version" "$dev" ;; esac
  }
  if [ -n "${XCODE:-}" ]; then sdk_of "$XCODE" | cut -f2; return; fi
  selected="$(xcode-select -p 2>/dev/null || true)"
  { sdk_of "${selected%/Contents/Developer}"
    for app in /Applications/Xcode*.app "$HOME"/Applications/Xcode*.app "$HOME"/Downloads/Xcode*.app; do
      [ -d "$app" ] && sdk_of "$app"
    done; } | sort -t. -k1,1n -k2,2n | tail -1 | cut -f2
}

# The signing team: from Xcode's accounts, else from an Apple Development certificate.
team() {
  [ -n "${TEAM:-}" ] && { echo "$TEAM"; return; }
  found="$(defaults export com.apple.dt.Xcode - 2>/dev/null | python3 -I -c "
import plistlib,sys
try: prefs=plistlib.loads(sys.stdin.buffer.read())
except Exception: prefs={}
teams=[]
def walk(n):
    if isinstance(n,dict):
        if isinstance(n.get('teamID'),str): teams.append(n)
        for v in n.values(): walk(v)
    elif isinstance(n,list):
        for v in n: walk(v)
for k,v in prefs.items():
    if k.startswith('IDEProvisioningTeam'): walk(v)
teams.sort(key=lambda t: bool(t.get('isFreeProvisioningTeam')))
print(teams[0]['teamID'] if teams else '')")"
  if [ -z "$found" ]; then
    found="$(security find-certificate -a -c "Apple Development" -p 2>/dev/null | openssl x509 -noout -subject 2>/dev/null | sed -n 's/.*OU *= *\([A-Z0-9]\{10\}\).*/\1/p' | head -1)"
  fi
  echo "$found"
}

cmd="${1:-help}"; [ $# -gt 0 ] && shift
case "$cmd" in
  build)
    CONFIG="${1:-Debug}"; DEV="$(developer_dir)"; TEAM_ID="$(team)"
    [ -n "$DEV" ] || { echo "No usable Xcode found."; exit 1; }
    [ -n "$TEAM_ID" ] || { echo "No signing team found. Open the project in Xcode once, or set TEAM=<id>."; exit 1; }
    echo "Building $CONFIG with the iOS $(DEVELOPER_DIR="$DEV" xcrun --sdk iphoneos --show-sdk-version) SDK…"
    DEVELOPER_DIR="$DEV" "$DEV/usr/bin/xcodebuild" -project "$ROOT/HermesMobile.xcodeproj" -scheme HermesMobile \
      -configuration "$CONFIG" -destination generic/platform=iOS -derivedDataPath "$ROOT/build/duo" \
      -allowProvisioningUpdates DEVELOPMENT_TEAM="$TEAM_ID" CODE_SIGN_STYLE=Automatic build > "$WORK/build.log" 2>&1
    code=$?
    grep -E "error:|warning: |BUILD (SUCCEEDED|FAILED)" "$WORK/build.log" | grep -v -E "appintentsmetadataprocessor|CoreSimulator|DVTCoreDevice" \
      | sed "s|$ROOT/||g" | sort -u | head -30
    exit $code ;;
  install)
    CONFIG="${1:-Debug}"; need_device
    xcrun devicectl device install app --device "$ID" "$ROOT/build/duo/Build/Products/$CONFIG-iphoneos/Hermes.app" 2>&1 \
      | grep -E "App installed|ERROR|error" | head -4 ;;
  state)
    need_device
    xcrun devicectl device info lockState --device "$ID" 2>&1 | grep -E "passcodeRequired|unlockedSinceBoot" | sed 's/^[^a-zA-Z]*//'
    xcrun devicectl device info displays --device "$ID" 2>&1 | grep -E "backlight|Main display orientation" | sed 's/^[^a-zA-Z]*//' ;;
  pull)
    need_device; mkdir -p "$OUT"
    xcrun devicectl device copy from --device "$ID" --domain-type appDataContainer --domain-identifier "$BUNDLE" \
      --source Documents/snapshots --destination "$OUT" > "$WORK/pull.log" 2>&1 || { grep -E "ERROR|error" "$WORK/pull.log" | head -3; exit 1; }
    echo "$OUT"; ls "$OUT" | grep -c "\.png$" | sed 's/$/ pictures/' ;;
  shot)
    NAME="${1:?shot needs a name}"; shift; need_device
    set -- -debugSnapshot "$NAME" "$@"
    if [ -n "${HERMES_PAIR_LINK_FILE:-}" ] && [ -f "$HERMES_PAIR_LINK_FILE" ]; then
      set -- -debugPairingLink "$(cat "$HERMES_PAIR_LINK_FILE")" "$@"
    fi
    if xcrun devicectl device process launch --device "$ID" --terminate-existing -- "$BUNDLE" "$@" > "$WORK/launch.log" 2>&1; then
      nap "${DUO_WAIT:-9}"; exit 0
    fi
    grep -q -i "locked" "$WORK/launch.log" && echo "The phone is locked." || tail -3 "$WORK/launch.log"
    exit 1 ;;
  normal)
    need_device
    xcrun devicectl device process launch --device "$ID" --terminate-existing -- "$BUNDLE" 2>&1 | grep -E "Launched|ERROR|locked" | head -2 ;;
  tour)
    MINUTES="${1:-4}"; waited=0
    until "$0" shot threads -debugTab threads >/dev/null 2>&1; do
      waited=$((waited+1)); [ "$waited" -gt 170 ] && { echo "The phone stayed locked for 30 minutes."; exit 1; }
      nap 10
    done
    echo "Phone unlocked; cycling the tabs for $MINUTES minutes."
    end=$(( $(date +%s) + MINUTES*60 ))
    while [ "$(date +%s)" -lt "$end" ]; do
      for tab in bots automations brain system threads; do "$0" shot "$tab" -debugTab "$tab" >/dev/null 2>&1 || true; done
      "$0" pull >/dev/null 2>&1
    done
    "$0" pull ;;
  *) sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//' ;;
esac
