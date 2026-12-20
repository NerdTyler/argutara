#!/usr/bin/env bash
# Argutara auto-publish: export all platforms, regenerate update
# manifest with SHA-256, rsync to ThinkPad play site, verify live.
# Run after every slice. Clients with auto-update opt-in pick it up from
# https://argutus.party/play/version.json on next launch/check.
set -euo pipefail
cd "$(dirname "$0")/.."
GODOT=${GODOT:-$HOME/workspace/tools/godot-4.8/Godot_v4.8-stable_linux.x86_64}
# Fail fast: pinned Godot + all three Rust bridges present/typed/fresh
# before selftest/exports (a stale/missing bridge ships silently otherwise).
GODOT="$GODOT" scripts/build_bridge.sh --check
# Godot stages the universal macOS app (~150 MB) + codesign copies in
# /tmp, a 512 MB tmpfs here, and IGNORES TMPDIR (proven 2026-12-18:
# monitored export filled /tmp to exactly 524288 KB while the TMPDIR
# staging dir stayed empty; export exited 0 with the universal exe
# silently truncated mid-x86_64-slice, 82,333,696 of 149,260,672
# bytes — the v0.23.4 publish failure; v0.22.2 shipped a 0-byte exe
# the same way). Fix: run every Godot invocation in a private mount
# namespace with a 2 GB tmpfs on /tmp, so staging can never fill the
# shared 512 MB /tmp or be starved by whatever else is using it. If
# unshare/mount is unavailable this fails loudly instead of
# truncating. TMPDIR stays on disk for subprocesses that honor it
# (adb etc.).
rm -rf /tmp/craft-site
mkdir -p build/.tmp-godot
export TMPDIR="$PWD/build/.tmp-godot"
run_godot() {
  unshare -rm bash -c \
    'mount -t tmpfs -o size=2G,mode=1777 tmpfs /tmp && exec "$@"' \
    _ "$GODOT" "$@"
}
DISK_FREE_KB=$(df -Pk build | awk 'NR==2 {print $4}')
if [ "$DISK_FREE_KB" -lt 1048576 ]; then
  echo "ABORT: build disk has only ${DISK_FREE_KB}KB free; export would truncate" >&2
  exit 1
fi
mkdir -p build/.selftest-data
# Keep the macOS bundle version = game version. A bundle stuck at
# "1.0" across releases confuses LaunchServices/Gatekeeper approval
# when a new copy replaces an approved old one ("can't be opened -47").
VERSION=$(grep -o 'VERSION := "[^"]*"' godot/scripts/updater.gd | cut -d'"' -f2)
python3 - "$VERSION" <<'PYEOF'
import pathlib, re, sys
p = pathlib.Path("godot/export_presets.cfg"); t = p.read_text()
t = re.sub(r'application/(short_)?version="[^"]*"',
           lambda m: f'application/{m.group(1) or ""}version="{sys.argv[1]}"', t)
p.write_text(t)
PYEOF
XDG_DATA_HOME="$PWD/build/.selftest-data" run_godot --headless --path godot -- --selftest
for preset in "Windows Desktop" "Linux" "macOS" "Web"; do
  run_godot --headless --path godot --export-release "$preset"
done
# Android APK (debug-signed sideload; no Play Store). SDK lives in
# ~/workspace/tools/android-sdk (manual install; sdkmanager cannot
# auth to egress proxy). Skip with warning if SDK absent.
if [ -d "$HOME/workspace/tools/android-sdk/build-tools/36.1.0" ]; then
  mkdir -p build/android
  run_godot --headless --path godot --export-debug "Android" \
    ../build/android/Argutara-android.apk
else
  echo "WARN: Android SDK absent, skipping APK" >&2
fi
# Verify exports are real before manifest/publish (0-byte executable
# shipped once; never again).
python3 - <<'PYEOF'
import pathlib, sys
checks = [("build/windows/Argutara.exe", 50_000_000),
          ("build/linux/Argutara.x86_64", 50_000_000),
          # mac full ~71MB; truncated 44.9MB passed the old 40MB floor
          ("build/macos/Argutara.zip", 55_000_000),
          ("build/web/index.wasm", 10_000_000)]
for path, minimum in checks:
    size = pathlib.Path(path).stat().st_size
    print(path, size)
    if size < minimum:
        sys.exit(f"ABORT: {path} is {size} bytes (< {minimum}); export truncated?")
PYEOF
# Fix + fully verify the mac bundle AFTER rewriting it (alternate
# CodeDirectory slot, truthful min-macOS/version in Info.plist,
# PkgInfo, READ ME, dir entries; then plist/executable case match,
# universal slices, +x, every code-page/special-slot/CodeResources
# hash). Also emit a tar.gz alternative (perms preserved; no DMG
# tooling on Linux). See scripts/mac_bundle.py header for the -47
# root-cause notes.
python3 scripts/mac_bundle.py fix-verify build/macos/Argutara.zip \
  "$VERSION" build/macos/Argutara-macos.tar.gz
python3 - <<'PYEOF'
import zipfile, sys
names = zipfile.ZipFile("build/macos/Argutara.zip").namelist()
if not any(n.endswith("libargutus_gdext.dylib") for n in names):
    sys.exit("ABORT: mac bundle lacks Rust bridge dylib; "
             "Mac without bridge = hitch (see PERF_AUDIT #1)")
