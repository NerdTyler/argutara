#!/usr/bin/env python3
"""Fix + verify the exported macOS bundle (Argutara.zip) on Linux.

Why this exists (Tyler's M1, "can't be opened -47" even after
Open Anyway, 2026-12-18): the Godot built-in ad-hoc signer emits a
superblob whose alternate (SHA-1) CodeDirectory reuses index slot 0
instead of CSSLOT_ALTERNATE_CODEDIRECTORIES (0x1000), and the export
preset understated the binary's real minimum macOS (plist said
arm64 11.0; the arm64 slice's LC_BUILD_VERSION requires 13.0), so
LaunchServices passed the bundle and the exec failed opaquely.
PkgInfo also carried a trailing newline (9 bytes, not 8).

All fixes are inside the signature region / unsealed files, and the
Info.plist edits re-seal slot 1 in both CodeDirectories, so the
ad-hoc signature stays self-consistent: every code-page hash,
special slot, and CodeResources hash is re-verified on the final
zip (the old publish flow verified the zip *before* rewriting it).

Usage:
  mac_bundle.py fix-verify <Argutara.zip> <version> [tar.gz-out]
  mac_bundle.py verify <Argutara.zip> <version>
"""
import hashlib
import io
import plistlib
import struct
import sys
import tarfile
import zipfile
from pathlib import Path

README_NAME = "READ ME FIRST - macOS.txt"
README = """Argutara for macOS - first open
================================

Requires macOS 13 or newer on Apple silicon (M1/M2/M3/M4),
macOS 11 or newer on Intel.

Argutara is free and open source (MIT), ad-hoc signed but not
notarized (no paid Apple Developer account). Do this in order:

1. Drag Argutara.app into your Applications folder FIRST.
   Delete any older Argutara.app copies (Downloads etc.) -
   macOS approval is per copy, and opening a stale copy after
   approving a new one gives "can't be opened" (-47).
2. Open Argutara from Applications once. macOS will block it.
3. Open System Settings -> Privacy & Security, scroll down,
   and click "Open Anyway" next to Argutara, then confirm Open.
   (Older macOS: right-click the app -> Open -> Open.)

If it still says "can't be opened" (-47), clear the download
quarantine flag in Terminal, then open it normally:

  xattr -dr com.apple.quarantine /Applications/Argutara.app

Still stuck? Make sure no old Argutara is running, delete the
app, re-download, and repeat from step 1. Do not open it from
inside the zip or from Downloads.
"""

CPU_ARM64, CPU_X86_64 = 0x0100000C, 0x01000007
ALGO = {1: "sha1", 2: "sha256", 4: "sha384"}


def slices(exe: bytes):
    if len(exe) < 8:
        sys.exit(f"ABORT: mac executable truncated: {len(exe)} bytes, "
                 "no fat header (export staging filled /tmp?)")
    magic, n = struct.unpack(">II", exe[:8])
    if magic != 0xCAFEBABE:
        sys.exit("ABORT: mac executable is not a universal (fat) Mach-O")
    if len(exe) < 8 + n * 20:
        sys.exit(f"ABORT: mac executable truncated in fat header: "
                 f"{len(exe)} bytes for {n} slices")
    out = []
    for i in range(n):
        cpu, _sub, off, size, _align = struct.unpack(
            ">IIIII", exe[8 + i * 20:28 + i * 20])
        if off + size > len(exe):
            sys.exit(f"ABORT: mac executable truncated: cpu {cpu:#x} slice "
                     f"at {off}+{size}={off + size} but exe is only "
                     f"{len(exe)} bytes (missing {off + size - len(exe)}; "
                     "export staging filled /tmp — see publish.sh)")
        out.append((cpu, off, size))
    return out


