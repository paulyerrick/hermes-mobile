#!/bin/sh
# Builds Hermes Mobile, installs it on a connected iPhone and opens it.
#
#   ./scripts/install-on-phone.sh                    the one connected iPhone
#   ./scripts/install-on-phone.sh --device "Name"    a specific device (an iPad works too)
#   ./scripts/install-on-phone.sh --team ABCDE12345  a specific signing team
#   ./scripts/install-on-phone.sh --bundle-id com.you.hermes   if the default id is taken
#   ./scripts/install-on-phone.sh --xcode /path/to/Xcode.app   build with that Xcode
#
# Needed once, before the first run:
#   1. Your Apple ID in Xcode: Xcode > Settings > Accounts > "+".
#   2. The iPhone plugged into this Mac, unlocked, "Trust This Computer" accepted.
#   3. Developer Mode on: iPhone Settings > Privacy & Security > Developer Mode.
#
# Which Xcode builds it: the one with the newest iOS SDK among the selected Xcode
# and any Xcode in /Applications, ~/Applications or ~/Downloads. That matters on
# an iPhone Duo, whose inner display is only used in full by apps built with the
# iOS 27.1 SDK or later. A beta Xcode that is too new to open on this macOS can
# still build from here, once its license has been accepted
# (sudo DEVELOPER_DIR=<it>/Contents/Developer xcodebuild -license).
set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUNDLE_ID="com.example.hermesmobile"
TEAM=""
DEVICE=""
XCODE=""

while [ $# -gt 0 ]; do
  case "$1" in
    --team) TEAM="${2:?--team needs a team id}"; shift 2 ;;
    --device) DEVICE="${2:?--device needs a name or identifier}"; shift 2 ;;
    --bundle-id) BUNDLE_ID="${2:?--bundle-id needs an identifier}"; shift 2 ;;
    --xcode) XCODE="${2:?--xcode needs the path of an Xcode app}"; shift 2 ;;
    -h|--help) sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option: $1 (try --help)" >&2; exit 2 ;;
  esac
done

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
PROBLEMS=""
note() { PROBLEMS="${PROBLEMS}
  - $1"; }

# --- Signing team -----------------------------------------------------------
# Xcode records the teams of every signed-in Apple ID in its preferences.
if [ -z "$TEAM" ]; then
  defaults export com.apple.dt.Xcode "$WORK/xcode.plist" 2>/dev/null || true
  TEAM_LINE="$(python3 -I - "$WORK/xcode.plist" <<'PY' || true
import plistlib, sys
try:
    prefs = plistlib.load(open(sys.argv[1], "rb"))
except Exception:
    sys.exit(0)
teams = []
def walk(node):
    if isinstance(node, dict):
        if isinstance(node.get("teamID"), str):
            teams.append(node)
        for value in node.values():
            walk(value)
    elif isinstance(node, list):
        for value in node:
            walk(value)
for key, value in prefs.items():
    if key.startswith("IDEProvisioningTeam"):
        walk(value)
seen, unique = set(), []
for team in teams:
    if team["teamID"] not in seen:
        seen.add(team["teamID"])
        unique.append(team)
# A paid team outlives a free one (a year instead of 7 days), so prefer it.
unique.sort(key=lambda t: bool(t.get("isFreeProvisioningTeam")))
if unique:
    best = unique[0]
    kind = "free, app expires after 7 days" if best.get("isFreeProvisioningTeam") else "paid"
    print(best["teamID"] + "\t" + str(best.get("teamName", "")) + " (" + kind + ")" + "\t" + str(len(unique)))
PY
)"
  if [ -n "$TEAM_LINE" ]; then
    TEAM="$(printf '%s' "$TEAM_LINE" | cut -f1)"
    echo "Signing team: $(printf '%s' "$TEAM_LINE" | cut -f2)"
    if [ "$(printf '%s' "$TEAM_LINE" | cut -f3)" != "1" ]; then
      echo "  (Xcode knows several teams; pass --team <id> to pick another.)"
    fi
  else
    # Xcode only records an account's teams once it has loaded them; an Apple
    # Development certificate from an earlier install names the team too.
    TEAM="$(security find-certificate -a -c "Apple Development" -p 2>/dev/null | openssl x509 -noout -subject 2>/dev/null \
      | sed -n 's/.*OU *= *\([A-Z0-9]\{10\}\).*/\1/p' | head -1)"
    if [ -n "$TEAM" ]; then
      echo "Signing team: $TEAM (from your Apple Development certificate)"
    elif defaults read com.apple.dt.Xcode DVTDeveloperAccountManagerAppleIDLists 2>/dev/null | grep -q identifier; then
      note "Xcode has your Apple ID but has not loaded its teams yet. Open HermesMobile.xcodeproj in Xcode once and wait a few seconds, then run this again (or pass --team <id>)."
    else
      note "No Apple ID in Xcode. Open Xcode > Settings > Accounts, press + and sign in."
    fi
  fi
fi

