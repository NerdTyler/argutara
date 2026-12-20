#!/usr/bin/env python3
"""Manual Quest APK route: no Gradle, no Maven plugin resolution.

Godot's non-Gradle Android export (the route the phone APK already
ships on) silently ignores xr_mode=OpenXR: the APK it produces has
a manifest identical to the flat phone build, no OpenXR loader, and
no Quest meta-data -- it would install on a Quest as a flat panel
app at best. The Gradle route fixes that but needs Gradle + AGP +
androidx + plugin dependencies resolved from google()/mavenCentral
through this VM's egress proxy, which Java tooling cannot auth to
without proxy/truststore surgery (see docs/QUEST.md).

This script splices the missing pieces into the non-Gradle export
with SDK build-tools only, mirroring what the Gradle build would
merge in:

  base APK     Godot --export-debug "Meta Quest (OpenXR)" with
               gradle_build/use_gradle_build=false (arm64, xr_mode=1)
  + lib/arm64-v8a/libgodotopenxrvendors.so   (Meta vendors AAR)
  + lib/arm64-v8a/libopenxr_loader.so        (Khronos loader AAR,
               the maven dependency the template's build.gradle
               would pull; version pinned by the template itself:
               openxrLoaderVersion in config.gradle)
  + classesN.dex                             (vendors classes.jar
               dexed with d8; GodotOpenXR plugin classes)
  + assets/addons/godotopenxrvendors/plugin.gdextension
  + AndroidManifest.xml entries from the Meta AAR manifest
    (binary-XML patched in place: OpenXR permissions/queries,
    vr.headtracking feature, com.oculus.* + plugin meta-data)
    plus the com.oculus.intent.category.VR launcher category
    Quest needs to start the app immersive instead of as a panel.
  then zipalign + apksigner (debug keystore, sideload) + verify.

Known delta vs the Gradle route: the AAR's
<horizonos:uses-horizonos-sdk> element is not spliced (unknown
namespace for aapt2; optional for sideloaded immersive apps).
Not headset-tested from this VM -- Tyler's Quest is the real test.

Vendor inputs are pinned by version + SHA-256 and cached under
build/quest/vendor/ (gitignored). Versions match the Godot 4.8
template's own pins (openxrVendorsVersion / openxrLoaderVersion
in godot/android/build/config.gradle).
"""
import argparse
import hashlib
import os
import pathlib
import shutil
import struct
import subprocess
import sys
import zipfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
SDK = pathlib.Path(os.environ.get(
    "ANDROID_SDK", pathlib.Path.home() / "workspace/tools/android-sdk"))
BUILD_TOOLS = SDK / "build-tools/36.1.0"
VENDOR_DIR = ROOT / "build/quest/vendor"
KEYSTORE = pathlib.Path(os.environ.get(
    "QUEST_KEYSTORE",
    pathlib.Path.home() / ".local/share/godot/keystores/debug.keystore"))
KEYSTORE_PASS = os.environ.get("QUEST_KEYSTORE_PASS", "android")
KEY_ALIAS = os.environ.get("QUEST_KEY_ALIAS", "androiddebugkey")

PINNED = {
    "godotopenxrvendorsaddon.zip": (
        "https://github.com/GodotVR/godot_openxr_vendors/releases/"
        "download/5.2.1-stable/godotopenxrvendorsaddon.zip",
        "feeac18cae3274b007607ddd032bdf4aaf3f1f60cba13619b7d7e02019dee2f8"),
    "openxr_loader_for_android-1.1.63.aar": (
        "https://repo1.maven.org/maven2/org/khronos/openxr/"
        "openxr_loader_for_android/1.1.63/"
        "openxr_loader_for_android-1.1.63.aar",
        "622419d2f6741c3443a3beb4779af0764318edd01830de967f24c741ebcded73"),
}
META_AAR = ("asset/addons/godotopenxrvendors/.bin/android/debug/"
            "godotopenxr-meta-debug.aar")

# Android attribute resource IDs (verified against aapt2 link output).
ATTR_IDS = {
    "name": 0x01010003,
    "value": 0x01010024,
    "authorities": 0x01010018,
    "required": 0x0101028E,
    "version": 0x01010519,
}
ANDROID_NS = "http://schemas.android.com/apk/res/android"
TYPE_STRING, TYPE_INT, TYPE_BOOL = 0x03, 0x10, 0x12


