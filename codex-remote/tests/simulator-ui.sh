#!/bin/bash
set -euo pipefail
work="$RUNNER_TEMP/ui-check"
mkdir -p "$work" ui-check
xcrun simctl list devices available --json > "$work/devices.json"
xcrun simctl list runtimes --json > "$work/runtimes.json"
device=$(python3 - "$work/devices.json" "$work/runtimes.json" <<'PY'
import json,sys,re
devices=json.load(open(sys.argv[1]))["devices"]
runtimes={r['identifier']:r['version'] for r in json.load(open(sys.argv[2]))['runtimes'] if r.get('isAvailable', True)}
choices=[]
for runtime, rows in devices.items():
    if ".iOS-" not in runtime: continue
    print("Available runtime:",runtime,"version",runtimes.get(runtime),"devices",len(rows),file=sys.stderr)
    raw=runtimes.get(runtime) or runtime.split(".iOS-")[-1].replace("-", ".")
    match=re.search(r'(2[67])\.(\d+)',raw)
    if not match: continue
    ver=tuple(map(int,match.groups()))
    if (26,) <= ver < (27,3):
        for d in rows:
            if d['isAvailable'] and d["name"].startswith("iPhone"):
                priority={"iPhone 17 Pro":5,"iPhone 17":4,"iPhone 16 Pro":3,"iPhone 16":2}.get(d['name'],1)
                choices.append((ver,priority,d['name'],d['udid']))
if not choices: raise SystemExit("No compatible iPhone runtime installed")
choice=max(choices)
print("Testing",choice[2],choice[0],file=sys.stderr)
print(choice[-1])
PY
)
xcrun simctl boot "$device" || true
trap 'xcrun simctl shutdown "$device" >/dev/null 2>&1 || true' EXIT
xcodebuild build -project codex-remote/ios/ChatGPTRemote.xcodeproj -scheme ChatGPTRemote \
  -configuration Debug -sdk iphonesimulator -destination "id=$device" \
  -derivedDataPath "$work/DerivedData" ARCHS=arm64 ONLY_ACTIVE_ARCH=YES \
  CODE_SIGNING_ALLOWED=NO SWIFT_ACTIVE_COMPILATION_CONDITIONS='DEBUG LAN_UI_TEST' \
  SWIFT_VERSION=5.0 -quiet
xcrun simctl bootstatus "$device" -b
app=app.chatgptremote.mobile
xcrun simctl install "$device" "$work/DerivedData/Build/Products/Debug-iphonesimulator/ChatGPTRemote.app"
capture() {
  screen="$1"; appearance="$2"; shift 2
  xcrun simctl ui "$device" appearance "$appearance"
  xcrun simctl launch --terminate-running-process "$device" "$app" -AppleLanguages '(zh-Hans)' -AppleLocale zh_CN "$@"
  # Cold starts on hosted simulators can take longer than a fixed delay.
  # Do not upload a launch screen as a UI capture. A complete, text-rich
  # frame is much larger than the status bar alone on this iPhone runtime.
  sleep 12
  for attempt in 1 2 3 4 5; do
    xcrun simctl io "$device" screenshot --type=png "$work/$screen-$attempt.png"
    if [[ "$(stat -f %z "$work/$screen-$attempt.png")" -gt 120000 ]]; then
      cp "$work/$screen-$attempt.png" "ui-check/$screen.png"
      break
    fi
    sleep 6
  done
  test -s "ui-check/$screen.png" || { echo "UI did not finish drawing: $screen"; exit 1; }
  xcrun simctl terminate "$device" "$app"
}
capture home light
capture pair-dark dark -PreviewPairing
capture scanned-pink light -PreviewPairing -PreviewScanned -ui.color pink
xcrun simctl ui "$device" content_size extra-extra-large
capture large-text dark -PreviewPairing -PreviewScanned -ui.color pink