# --- Device -----------------------------------------------------------------
xcrun devicectl list devices --json-output "$WORK/devices.json" >/dev/null 2>&1 || true
DEVICE_LINE="$(python3 -I - "$WORK/devices.json" "$DEVICE" <<'PY' || true
import json, sys
try:
    devices = json.load(open(sys.argv[1]))["result"]["devices"]
except Exception:
    devices = []
wanted = sys.argv[2].strip().lower()
rows = []
for device in devices:
    hardware = device.get("hardwareProperties", {})
    properties = device.get("deviceProperties", {})
    connection = device.get("connectionProperties", {})
    if hardware.get("platform") != "iOS":
        continue
    # Recent Xcode lists simulators here too ("simulated"); only real devices can take this build.
    if hardware.get("reality", "physical") != "physical":
        continue
    name = properties.get("name", "")
    if wanted:
        if wanted not in (name.lower(), device.get("identifier", "").lower(), hardware.get("udid", "").lower()):
            continue
    elif hardware.get("deviceType") != "iPhone":
        continue
    rows.append((name, device.get("identifier", ""), hardware.get("udid", ""),
                 connection.get("pairingState", ""), properties.get("developerModeStatus") or "unknown",
                 properties.get("osVersionNumber", ""), connection.get("tunnelState", "")))
# A phone this Mac has seen before stays in the list after it is unplugged.
if not wanted and any(row[6] != "unavailable" for row in rows):
    rows = [row for row in rows if row[6] != "unavailable"]
if len(rows) > 1:
    print("MANY\t" + ", ".join(row[0] for row in rows))
elif rows:
    print("\t".join(rows[0]))
PY
)"
DEVICE_NAME=""; DEVICE_ID=""; DEVICE_UDID=""; DEVICE_OS=""
case "$DEVICE_LINE" in
  "")
    if [ -n "$DEVICE" ]; then
      note "No device called \"$DEVICE\" is connected. Run: xcrun devicectl list devices"
    else
      note "No iPhone found. Plug it into this Mac, unlock it and accept \"Trust This Computer\"."
    fi ;;
  MANY*)
    note "Several iPhones are connected ($(printf '%s' "$DEVICE_LINE" | cut -f2)). Pick one with --device \"Name\"." ;;
  *)
    DEVICE_NAME="$(printf '%s' "$DEVICE_LINE" | cut -f1)"
    DEVICE_ID="$(printf '%s' "$DEVICE_LINE" | cut -f2)"
    DEVICE_UDID="$(printf '%s' "$DEVICE_LINE" | cut -f3)"
    DEVICE_OS="$(printf '%s' "$DEVICE_LINE" | cut -f6)"
    echo "Device: $DEVICE_NAME (iOS $DEVICE_OS)"
    if [ "$(printf '%s' "$DEVICE_LINE" | cut -f7)" = "unavailable" ]; then
      note "$DEVICE_NAME is not connected. Plug it into this Mac and unlock it."
    elif [ "$(printf '%s' "$DEVICE_LINE" | cut -f4)" != "paired" ]; then
      note "$DEVICE_NAME is not paired with this Mac. Unlock it and accept \"Trust This Computer\"."
    fi
    if [ "$(printf '%s' "$DEVICE_LINE" | cut -f5)" = "disabled" ]; then
      note "Developer Mode is off on $DEVICE_NAME. Turn it on in Settings > Privacy & Security > Developer Mode (the phone restarts)."
    fi ;;
esac

if [ -n "$PROBLEMS" ]; then
  echo
  echo "Not ready to install yet:$PROBLEMS"
  echo
  echo "Fix the above and run this again."
  exit 1
fi

# --- Toolchain --------------------------------------------------------------
# Prints "<sdk version>\t<developer dir>" for an Xcode that can build from here.
sdk_of() {
  dev="$1/Contents/Developer"
  [ -x "$dev/usr/bin/xcodebuild" ] || return 0
  version="$(DEVELOPER_DIR="$dev" xcrun --sdk iphoneos --show-sdk-version 2>/dev/null || true)"
  case "$version" in [0-9]*) printf '%s\t%s\n' "$version" "$dev" ;; esac
}
SELECTED_DEV="$(xcode-select -p 2>/dev/null || true)"
if [ -n "$XCODE" ]; then
  CHOICE="$(sdk_of "$XCODE")"
  [ -n "$CHOICE" ] || { echo "$XCODE cannot build from here (not an Xcode, or its license is not accepted)." >&2; exit 1; }
else
  CHOICE="$({
      sdk_of "${SELECTED_DEV%/Contents/Developer}"
      for app in /Applications/Xcode*.app "$HOME"/Applications/Xcode*.app "$HOME"/Downloads/Xcode*.app; do
        [ -d "$app" ] && sdk_of "$app"
      done
    } | sort -t. -k1,1n -k2,2n | tail -1)"
  [ -n "$CHOICE" ] || { echo "No usable Xcode found. Install Xcode and run: sudo xcodebuild -license" >&2; exit 1; }