def load_commands(exe: bytes, off: int, size: int):
    s = exe[off:off + size]
    if len(s) < 32:
        sys.exit(f"ABORT: mac slice at {off} truncated: {len(s)} bytes")
    if struct.unpack("<I", s[:4])[0] != 0xFEEDFACF:
        sys.exit("ABORT: mac slice is not Mach-O 64")
    ncmds = struct.unpack("<I", s[16:20])[0]
    cmds, p = {}, 32
    for _ in range(ncmds):
        if p + 8 > len(s):
            sys.exit(f"ABORT: mac slice at {off} truncated in load "
                     f"commands (cmd at {p}, slice {len(s)} bytes)")
        cmd, cmdsize = struct.unpack("<II", s[p:p + 8])
        if cmdsize < 8 or p + cmdsize > len(s):
            sys.exit(f"ABORT: mac slice at {off} bad load command "
                     f"{cmd:#x} size {cmdsize} at {p} (slice {len(s)})")
        cmds.setdefault(cmd, []).append((p, cmdsize))
        p += cmdsize
    return s, cmds


def minos_of(exe: bytes, off: int, size: int):
    s, cmds = load_commands(exe, off, size)
    if 0x32 not in cmds:  # LC_BUILD_VERSION
        return None
    p, _ = cmds[0x32][0]
    v = struct.unpack("<I", s[p + 12:p + 16])[0]
    return (v >> 16, (v >> 8) & 0xFF, v & 0xFF)


def code_signature(exe: bytes, off: int, size: int):
    """Return (sig_abs_off, sig_len, [(index_type, blob_abs_off, magic, len)])."""
    s, cmds = load_commands(exe, off, size)
    if 0x1D not in cmds:  # LC_CODE_SIGNATURE
        sys.exit("ABORT: mac slice has no LC_CODE_SIGNATURE (unsigned?)")
    p, _ = cmds[0x1D][0]
    dataoff, datasize = struct.unpack("<II", s[p + 8:p + 16])
    if dataoff + datasize > size:
        sys.exit(f"ABORT: mac slice at {off} code signature "
                 f"{dataoff}+{datasize} beyond slice size {size} "
                 "(truncated export?)")
    sig_off = off + dataoff
    if sig_off + 12 > len(exe):
        sys.exit(f"ABORT: mac executable truncated: code signature at "
                 f"{sig_off} but exe is only {len(exe)} bytes")
    magic, length, count = struct.unpack(">III", exe[sig_off:sig_off + 12])
    if length > datasize or sig_off + 12 + count * 8 > len(exe):
        sys.exit(f"ABORT: mac superblob at {sig_off} length {length} / "
                 f"{count} index entries exceeds signature region "
                 f"{datasize} or exe {len(exe)} bytes (truncated?)")
    if magic != 0xFADE0CC0:
        sys.exit(f"ABORT: bad superblob magic {magic:#x}")
    index = []
    for i in range(count):
        typ, boff = struct.unpack(
            ">II", exe[sig_off + 12 + i * 8:sig_off + 20 + i * 8])
        if boff + 8 > length:
            sys.exit(f"ABORT: mac superblob index {i} blob offset {boff} "
                     f"beyond superblob length {length} (truncated?)")
        bmagic, blen = struct.unpack(
            ">II", exe[sig_off + boff:sig_off + boff + 8])
        if boff + blen > length:
            sys.exit(f"ABORT: mac superblob blob {i} {boff}+{blen} "
                     f"beyond superblob length {length} (truncated?)")
        index.append((typ, sig_off + boff, bmagic, blen))
    return sig_off, datasize, length, index


def parse_cd(exe: bytes, cd_off: int, cd_len: int):
    if cd_len < 44 or cd_off + cd_len > len(exe):
        sys.exit(f"ABORT: CodeDirectory at {cd_off}+{cd_len} beyond "
                 f"exe {len(exe)} bytes (truncated?)")
    cd = exe[cd_off:cd_off + cd_len]
    (_magic, _len, _ver, flags, hash_off, ident_off,
     n_special, n_code, code_limit) = struct.unpack(">IIIIIIIII", cd[:36])
    return {
        "flags": flags, "hash_off": hash_off, "n_special": n_special,
        "n_code": n_code, "code_limit": code_limit,
        "hash_size": cd[36], "hash_type": cd[37],
        "page_size": 1 << cd[39],
        "ident": cd[ident_off:].split(b"\0")[0].decode(),
    }