print("mac bundle bridge dylib present")
PYEOF
# Update ZIPs: the in-game updater applies ZIPs on every platform.
# (Pre-0.23.5 manifest pointed Windows/Linux at raw binaries and the
# updater's ZIPReader silently failed forever — Tyler's bug.)
# Linux zip carries the Rust bridge .so beside the binary.
python3 - <<'PYEOF'
import zipfile, pathlib
def make_zip(out, files):
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        for src, arc in files:
            info = zipfile.ZipInfo(arc)
            info.external_attr = 0o755 << 16
            info.compress_type = zipfile.ZIP_DEFLATED
            z.writestr(info, pathlib.Path(src).read_bytes())
    print(out, pathlib.Path(out).stat().st_size)
import sys
if not pathlib.Path("build/windows/argutus_gdext.dll").exists():
    sys.exit("ABORT: windows Rust bridge dll missing from export; "
             "Mac/Windows without bridge = hitch (see PERF_AUDIT #1)")
make_zip("build/windows/Argutara-windows.zip",
         [("build/windows/Argutara.exe", "Argutara.exe"),
          ("build/windows/argutus_gdext.dll", "argutus_gdext.dll")])
make_zip("build/linux/Argutara-linux.zip",
         [("build/linux/Argutara.x86_64", "Argutara.x86_64"),
          ("build/linux/libargutus_gdext.so", "libargutus_gdext.so")])
PYEOF
python3 - <<'PYEOF'
import json, hashlib, pathlib, re
root = pathlib.Path(".")
version = re.search(r'VERSION := "([^"]+)"',
    (root/"godot/scripts/updater.gd").read_text()).group(1)
def entry(path, url):
    data = (root/path).read_bytes()
    return {"url": url, "sha256": hashlib.sha256(data).hexdigest(),
            "size": len(data)}
manifest = {"version": version,
  "notes": f"Argutara v{version} (auto-published)",
  "builds": {
    "windows": entry("build/windows/Argutara-windows.zip",
      f"https://argutus.party/play/downloads/Argutara-windows.zip?v={version}"),
    "linux": entry("build/linux/Argutara-linux.zip",
      f"https://argutus.party/play/downloads/Argutara-linux.zip?v={version}"),
    "macos": entry("build/macos/Argutara.zip",
      f"https://argutus.party/play/downloads/Argutara.zip?v={version}"),
    "web": {"url": "https://argutus.party/play/play/"}},
  "previous": {}}
apk = root/"build/android/Argutara-android.apk"
if apk.exists() and apk.stat().st_size > 10_000_000:
    manifest["builds"]["android"] = entry(
      "build/android/Argutara-android.apk",
      f"https://argutus.party/play/downloads/Argutara-android.apk?v={version}")
pathlib.Path("web/version.json").write_text(json.dumps(manifest, indent=2)+"\n")
print("manifest", version)
PYEOF
SITE_STAGE="$PWD/build/.publish-site"
rm -rf "$SITE_STAGE" && mkdir -p "$SITE_STAGE/play/play" "$SITE_STAGE/play/downloads"
cp -r web/* "$SITE_STAGE/play/"
cp -r build/web/* "$SITE_STAGE/play/play/"
cp build/windows/Argutara.exe build/windows/Argutara-windows.zip \
   build/linux/Argutara.x86_64 build/linux/Argutara-linux.zip \
   build/linux/libargutus_gdext.so build/macos/Argutara.zip \
   build/macos/Argutara-macos.tar.gz \
   "$SITE_STAGE/play/downloads/"
[ -f build/android/Argutara-android.apk ] && \
  cp build/android/Argutara-android.apk "$SITE_STAGE/play/downloads/"
# Publish target/SSH options come from the environment or an untracked
# scripts/publish.local.env (gitignored) — never hardcode host addresses,
# usernames, or key paths in this public repo.
#   ARGUTARA_PUBLISH_TARGET   rsync destination, user@host:/path/
#   ARGUTARA_PUBLISH_SSH_OPTS extra ssh options (proxy, identity, ...)
[ -f scripts/publish.local.env ] && . scripts/publish.local.env
: "${ARGUTARA_PUBLISH_TARGET:?set ARGUTARA_PUBLISH_TARGET=user@host:/path/ (or scripts/publish.local.env)}"
rsync -az -e "ssh ${ARGUTARA_PUBLISH_SSH_OPTS:-}" \
  "$SITE_STAGE"/ "$ARGUTARA_PUBLISH_TARGET"
for u in https://argutus.party/play/ https://argutus.party/play/version.json https://argutus.party/ https://book.argutus.party/; do
  code=$(curl -s -o /dev/null -w "%{http_code}" "$u"); echo "$u $code"
  [ "$code" = 200 ] || exit 1
done
# Prove the live mac artifact is the one we just built, not a stale
# Cloudflare cache entry: download the cache-busted URL users get
# and compare SHA-256 against the local zip.
mkdir -p build/.tmp
curl -sf "https://argutus.party/play/downloads/Argutara.zip?v=$VERSION" \
  -o build/.tmp/live-Argutara.zip
LOCAL_SHA=$(sha256sum build/macos/Argutara.zip | cut -d' ' -f1)
LIVE_SHA=$(sha256sum build/.tmp/live-Argutara.zip | cut -d' ' -f1)
echo "mac zip local $LOCAL_SHA live $LIVE_SHA"
[ "$LOCAL_SHA" = "$LIVE_SHA" ] || { echo "ABORT: live mac zip != local" >&2; exit 1; }
echo "PUBLISHED v$(grep -o 'VERSION := \"[^\"]*\"' godot/scripts/updater.gd)"
