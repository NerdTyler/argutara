#!/usr/bin/env bash
# Argutara Rust bridge (gdext) build — the step publish.sh assumes.
#
# Builds the three desktop bridge libraries publish.sh ships and
# installs them into godot/bin/ (gitignored; a fresh clone has none):
#   godot/bin/libargutus_gdext.so     Linux x86_64, opus feature ON
#   godot/bin/argutus_gdext.dll       Windows x86_64 (zig cross, opus OFF)
#   godot/bin/libargutus_gdext.dylib  macOS universal x86_64+arm64
#                                     (zig cross, opus OFF, llvm-lipo)
# Opus is off for cross targets because opusic-sys needs a cmake C
# toolchain per target; voice falls back to the GDScript ADPCM codec
# there (voice_audio.gd probes opus_available()). Web/Android/Quest
# ship without the bridge and run the GDScript mirror.
#
# Recipe provenance: docs/PERF_AUDIT.md finding #1 — sequential builds
# with -j2 and codegen-units=8. A parallel 3-target build OOM-killed
# on the publish VM; do not "optimize" this back to parallel.
#
# Usage:
#   scripts/build_bridge.sh              # all three targets
#   scripts/build_bridge.sh linux        # one target: linux|windows|macos
#   scripts/build_bridge.sh --check      # verify only, build nothing:
#                                        # Godot pin, toolchain, bridge
#                                        # presence/type/freshness
# Environment:
#   GODOT            Godot binary (default: godot on PATH, else
#                    $HOME/workspace/tools/godot-4.8/Godot_v4.8-stable_linux.x86_64,
#                    the same default publish.sh uses)
#   CARGO_ZIGBUILD   cargo-zigbuild binary (default: on PATH, else
#                    $HOME/workspace/tools/zigbuild-venv/bin/cargo-zigbuild)
#   LLVM_LIPO        llvm-lipo binary (default: llvm-lipo, else
#                    llvm-lipo-23, else /usr/lib/llvm-23/bin/llvm-lipo)
#   JOBS             cargo parallelism (default 2; see OOM note above)
#   ARGUTARA_ALLOW_GODOT_MISMATCH=1
#                    downgrade the pinned-Godot check to a warning
#                    (bridge-only work on a machine without Godot 4.8)
set -euo pipefail
cd "$(dirname "$0")/.."

# --- Pinned toolchain (versions this recipe is proven with) --------
# Godot is a hard pin: godot/project.godot declares config/features
# 4.8 and export templates must match the editor exactly. The gdext
# bridge itself targets the Godot 4.3 API (api-4-3 feature,
# compatibility_minimum = "4.3" in godot/argutus_core.gdextension) —
# that is deliberate, not a mismatch: a 4.3-API bridge loads in 4.8.
PIN_GODOT="4.8.stable"          # proven build: 4.8.stable.official.6b1d9928d
PIN_RUSTC="1.100.0"             # rustc/cargo proven on the publish VM
PIN_CARGO_ZIGBUILD="0.25.1"
PIN_ZIG="0.17.1"                # via python-zig (ziglang wheel)
JOBS=${JOBS:-2}
export CARGO_BUILD_JOBS="$JOBS"
# codegen-units=8 is part of the proven recipe (PERF_AUDIT #1).
export RUSTFLAGS="${RUSTFLAGS:-} -C codegen-units=8"

MODE=all
case "${1:-all}" in
  all|linux|windows|macos) MODE=$1 ;;
  --check) MODE=check ;;
  *) echo "usage: $0 [all|linux|windows|macos|--check]" >&2; exit 2 ;;
esac

fail() { echo "ABORT: $*" >&2; exit 1; }
warn() { echo "WARN: $*" >&2; }

# --- Locate tools ---------------------------------------------------
# Rust lives in ~/.cargo/bin on the publish VM but is not always on
# PATH in non-login shells; add it if cargo is missing.
if ! command -v cargo >/dev/null 2>&1 && [ -x "$HOME/.cargo/bin/cargo" ]; then
  PATH="$HOME/.cargo/bin:$PATH"
fi
command -v cargo >/dev/null 2>&1 || fail "cargo not found.
  Install Rust via https://rustup.rs, then:
    rustup target add x86_64-pc-windows-gnu x86_64-apple-darwin aarch64-apple-darwin"
command -v rustc >/dev/null 2>&1 || fail "rustc not found (see cargo note)"