def fix_exe(exe: bytearray, plist: bytes, code_resources: bytes) -> list:
    """Patch superblob index + re-seal special slots 1/3. Returns notes."""
    notes = []
    for cpu, off, size in slices(bytes(exe)):
        sig_off, _ds, _length, index = code_signature(bytes(exe), off, size)
        cds = [(i, typ, boff, blen) for i, (typ, boff, bmagic, blen)
               in enumerate(index) if bmagic == 0xFADE0C02]
        if len(cds) != 2:
            sys.exit(f"ABORT: expected 2 CodeDirectories, got {len(cds)}")
        for n, (i, typ, boff, blen) in enumerate(cds):
            want = 0 if n == 0 else 0x1000 + (n - 1)
            if typ != want:
                struct.pack_into(">I", exe, sig_off + 12 + i * 8, want)
                notes.append(
                    f"cpu {cpu:#x}: alternate CD slot {typ:#x} -> {want:#x}")
            cd = parse_cd(bytes(exe), boff, blen)
            algo = ALGO[cd["hash_type"]]
            hs, ho = cd["hash_size"], cd["hash_off"]
            for slot, blob in ((1, plist), (3, code_resources)):
                digest = hashlib.new(algo, blob).digest()[:hs]
                at = boff + ho - slot * hs
                if bytes(exe[at:at + hs]) != digest:
                    exe[at:at + hs] = digest
                    notes.append(f"cpu {cpu:#x}: re-sealed CD slot {slot}")
    return notes