def run(cmd, **kw):
    print("+", " ".join(str(c) for c in cmd))
    subprocess.run([str(c) for c in cmd], check=True, **kw)


def sha256(path):
    return hashlib.sha256(pathlib.Path(path).read_bytes()).hexdigest()


def ensure_vendor():
    VENDOR_DIR.mkdir(parents=True, exist_ok=True)
    for name, (url, want) in PINNED.items():
        dest = VENDOR_DIR / name
        if dest.exists() and sha256(dest) == want:
            print(f"vendor cached: {name}")
            continue
        run(["curl", "-sL", "--fail", "--max-time", "300",
             "-o", dest, url])
        got = sha256(dest)
        if got != want:
            sys.exit(f"ABORT: {name} sha256 {got} != pinned {want}")
        print(f"vendor fetched+verified: {name}")


# --- Binary AndroidManifest.xml (AXML) patcher -----------------------------
# Parse to a small tree, insert elements, re-encode. Only what the
# splice needs; preserves every original element/attribute/value.

class Elem:
    def __init__(self, ns, name, attrs, line=0):
        self.ns, self.name, self.attrs, self.line = ns, name, attrs, line
        self.children = []  # Elem or ("text", str_idx)


def parse_axml(data):
    magic, _size = struct.unpack_from("<II", data, 0)
    assert magic == 0x00080003, "not binary XML"
    strings, resmap, pos = [], [], 8
    root, stack = None, []
    ns_uri = None
    while pos < len(data):
        ctype, hsize, csize = struct.unpack_from("<HHI", data, pos)
        chunk = data[pos:pos + csize]
        if ctype == 0x0001:  # string pool
            count, _styles, flags, soff, _sty = struct.unpack_from(
                "<IIIII", chunk, 8)
            offsets = struct.unpack_from(f"<{count}I", chunk, hsize)
            utf8 = bool(flags & 0x100)
            for off in offsets:
                p = soff + off
                if utf8:
                    # u16len (1-2 bytes), u8len (1-2 bytes), bytes, NUL
                    for _ in range(2):
                        n = chunk[p]; p += 1
                        if n & 0x80:
                            p += 1
                    end = chunk.index(b"\0", p)
                    strings.append(chunk[p:end].decode("utf-8"))
                else:
                    n, = struct.unpack_from("<H", chunk, p); p += 2
                    if n & 0x8000:
                        n2, = struct.unpack_from("<H", chunk, p); p += 2
                        n = ((n & 0x7FFF) << 16) | n2
                    strings.append(
                        chunk[p:p + n * 2].decode("utf-16-le"))
        elif ctype == 0x0180:  # resource map
            resmap = list(struct.unpack_from(
                f"<{(csize - hsize) // 4}I", chunk, hsize))
        elif ctype == 0x0100:  # namespace start
            _line, _c, _prefix, uri = struct.unpack_from("<IIII", chunk, 8)
            ns_uri = uri
        elif ctype == 0x0102:  # start element
            line, _c, ns, name = struct.unpack_from("<IIII", chunk, 8)
            astart, asize, acount = struct.unpack_from("<HHH", chunk, 24)
            attrs = []
            for i in range(acount):
                a = 16 + astart + i * asize
                ans, aname, raw = struct.unpack_from("<III", chunk, a)
                _sz, _r0, dtype, dval = struct.unpack_from("<HBBI", chunk, a + 12)
                attrs.append([ans, aname, raw, dtype, dval])
            el = Elem(ns, name, attrs, line)
            if stack:
                stack[-1].children.append(el)
            else:
                root = el
            stack.append(el)
        elif ctype == 0x0103:  # end element
            stack.pop()
        elif ctype == 0x0104:  # text
            _line, _c, sidx = struct.unpack_from("<III", chunk, 8)
            if stack:
                stack[-1].children.append(("text", sidx))
        pos += csize
    return strings, resmap, root, ns_uri


