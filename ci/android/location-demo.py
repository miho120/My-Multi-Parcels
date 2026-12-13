"""Record real permission dialogs and a geofence event on an empty Android 11 CI emulator."""
from contextlib import contextmanager
import os
from pathlib import Path
import re
import subprocess
import time
import xml.etree.ElementTree as ET

OUT = Path("build/recording")
PACKAGE = "pl.homelabs.multiparcels"


def adb(*args):
    return subprocess.check_output(["adb", *args], timeout=30, text=True).strip()


def shell(*args):
    return adb("shell", *args)


def sample(action):
    subprocess.run(["bash", "store/google/location-video.sh", action], check=True,
                   stdout=subprocess.DEVNULL, timeout=30)


def nodes():
    time.sleep(.65)
    xml = shell("uiautomator", "dump", "/sdcard/state.xml")
    if "dumped" not in xml.lower():
        return []
    return list(ET.fromstring(adb("exec-out", "cat", "/sdcard/state.xml")).iter("node"))


def label(node):
    return node.get("text") or node.get("content-desc", "")


def find(names, tries=4):
    for _ in range(tries):
        items = nodes()
        for name in names:
            for n in items:
                if n.get("enabled") == "true" and label(n).casefold() == name.casefold():
                    return n
    raise RuntimeError(f"Missing {names}: {[label(i)[:60] for i in items if label(i)]}")


def tap(*names):
    n = find(names)
    left, top, right, bottom = map(int, re.findall(r'\d+', n.get("bounds")))
    print("Tap", label(n))
    shell("input", "tap", str((left + right) // 2), str((top + bottom) // 2))


def key(name):
    shell("input", "keyevent", name)
    time.sleep(.65)


@contextmanager
def record(name):
    video = f"/sdcard/{name}.mp4"
    proc = subprocess.Popen(["adb", "shell", "screenrecord", "--bit-rate", "4000000", video])
    try:
        time.sleep(1.3)
        yield
    finally:
        time.sleep(1.4)
        subprocess.run(["adb", "shell", "pkill", "-INT", "screenrecord"], timeout=8)
        proc.wait(timeout=15)
        adb("pull", video, str(OUT / (name + ".mp4")))


def run():
    sample("outside")
    shell("am", "start", "-W", "-n", PACKAGE + "/.MainActivity")
    tap("Skip")
    find(["Settings"])
    sample("sample")
    tap("Add to my parcels")
    time.sleep(2)
    key("BACK")
    find(["Settings"])
    with record("consent"):
        tap("Settings")
        tap("Location reminders")
        tap("Allow location")
        time.sleep(2)
        tap("Continue")
        tap("While using the app")
        tap("Continue")
        tap("Permissions")
        tap("Location")
        tap("Allow all the time")
        for _ in range(3):
            key("BACK")
        find(["Near a pickup point"])
        if any("Check location services" in label(n) for n in nodes()):
            raise RuntimeError("Location services unavailable")
        key("HOME")

    # Verify registration without printing private state.
    prefs = shell("run-as", PACKAGE, "cat", "shared_prefs/device.xml")
    if not re.search(r'<string name="regionDigest">[a-f0-9]+</string>', prefs):
        raise RuntimeError("No regions registered, geoFailed=" + str('name="geoFailed" value="true"' in prefs))
    print("Geofence registered")
    shell("am", "start", "-W", "-n", "test.emulator.gps/.Drive")
    for step in range(120):
        sample("outside" if step < 20 else "enter")
        time.sleep(2)
        if step % 10 == 0:
            fix = shell("logcat", "-d", "-s", "EmulatorGPS:I").splitlines()
            print(step, fix[-1] if fix else 'no GPS fix')
        if "parcel waiting nearby" in shell("dumpsys", "notification", "--noredact").lower():
            break
    else:
        raise RuntimeError("No geofence notification was delivered")
    key("HOME")
    with record("notification"):
        shell("cmd", "statusbar", "expand-notifications")
        time.sleep(2)
        tap("1 parcel waiting nearby")
        time.sleep(2)


if __name__ == "__main__":
    if os.getenv("GITHUB_ACTIONS") != "true" or shell("getprop", "ro.kernel.qemu") != "1":
        raise SystemExit("Use only on an isolated CI emulator")
    try:
        run()
    except Exception:
        (OUT / "last.png").write_bytes(subprocess.check_output(["adb", "exec-out", "screencap", "-p"]))
        raise