def verify(files: dict, modes: dict, version: str) -> None:
    apps = sorted({k.split("/")[0] for k in files if k.endswith(".app/Contents/Info.plist")})
    if len(apps) != 1:
        sys.exit(f"ABORT: expected one .app bundle, found {apps}")
    app = apps[0]
    plist = plistlib.loads(files[f"{app}/Contents/Info.plist"])
    exe_name = plist.get("CFBundleExecutable", "")
    exe_path = f"{app}/Contents/MacOS/{exe_name}"
    if exe_path not in files:
        sys.exit(f"ABORT: CFBundleExecutable={exe_name!r} but {exe_path} "
                 f"missing (MacOS dir: {[k for k in files if '/MacOS/' in k]})")
    if not modes[exe_path] & 0o111:
        sys.exit(f"ABORT: mac executable lost +x (mode {oct(modes[exe_path])})")
    bundle_id = plist.get("CFBundleIdentifier", "")
    pck = f"{app}/Contents/Resources/{exe_name}.pck"
    if pck not in files or not files[pck].startswith(b"GDPC"):
        sys.exit(f"ABORT: nested .pck missing/invalid at {pck}")
    if files.get(f"{app}/Contents/PkgInfo") != b"APPL????":
        sys.exit(f"ABORT: PkgInfo is {files.get(f'{app}/Contents/PkgInfo')!r}, want b'APPL????'")
    if version and plist.get("CFBundleShortVersionString") != version:
        sys.exit(f"ABORT: CFBundleShortVersionString="
                 f"{plist.get('CFBundleShortVersionString')!r} != {version!r} "
                 "(stale bundle identity confuses LaunchServices)")

    exe = files[exe_path]
    found = {}
    for cpu, off, size in slices(exe):
        found[cpu] = minos_of(exe, off, size)
        sig_off, datasize, length, index = code_signature(exe, off, size)
        types = [t for t, *_ in index]
        if len(set(types)) != len(types):
            sys.exit(f"ABORT: cpu {cpu:#x} superblob index types not unique: "
                     f"{[hex(t) for t in types]} (alternate CD must be 0x1000)")
        blobs = {t: exe[b:b + l] for t, b, _m, l in index}
        for typ, boff, bmagic, blen in index:
            if bmagic != 0xFADE0C02:
                continue
            cd = parse_cd(exe, boff, blen)
            if cd["ident"] != bundle_id:
                sys.exit(f"ABORT: CD ident {cd['ident']!r} != bundle id {bundle_id!r}")
            if not cd["flags"] & 0x2:
                sys.exit(f"ABORT: CD flags {cd['flags']:#x} missing CS_ADHOC")
            algo, hs, ho = ALGO[cd["hash_type"]], cd["hash_size"], cd["hash_off"]
            s = exe[off:off + size]
            for page in range(cd["n_code"]):
                chunk = s[page * cd["page_size"]:
                          min((page + 1) * cd["page_size"], cd["code_limit"])]
                want = exe[boff + ho + page * hs:boff + ho + (page + 1) * hs]
                if hashlib.new(algo, chunk).digest()[:hs] != want:
                    sys.exit(f"ABORT: cpu {cpu:#x} {algo} page {page} hash mismatch")
            sealed = {1: files[f"{app}/Contents/Info.plist"],
                      3: files[f"{app}/Contents/_CodeSignature/CodeResources"],
                      2: blobs.get(2), 5: blobs.get(5), 7: blobs.get(7)}
            for slot, blob in sealed.items():
                if blob is None or slot > cd["n_special"]:
                    continue
                want = exe[boff + ho - slot * hs:boff + ho - (slot - 1) * hs]
                if hashlib.new(algo, blob).digest()[:hs] != want:
                    sys.exit(f"ABORT: cpu {cpu:#x} {algo} special slot {slot} mismatch")
    if set(found) != {CPU_ARM64, CPU_X86_64}:
        sys.exit(f"ABORT: mac binary not universal arm64+x86_64: {found}")
    by_arch = plist.get("LSMinimumSystemVersionByArchitecture", {})
    for cpu, arch in ((CPU_ARM64, "arm64"), (CPU_X86_64, "x86_64")):
        declared = by_arch.get(arch)
        actual = found[cpu]
        if declared and actual:
            declared_t = tuple(int(x) for x in declared.split(".")) + (0, 0)
            if declared_t[:3] < actual:
                sys.exit(f"ABORT: plist claims {arch} min macOS {declared} but "
                         f"binary requires {'.'.join(map(str, actual))} "
                         "(LaunchServices passes it, exec fails with -47)")

    cr = plistlib.loads(files[f"{app}/Contents/_CodeSignature/CodeResources"])
    for rel, entry in cr.get("files2", {}).items():
        data = files.get(f"{app}/Contents/{rel}")
        if data is None:
            sys.exit(f"ABORT: CodeResources seals missing file {rel}")
        if "cdhash" in entry:
            # Nested code (the Rust bridge dylib): sealed by the
            # cdhash of each slice's primary CodeDirectory.
            found_hashes = set()
            for cpu, off, size in slices(data):
                _so, _ds, _len, index = code_signature(data, off, size)
                for typ, boff, bmagic, blen in index:
                    if typ == 0 and bmagic == 0xFADE0C02:
                        # cdhash = SHA-256(primary CD) truncated 20.
                        found_hashes.add(hashlib.sha256(
                            data[boff:boff + blen]).digest()[:20])
                        break
            if entry["cdhash"] not in found_hashes:
                sys.exit(f"ABORT: CodeResources cdhash mismatch for {rel}")
            req = entry.get("requirement", "")
            for h in found_hashes:
                if h.hex() not in req:
                    sys.exit(f"ABORT: requirement for {rel} misses cdhash {h.hex()}")
            continue
        if hashlib.sha1(data).digest() != entry["hash"] or \
                hashlib.sha256(data).digest() != entry["hash2"]:
            sys.exit(f"ABORT: CodeResources hash mismatch for {rel}")
    print(f"mac bundle OK: {app} id={bundle_id} version="
          f"{plist.get('CFBundleShortVersionString')} universal "
          f"arm64>={'.'.join(map(str, found[CPU_ARM64]))} "
          f"x86_64>={'.'.join(map(str, found[CPU_X86_64]))} "
          "+x, page/slot/CodeResources hashes all valid")


def read_zip(path):
    with zipfile.ZipFile(path) as z:
        files = {i.filename: z.read(i.filename)
                 for i in z.infolist() if not i.is_dir()}
        modes = {i.filename: i.external_attr >> 16
                 for i in z.infolist() if not i.is_dir()}
        dates = {i.filename: i.date_time for i in z.infolist()}
    return files, modes, dates