def encode_axml(strings, resmap, root, ns_uri):
    # String pool (UTF-8).
    pool = b""
    offsets = []
    for s in strings:
        offsets.append(len(pool))
        b = s.encode("utf-8")
        for n in (len(s), len(b)):
            pool += bytes([n]) if n < 0x80 else bytes(
                [0x80 | (n >> 8), n & 0xFF])
        pool += b + b"\0"
    while len(pool) % 4:
        pool += b"\0"
    header_size = 28
    strings_start = header_size + 4 * len(strings)
    pool_chunk = struct.pack(
        "<HHIIIIII", 0x0001, header_size,
        strings_start + len(pool), len(strings), 0, 0x100,
        strings_start, 0)
    pool_chunk += b"".join(struct.pack("<I", o) for o in offsets) + pool
    # Resource map (pad to cover every string index).
    resmap = resmap + [0] * max(0, len(strings) - len(resmap))
    res_chunk = struct.pack("<HHI", 0x0180, 8, 8 + 4 * len(resmap))
    res_chunk += b"".join(struct.pack("<I", r) for r in resmap)

    out = [pool_chunk, res_chunk]
    prefix = strings.index("android") if "android" in strings else 0
    out.append(struct.pack("<HHIIIII", 0x0100, 16, 24, 0, 0xFFFFFFFF,
                           prefix, ns_uri))

    def emit(el):
        attrs = b""
        for ans, aname, raw, dtype, dval in el.attrs:
            attrs += struct.pack("<IIIHBBI", ans, aname, raw,
                                 8, 0, dtype, dval)
        out.append(struct.pack(
            "<HHIIIIIHHHHHH", 0x0102, 16, 36 + len(attrs), el.line,
            0xFFFFFFFF, el.ns, el.name, 20, 20, len(el.attrs), 0, 0, 0)
            + attrs)
        for child in el.children:
            if isinstance(child, tuple):
                out.append(struct.pack(
                    "<HHIIIIHBBI", 0x0104, 16, 28, 0, 0xFFFFFFFF,
                    child[1], 8, 0, TYPE_STRING, child[1]))
            else:
                emit(child)
        out.append(struct.pack("<HHIIIII", 0x0103, 16, 24, el.line,
                               0xFFFFFFFF, el.ns, el.name))

    emit(root)
    out.append(struct.pack("<HHIIIII", 0x0101, 16, 24, 0, 0xFFFFFFFF,
                           prefix, ns_uri))
    body = b"".join(out)
    return struct.pack("<II", 0x00080003, 8 + len(body)) + body