fi
SDK_VERSION="$(printf '%s' "$CHOICE" | cut -f1)"
BUILD_DEV="$(printf '%s' "$CHOICE" | cut -f2)"
echo "Building with the iOS $SDK_VERSION SDK (${BUILD_DEV%/Contents/Developer})"
if [ "${DEVICE_OS%%.*}" -ge 27 ] 2>/dev/null && [ "${SDK_VERSION%%.*}" -lt 27 ]; then
  echo "  Note: this SDK is older than the phone. On an iPhone Duo the app will run in a"
  echo "  compatibility size until it is built with the iOS 27.1 SDK or later."
fi

# --- Build ------------------------------------------------------------------
DERIVED="$ROOT/build/device"
LOG="$WORK/build.log"
APP="$DERIVED/Build/Products/Release-iphoneos/Hermes.app"
# build <developer dir> <destination> [extra xcodebuild arguments...]
build() {
  dev="$1"; destination="$2"; shift 2
  DEVELOPER_DIR="$dev" "$dev/usr/bin/xcodebuild" -project "$ROOT/HermesMobile.xcodeproj" -scheme HermesMobile \
    -configuration Release -destination "$destination" -derivedDataPath "$DERIVED" \
    -allowProvisioningUpdates "$@" \
    DEVELOPMENT_TEAM="$TEAM" PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE_ID" CODE_SIGN_STYLE=Automatic \
    build > "$LOG" 2>&1
}
build_failed() {
  mkdir -p "$ROOT/build"
  cp "$LOG" "$ROOT/build/last-device-build.log" 2>/dev/null || true
  if grep -q -E "may need to be unlocked|Timed out waiting for all destinations" "$LOG"; then
    echo "$DEVICE_NAME was not ready. Unlock it, keep the screen on, and run this again."
    echo "Full log: $ROOT/build/last-device-build.log"
    exit 1
  fi
  echo "The build failed:"
  grep -E "error:|^\*\* BUILD FAILED" "$LOG" | sort -u | head -12 || tail -20 "$LOG"
  echo
  echo "If it says the bundle identifier is not available, run again with --bundle-id <something unique>."
  echo "If it says the device is not registered or the iOS version is not supported, open the project"
  echo "in Xcode once with the phone connected and let Xcode prepare it (or update Xcode)."
  echo "Full log: $ROOT/build/last-device-build.log"
  exit 1
}
# True when the signed app's provisioning profile includes this phone.
profile_covers_phone() {
  security cms -D -i "$APP/embedded.mobileprovision" 2>/dev/null | grep -q "$DEVICE_UDID"
}

echo "Building (a minute or two)…"
# "Any iOS device" as the destination, so an Xcode that cannot talk to this phone
# (a beta running on an older macOS) can still build for it.
build "$BUILD_DEV" "generic/platform=iOS" || build_failed
[ -d "$APP" ] || { echo "Built, but $APP is missing." >&2; exit 1; }
if ! profile_covers_phone; then
  # First time on this phone: the selected Xcode can see the device, so let it
  # register the phone with the developer account, then build again.
  echo "Registering $DEVICE_NAME with your developer account…"
  build "$SELECTED_DEV" "id=$DEVICE_UDID" -allowProvisioningDeviceRegistration || build_failed
  if [ "$BUILD_DEV" != "$SELECTED_DEV" ]; then
    build "$BUILD_DEV" "generic/platform=iOS" || build_failed
  fi
fi

# --- Install and open -------------------------------------------------------
echo "Installing on ${DEVICE_NAME}…"
# The selected Xcode may lack the disk image for a newer iOS (devicectl lists the
# phone as "connected (no DDI)"); the Xcode that built the app has it, so retry with that.
DEVICE_DEV="$SELECTED_DEV"
if ! DEVELOPER_DIR="$DEVICE_DEV" xcrun devicectl device install app --device "$DEVICE_ID" "$APP" > "$WORK/install.log" 2>&1; then
  if [ "$BUILD_DEV" != "$SELECTED_DEV" ] &&
     DEVELOPER_DIR="$BUILD_DEV" xcrun devicectl device install app --device "$DEVICE_ID" "$APP" > "$WORK/install.log" 2>&1; then
    DEVICE_DEV="$BUILD_DEV"
  else
    echo "Install failed:"; tail -8 "$WORK/install.log"; exit 1
  fi
fi
if DEVELOPER_DIR="$DEVICE_DEV" xcrun devicectl device process launch --device "$DEVICE_ID" -- "$BUNDLE_ID" > "$WORK/launch.log" 2>&1; then
  echo "Hermes is installed and open on $DEVICE_NAME."
else
  echo "Hermes is installed on $DEVICE_NAME, but iOS would not open it yet."
  echo "First install only: on the phone, Settings > General > VPN & Device Management >"
  echo "tap your developer certificate > Trust. Then open Hermes from the Home Screen."
fi
echo "Next, on this Mac: ./mac/hermes-mobile pair   and scan the code in the app."