def fix_verify(zip_path: Path, version: str, tar_path=None):
    files, modes, dates = read_zip(zip_path)
    files.pop(README_NAME, None)
    apps = sorted({k.split("/")[0] for k in files
                   if k.endswith(".app/Contents/Info.plist")})
    if len(apps) != 1:
        sys.exit(f"ABORT: expected one .app bundle, found {apps}")
    app = apps[0]
    plist_path = f"{app}/Contents/Info.plist"
    plist = plistlib.loads(files[plist_path])
    exe_path = f"{app}/Contents/MacOS/{plist['CFBundleExecutable']}"
    exe = bytearray(files[exe_path])
    # Truthful minimums from the slices themselves + real version, so
    # LaunchServices/Gatekeeper never confuse this with a stale copy.
    mins = {cpu: minos_of(bytes(exe), off, size)
            for cpu, off, size in slices(bytes(exe))}
    plist["LSMinimumSystemVersionByArchitecture"] = {
        "arm64": "%d.%02d" % mins[CPU_ARM64][:2],
        "x86_64": "%d.%02d" % mins[CPU_X86_64][:2],
    }
    plist["LSMinimumSystemVersion"] = "%d.%02d" % mins[CPU_X86_64][:2]
    if version:
        plist["CFBundleShortVersionString"] = version
        plist["CFBundleVersion"] = version
    if not plist.get("CFBundleSignature"):
        plist["CFBundleSignature"] = "????"
    files[plist_path] = plistlib.dumps(plist, fmt=plistlib.FMT_XML,
                                       sort_keys=True)
    files[f"{app}/Contents/PkgInfo"] = b"APPL????"
    cr_path = f"{app}/Contents/_CodeSignature/CodeResources"
    for note in fix_exe(exe, files[plist_path], files[cr_path]):
        print("fix:", note)
    files[exe_path] = bytes(exe)
    files[README_NAME] = README.encode()
    modes[README_NAME] = 0o100644

    verify(files, modes, version)  # verify the exact bytes we ship

    dirs = sorted({"/".join(k.split("/")[:i]) + "/"
                   for k in files for i in range(1, len(k.split("/")))})
    tmp = zip_path.with_suffix(".tmp.zip")
    with zipfile.ZipFile(tmp, "w", zipfile.ZIP_DEFLATED) as z:
        for d in dirs:
            info = zipfile.ZipInfo(d)
            info.create_system = 3
            info.external_attr = 0o40755 << 16
            z.writestr(info, b"")
        for name in sorted(files, key=lambda k: (k == README_NAME, k)):
            info = zipfile.ZipInfo(name, dates.get(name, (1980, 1, 1, 0, 0, 0)))
            info.create_system = 3
            info.external_attr = modes[name] << 16
            info.compress_type = zipfile.ZIP_DEFLATED
            z.writestr(info, files[name])
    tmp.replace(zip_path)
    # Re-read what landed on disk and verify again (zip round-trip).
    files2, modes2, _ = read_zip(zip_path)
    verify(files2, modes2, version)
    print(f"wrote {zip_path} ({zip_path.stat().st_size} bytes)")

    if tar_path:
        with tarfile.open(tar_path, "w:gz") as tar:
            for d in dirs:
                info = tarfile.TarInfo(d)
                info.type, info.mode = tarfile.DIRTYPE, 0o755
                tar.addfile(info)
            for name in sorted(files):
                info = tarfile.TarInfo(name)
                info.size = len(files[name])
                info.mode = modes[name] & 0o7777
                tar.addfile(info, io.BytesIO(files[name]))
        print(f"wrote {tar_path} ({Path(tar_path).stat().st_size} bytes)")


if __name__ == "__main__":
    cmd, zip_path, version = sys.argv[1], Path(sys.argv[2]), sys.argv[3]
    if cmd == "fix-verify":
        fix_verify(zip_path, version, sys.argv[4] if len(sys.argv) > 4 else None)
    elif cmd == "verify":
        files, modes, _ = read_zip(zip_path)
        verify(files, modes, version)
    else:
        sys.exit(__doc__)