def patch_manifest(data):
    strings, resmap, root, ns_uri = parse_axml(data)
    if "com.oculus.vr.focusaware" in strings:
        sys.exit("ABORT: manifest already has Quest meta-data "
                 "(base APK already spliced?)")

    def sidx(s):
        if s not in strings:
            strings.append(s)
            if s in ATTR_IDS:
                while len(resmap) < len(strings):
                    resmap.append(0)
                resmap[len(strings) - 1] = ATTR_IDS[s]
        return strings.index(s)

    def attr(name, value, dtype=TYPE_STRING):
        if dtype == TYPE_STRING:
            return [ns_uri, sidx(name), sidx(value), dtype, sidx(value)]
        raw = sidx(str(value).lower() if dtype == TYPE_BOOL else str(value))
        dval = (0xFFFFFFFF if value else 0) if dtype == TYPE_BOOL else value
        return [ns_uri, sidx(name), raw, dtype, dval]

    def elem(name, attrs=(), children=()):
        el = Elem(0xFFFFFFFF, sidx(name), list(attrs))
        el.children = list(children)
        return el

    def meta(name, value, dtype=TYPE_STRING):
        return elem("meta-data",
                    [attr("name", name), attr("value", value, dtype)])

    app = next(c for c in root.children
               if isinstance(c, Elem) and strings[c.name] == "application")
    # Meta AAR manifest entries (application scope).
    app.children += [
        meta("com.oculus.supportedDevices", "quest2|questpro|quest3|quest3s"),
        meta("com.oculus.vr.focusaware", True, TYPE_BOOL),
        meta("org.godotengine.plugin.v2.GodotOpenXR",
             "org.godotengine.openxr.vendors.GodotOpenXR"),
        meta("org.godotengine.plugin.v2.GodotOpenXRHybridAppInternal",
             "org.godotengine.openxr.vendors.GodotOpenXRHybridAppInternal"),
        meta("org.godotengine.plugin.v2.GodotOpenXRUtilitiesInternal",
             "org.godotengine.openxr.vendors.GodotOpenXRUtilitiesInternal"),
    ]
    # Launcher intent-filter gets the VR category (immersive start).
    for alias in app.children:
        if not (isinstance(alias, Elem)
                and strings[alias.name] == "activity-alias"):
            continue
        for filt in alias.children:
            if isinstance(filt, Elem) and strings[filt.name] == "intent-filter":
                filt.children.append(elem(
                    "category",
                    [attr("name", "com.oculus.intent.category.VR")]))
    # Khronos loader + headset feature (manifest scope).
    root.children += [
        elem("uses-permission",
             [attr("name", "org.khronos.openxr.permission.OPENXR")]),
        elem("uses-permission",
             [attr("name", "org.khronos.openxr.permission.OPENXR_SYSTEM")]),
        elem("queries", children=[
            elem("provider", [attr(
                "authorities",
                "org.khronos.openxr.runtime_broker;"
                "org.khronos.openxr.system_runtime_broker")]),
            elem("intent", children=[elem("action", [attr(
                "name", "org.khronos.openxr.OpenXRRuntimeService")])]),
            elem("intent", children=[elem("action", [attr(
                "name", "org.khronos.openxr.OpenXRApiLayerService")])]),
        ]),
        elem("uses-feature", [
            attr("name", "android.hardware.vr.headtracking"),
            attr("required", False, TYPE_BOOL),
            attr("version", 1, TYPE_INT)]),
    ]
    return encode_axml(strings, resmap, root, ns_uri)