GODOT=${GODOT:-}
if [ -z "$GODOT" ]; then
  if command -v godot >/dev/null 2>&1; then
    GODOT=$(command -v godot)
  elif [ -x "$HOME/workspace/tools/godot-4.8/Godot_v4.8-stable_linux.x86_64" ]; then
    GODOT="$HOME/workspace/tools/godot-4.8/Godot_v4.8-stable_linux.x86_64"
  fi
fi

CARGO_ZIGBUILD=${CARGO_ZIGBUILD:-}
if [ -z "$CARGO_ZIGBUILD" ]; then
  if command -v cargo-zigbuild >/dev/null 2>&1; then
    CARGO_ZIGBUILD=$(command -v cargo-zigbuild)
  elif [ -x "$HOME/workspace/tools/zigbuild-venv/bin/cargo-zigbuild" ]; then
    CARGO_ZIGBUILD="$HOME/workspace/tools/zigbuild-venv/bin/cargo-zigbuild"
  fi
fi

LLVM_LIPO=${LLVM_LIPO:-}
if [ -z "$LLVM_LIPO" ]; then
  for cand in llvm-lipo llvm-lipo-23 /usr/lib/llvm-23/bin/llvm-lipo; do
    if command -v "$cand" >/dev/null 2>&1; then LLVM_LIPO=$cand; break; fi
  done
fi

# --- Pinned Godot version check -------------------------------------
check_godot() {
  if [ -z "$GODOT" ] || [ ! -x "$GODOT" ]; then
    if [ "${ARGUTARA_ALLOW_GODOT_MISMATCH:-}" = 1 ]; then
      warn "Godot not found; continuing (ARGUTARA_ALLOW_GODOT_MISMATCH=1)"
      return
    fi
    fail "Godot $PIN_GODOT not found.
  Download the standard (non-.NET) Godot 4.8 stable editor for your OS
  from https://godotengine.org/download/archive/ and either put it on
  PATH as 'godot' or set GODOT=/path/to/Godot. Export templates must
  match exactly (Editor > Manage Export Templates, or install the
  4.8.stable .tpz). Set ARGUTARA_ALLOW_GODOT_MISMATCH=1 to build the
  bridge without Godot present."
  fi
  local ver
  ver=$("$GODOT" --version 2>/dev/null | head -n1 || true)
  echo "godot: $GODOT ($ver)"
  case "$ver" in
    "$PIN_GODOT"*) ;;
    *)
      if [ "${ARGUTARA_ALLOW_GODOT_MISMATCH:-}" = 1 ]; then
        warn "Godot $ver != pinned $PIN_GODOT; continuing (override set)"
      else
        fail "Godot version $ver does not match pinned $PIN_GODOT.
  project.godot targets 4.8 and export templates must match the
  editor. Install Godot 4.8 stable or set GODOT to it; override with
  ARGUTARA_ALLOW_GODOT_MISMATCH=1 only for bridge-only work."
      fi
      ;;
  esac
}

check_toolchain() {
  local rustc_ver zb_ver
  rustc_ver=$(rustc --version | awk '{print $2}')
  echo "rustc: $rustc_ver (pinned $PIN_RUSTC)"
  [ "$rustc_ver" = "$PIN_RUSTC" ] || \
    warn "rustc $rustc_ver != pinned $PIN_RUSTC; build may still work, publish should not"
  if [ -n "$CARGO_ZIGBUILD" ]; then
    zb_ver=$("$CARGO_ZIGBUILD" --version 2>/dev/null | awk '{print $2}')
    echo "cargo-zigbuild: $CARGO_ZIGBUILD ($zb_ver, pinned $PIN_CARGO_ZIGBUILD; zig pinned $PIN_ZIG)"
    [ "$zb_ver" = "$PIN_CARGO_ZIGBUILD" ] || \
      warn "cargo-zigbuild $zb_ver != pinned $PIN_CARGO_ZIGBUILD"
  else
    warn "cargo-zigbuild not found (needed for windows/macos targets).
  Install: pip install cargo-zigbuild==$PIN_CARGO_ZIGBUILD ziglang==$PIN_ZIG
  (or set CARGO_ZIGBUILD=/path/to/cargo-zigbuild)"
  fi
  if command -v rustup >/dev/null 2>&1; then
    local installed
    installed=$(rustup target list --installed 2>/dev/null || true)
    for t in x86_64-pc-windows-gnu x86_64-apple-darwin aarch64-apple-darwin; do
      case "$installed" in
        *"$t"*) ;;
        *) warn "rust target $t not installed: rustup target add $t" ;;
      esac
    done
  fi
}

