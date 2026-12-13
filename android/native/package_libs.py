"""Bundle only runtime dependencies used by the app. No Swift test libraries."""

from pathlib import Path
import re
import subprocess
import sys

# These libraries are supplied by Android, not by the Swift SDK or by our app.
SYSTEM = {"libc.so", "libm.so", "libdl.so", "liblog.so", "libz.so", "libandroid.so"}


def package(output, jni, bridge, runtime, cxx):
    output.mkdir(parents=True, exist_ok=True)
    candidates = {path.name: path for path in (jni, bridge, cxx)}
    pending = {jni.name}
    copied = set()
    while pending:
        name = pending.pop()
        if name in copied or name in SYSTEM:
            continue
        if not re.fullmatch(r"lib[\w+.-]+\.so", name):
            raise SystemExit(f"Nonportable shared library reference {name}")
        source = candidates.get(name, runtime / name)
        dest = output / name
        subprocess.run(["llvm-strip", "--strip-unneeded", "-o", dest, source], check=True)
        elf = subprocess.check_output(["llvm-readelf", "-W", "-l", "-d", dest], text=True)
        alignments = [int(line.split()[-1], 16) for line in elf.splitlines() if line.strip().startswith("LOAD ")]
        if not alignments or min(alignments) < 16384:
            raise SystemExit(f"{name} cannot run on devices with 16 KB pages")
        pending.update(re.findall(r"\(NEEDED\).*?\[(.+?)\]", elf))
        copied.add(name)
    if bridge.name not in copied:
        raise SystemExit("JNI library does not use ParcelBridge")
    # Clear dependencies left over from an older toolchain.
    for path in output.glob("lib*.so"):
        if path.name not in copied:
            path.unlink()
    print(f"{output.name}: {len(copied)} native libraries, 16 KB pages verified")


if __name__ == "__main__":
    package(*map(Path, sys.argv[1:]))