def export_base(base_apk):
    """Godot non-Gradle Quest export (preset flip, restored after)."""
    presets = ROOT / "godot/export_presets.cfg"
    orig = presets.read_text()
    i = orig.index('name="Meta Quest (OpenXR)"')
    j = orig.index("gradle_build/use_gradle_build=true", i)
    presets.write_text(orig[:j] + "gradle_build/use_gradle_build=false"
                       + orig[j + len("gradle_build/use_gradle_build=true"):])
    try:
        godot = os.environ.get(
            "GODOT", str(pathlib.Path.home()
                         / "workspace/tools/godot-4.8"
                         / "Godot_v4.8-stable_linux.x86_64"))
        env = dict(os.environ, TMPDIR=str(ROOT / "build/.tmp-godot"))
        (ROOT / "build/.tmp-godot").mkdir(parents=True, exist_ok=True)
        base_apk.parent.mkdir(parents=True, exist_ok=True)
        run([godot, "--headless", "--path", "godot", "--export-debug",
             "Meta Quest (OpenXR)", str(base_apk)], cwd=ROOT, env=env)
    finally:
        presets.write_text(orig)


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--base", default="build/quest/Argutara-Quest-nongradle.apk")
    ap.add_argument("--out", default="build/quest/Argutara-Quest.apk")
    ap.add_argument("--export", action="store_true",
                    help="run the Godot non-Gradle export first")
    args = ap.parse_args()
    base, out = ROOT / args.base, ROOT / args.out
    ensure_vendor()
    if args.export or not base.exists():
        export_base(base)
    if not KEYSTORE.exists():
        sys.exit(f"ABORT: debug keystore missing: {KEYSTORE}")

    work = ROOT / "build/quest/.manual-work"
    shutil.rmtree(work, ignore_errors=True)
    work.mkdir(parents=True)
    with zipfile.ZipFile(VENDOR_DIR / "godotopenxrvendorsaddon.zip") as z:
        meta_aar = work / "meta.aar"
        meta_aar.write_bytes(z.read(META_AAR))
    with zipfile.ZipFile(meta_aar) as z:
        vendors_so = z.read("jni/arm64-v8a/libgodotopenxrvendors.so")
        plugin_gdext = z.read(
            "assets/addons/godotopenxrvendors/plugin.gdextension")
        (work / "classes.jar").write_bytes(z.read("classes.jar"))
    with zipfile.ZipFile(
            VENDOR_DIR / "openxr_loader_for_android-1.1.63.aar") as z:
        loader_so = z.read("jni/arm64-v8a/libopenxr_loader.so")

    # Dex the plugin classes (d8 needs a JDK; Temurin lives in workspace).
    java_home = os.environ.get("JAVA_HOME")
    if not java_home:
        for cand in sorted((pathlib.Path.home() / "workspace/jdks").glob("jdk-21*")):
            java_home = str(cand)
            break
    env = dict(os.environ, JAVA_HOME=java_home or "",
               PATH=f"{java_home}/bin:{os.environ['PATH']}" if java_home
               else os.environ["PATH"])
    run([BUILD_TOOLS / "d8", "--min-api", "24", "--output", work,
         work / "classes.jar"], env=env)
    plugin_dex = (work / "classes.dex").read_bytes()

    with zipfile.ZipFile(base) as z:
        names = z.namelist()
        manifest = patch_manifest(z.read("AndroidManifest.xml"))
        dex_nums = [int(n[7:-4]) for n in names
                    if n.startswith("classes") and n.endswith(".dex")
                    and n[7:-4].isdigit()]
        next_dex = f"classes{max(dex_nums, default=1) + 1}.dex"
        unsigned = work / "unsigned.apk"
        with zipfile.ZipFile(unsigned, "w") as o:
            for info in z.infolist():
                if info.filename.startswith("META-INF/") and (
                        info.filename.endswith((".SF", ".RSA", ".MF"))):
                    continue  # old signature; re-signed below
                data = (manifest if info.filename == "AndroidManifest.xml"
                        else z.read(info.filename))
                compress = info.compress_type  # preserve base layout
                o.writestr(info.filename, data, compress_type=compress)
            o.writestr("lib/arm64-v8a/libgodotopenxrvendors.so",
                       vendors_so, compress_type=zipfile.ZIP_STORED)
            o.writestr("lib/arm64-v8a/libopenxr_loader.so",
                       loader_so, compress_type=zipfile.ZIP_STORED)
            o.writestr(next_dex, plugin_dex)
            o.writestr("assets/addons/godotopenxrvendors/plugin.gdextension",
                       plugin_gdext)
    aligned = work / "aligned.apk"
    run([BUILD_TOOLS / "zipalign", "-f", "-p", "4", unsigned, aligned])
    out.parent.mkdir(parents=True, exist_ok=True)
    run([BUILD_TOOLS / "apksigner", "sign", "--ks", KEYSTORE,
         "--ks-pass", f"pass:{KEYSTORE_PASS}",
         "--ks-key-alias", KEY_ALIAS, "--out", out, aligned], env=env)

    # Verify: signature, alignment, manifest entries, spliced files.
    run([BUILD_TOOLS / "apksigner", "verify", "--verbose", out], env=env)
    run([BUILD_TOOLS / "zipalign", "-c", "-p", "4", out])
    dump = subprocess.run(
        [str(BUILD_TOOLS / "aapt2"), "dump", "xmltree", "--file",
         "AndroidManifest.xml", str(out)],
        capture_output=True, text=True, check=True).stdout
    for needle in ("com.oculus.vr.focusaware", "com.oculus.supportedDevices",
                   "com.oculus.intent.category.VR",
                   "android.hardware.vr.headtracking",
                   "org.khronos.openxr.permission.OPENXR",
                   "org.godotengine.plugin.v2.GodotOpenXR"):
        assert needle in dump, f"manifest missing {needle}"
    with zipfile.ZipFile(out) as z:
        for needle in ("lib/arm64-v8a/libopenxr_loader.so",
                       "lib/arm64-v8a/libgodotopenxrvendors.so",
                       "lib/arm64-v8a/libgodot_android.so", next_dex,
                       "assets/addons/godotopenxrvendors/plugin.gdextension"):
            assert needle in z.namelist(), f"APK missing {needle}"
    print(f"QUEST APK OK {out} {out.stat().st_size} bytes "
          f"sha256={sha256(out)} dex={next_dex}")
    print("NOTE: structurally verified only; not headset-tested.")


if __name__ == "__main__":
    main()