# --- Bridge presence / type / freshness ------------------------------
# A stale bridge ships silently and costs 14-17x meshing speed on
# macOS/Windows (PERF_AUDIT #1), so freshness is checked against the
# newest Rust source, not just existence.
check_bridge_file() {
  local path=$1 want=$2
  [ -f "$path" ] || { echo "MISSING: $path"; return 1; }
  local desc size
  desc=$(file -b "$path" 2>/dev/null || echo unknown)
  size=$(stat -c %s "$path" 2>/dev/null || stat -f %z "$path")
  echo "bridge: $path ($size bytes, $desc)"
  case "$desc" in
    *"$want"*) ;;
    *) echo "WRONG TYPE: $path is not $want" >&2; return 1 ;;
  esac
  local newer
  newer=$(find rust/crates rust/Cargo.toml rust/Cargo.lock \
            -newer "$path" -type f 2>/dev/null | head -n1)
  if [ -n "$newer" ]; then
    echo "STALE: $path is older than $newer — rebuild before publishing" >&2
    return 1
  fi
}

check_all_bridges() {
  local rc=0
  check_bridge_file godot/bin/libargutus_gdext.so "ELF" || rc=1
  check_bridge_file godot/bin/argutus_gdext.dll "PE32+" || rc=1
  check_bridge_file godot/bin/libargutus_gdext.dylib "Mach-O universal" || rc=1
  return $rc
}

# --- Builds (sequential, -j2: see OOM note in header) ----------------
build_linux() {
  echo "== bridge: linux x86_64 (native, opus on)"
  cargo build --release -j "$JOBS" \
    --manifest-path rust/Cargo.toml -p argutus-gdext
  mkdir -p godot/bin
  cp rust/target/release/libargutus_gdext.so godot/bin/
}

build_windows() {
  echo "== bridge: windows x86_64 (zig cross, opus off)"
  [ -n "$CARGO_ZIGBUILD" ] || fail "cargo-zigbuild required for windows target (see --check output)"
  "$CARGO_ZIGBUILD" zigbuild --release -j "$JOBS" \
    --manifest-path rust/Cargo.toml -p argutus-gdext \
    --target x86_64-pc-windows-gnu --no-default-features
  mkdir -p godot/bin
  cp rust/target/x86_64-pc-windows-gnu/release/argutus_gdext.dll godot/bin/
}

build_macos() {
  echo "== bridge: macos universal (zig cross x2 + lipo, opus off)"
  [ -n "$CARGO_ZIGBUILD" ] || fail "cargo-zigbuild required for macos target (see --check output)"
  [ -n "$LLVM_LIPO" ] || fail "llvm-lipo not found (install LLVM tools or set LLVM_LIPO=...)"
  for target in aarch64-apple-darwin x86_64-apple-darwin; do
    "$CARGO_ZIGBUILD" zigbuild --release -j "$JOBS" \
      --manifest-path rust/Cargo.toml -p argutus-gdext \
      --target "$target" --no-default-features
  done
  mkdir -p godot/bin
  "$LLVM_LIPO" -create \
    rust/target/aarch64-apple-darwin/release/libargutus_gdext.dylib \
    rust/target/x86_64-apple-darwin/release/libargutus_gdext.dylib \
    -output godot/bin/libargutus_gdext.dylib
}

check_godot
check_toolchain

if [ "$MODE" = check ]; then
  if check_all_bridges; then
    echo "BRIDGE CHECK OK: godot $PIN_GODOT, all three bridges present, typed, fresh"
  else
    fail "bridge check failed — run scripts/build_bridge.sh before publishing"
  fi
  exit 0
fi

case "$MODE" in
  linux) build_linux ;;
  windows) build_windows ;;
  macos) build_macos ;;
  all) build_linux; build_windows; build_macos ;;
esac

# Verify what we just installed; a partial build must not look done.
rc=0
case "$MODE" in
  linux) check_bridge_file godot/bin/libargutus_gdext.so "ELF" || rc=1 ;;
  windows) check_bridge_file godot/bin/argutus_gdext.dll "PE32+" || rc=1 ;;
  macos) check_bridge_file godot/bin/libargutus_gdext.dylib "Mach-O universal" || rc=1 ;;
  all) check_all_bridges || rc=1 ;;
esac
[ "$rc" = 0 ] || fail "bridge build finished but verification failed"
echo "BRIDGE BUILD OK ($MODE)"
