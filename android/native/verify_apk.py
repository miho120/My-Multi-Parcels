"""Check the installable APK, including native dependencies contributed by Gradle."""

from pathlib import Path
import struct
import sys
import zipfile


PAGE = 16 * 1024
MACHINES = {"arm64-v8a": 183, "x86_64": 62}


def verify(apk):
    included = set()
    with zipfile.ZipFile(apk) as archive, open(apk, "rb") as stream:
        for entry in archive.infolist():
            name = entry.filename
            if not name.startswith("lib/") or not name.endswith(".so"):
                continue
            abi = name.split("/")[1]
            if abi not in MACHINES:
                raise SystemExit(f"{name}: no Swift runtime built for {abi}")
            included.add(abi)
            # Zip alignment depends on the local header (not the central directory).
            stream.seek(entry.header_offset + 26)
            name_len, extra_len = struct.unpack("<HH", stream.read(4))
            if entry.compress_type != zipfile.ZIP_STORED or (stream.tell() + name_len + extra_len) % PAGE:
                raise SystemExit(f"{name}: cannot be mapped in place with 16 KB pages")

            # Some transitive AARs contain their own prebuilt libraries.
            with archive.open(entry) as library:
                elf = library.read(64)
                if elf[:6] != b"\x7fELF\x02\x01" or struct.unpack_from("<H", elf, 18)[0] != MACHINES[abi]:
                    raise SystemExit(f"{name}: wrong ELF architecture")
                offset = struct.unpack_from("<Q", elf, 32)[0]
                size, count = struct.unpack_from("<HH", elf, 54)
                library.seek(offset)
                for _ in range(count):
                    kind, _, file_offset, address, _, _, _, alignment = struct.unpack("<IIQQQQQQ", library.read(size))
                    if kind == 1 and (alignment < PAGE or (file_offset - address) % PAGE != 0):
                        raise SystemExit(f"{name}: incompatible ELF alignment")

        if not included:
            raise SystemExit("Missing native code")
        for abi in sorted(included):
            runtime = Path(__file__).parent.parent / "app/src/main/jniLibs" / abi
            expected = {p.name for p in runtime.glob("*.so")} | {"libparcel_jni.so", "libParcelBridge.so"}
            missing = {f"lib/{abi}/{name}" for name in expected} - set(archive.namelist())
            if missing:
                raise SystemExit(f"APK missing {sorted(missing)}")
            print(f"{abi}: native libraries packaged uncompressed with 16 KB alignment")


if __name__ == "__main__":
    verify(sys.argv[1])
