#!/usr/bin/env bash
# Run locally on a dedicated test device. Permissions and parcel import remain user actions.
set -euo pipefail
umask 077
out="${OUT_DIR:-build/location-video}"
pkg=pl.homelabs.multiparcels
mkdir -p "$out"

record_segment() {
  local segment="$1" seconds="$2" session remote
  local output="$out/$segment.mp4"
  if [ -e "$output" ]; then
    echo "$output already exists. Set OUT_DIR to a new folder for another take." >&2
    exit 1
  fi
  session="$(python3 -c 'import uuid; print(uuid.uuid4().hex)')"
  remote="/data/local/tmp/multiparcels-$session.mp4"
  echo "Recording $seconds seconds. Only use a test device with no private data visible."
  adb shell screenrecord --time-limit "$seconds" "$remote"
  adb pull "$remote" "$output"
  test -s "$output"
  adb shell rm "$remote"
  echo "Saved $output"
}

case "${1:-}" in
  sample)
    # Use the same input parser as a normal user-initiated parcel import. No real codes or phone numbers.
    link="$(python3 - <<'PY'
import base64, json, time
now = int(time.time())
parcel = {
    "app": "mmp", "v": 1, "c": "other", "n": "MPTEST2026", "t": "Sample parcel",
    "s": "readyForPickup", "at": now, "pd": now + 172800,
    "pp": {"n": "Test pickup point", "c": "Warszawa", "la": 52.2318, "lo": 21.0060},
}
payload = base64.urlsafe_b64encode(json.dumps(parcel).encode()).decode().rstrip("=")
print("mymultiparcels://share?d=" + payload)
PY
)"
    adb shell am start -n "$pkg/.MainActivity" -a android.intent.action.VIEW -d "$link"
    ;;
  outside|enter)
    if [ "$(adb shell getprop ro.kernel.qemu | tr -d '\r')" != 1 ]; then
      echo "Emulator only. On a physical phone walk into a saved test area." >&2
      exit 1
    fi
    if [ "$1" = outside ]; then
      adb emu geo fix 21.0550 52.2070
    else
      adb emu geo fix 21.0060 52.2318
    fi
    ;;
  consent) record_segment consent 21 ;;
  notification) record_segment notification 8 ;;
  join)
    ffmpeg -hide_banner -loglevel error -n -i "$out/consent.mp4" -i "$out/notification.mp4" \
      -filter_complex '[0:v][1:v]concat=n=2:v=1:a=0[v]' -map '[v]' \
      -c:v libx264 -pix_fmt yuv420p -movflags +faststart "$out/location-reminder.mp4"
    echo "Review $out/location-reminder.mp4 before sharing."
    ;;
  *) echo "Usage: $0 sample|outside|consent|enter|notification|join" >&2; exit 2 ;;
esac
