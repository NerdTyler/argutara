# Quest route — Gradle alternatives, proven on the VM (Lane C)

Status: a structurally complete Quest APK now builds on this VM
without Gradle (`scripts/quest_manual_apk.py`, output
`build/quest/Argutara-Quest.apk`, 44.3 MB, debug-signed sideload).
It is **not headset-tested** — no Quest is attached to the VM.
Tyler's headset is the real test; install with
`adb install -r build/quest/Argutara-Quest.apk` (developer mode).

## What was wrong before

Preset "Meta Quest (OpenXR)" used `gradle_build/use_gradle_build=true`.
The Gradle route needs the wrapper distribution, AGP 8.13.2,
Kotlin 2.1.21, androidx deps, and NDK 29.0.14206865 resolved from
google()/mavenCentral()/plugins.gradle.org. Curl reaches those
hosts fine through the egress proxy; Java tooling does not auth to
the proxy without proxy systemProps + truststore + IPv4 surgery
(same trap as Maven, see workspace AGENTS.md), and no NDK is
installed. The preset also had no vendors addon in the project,
so even a successful Gradle build was not guaranteed to contain
the Meta plugin.

## Route A: non-Gradle export alone — builds, but flat only (proven)

Flipping the Quest preset to `use_gradle_build=false` (the phone
APK route) exports successfully in ~25 s, arm64-only, 39.9 MB.
But Godot silently ignores `xr_mode=1` on this route: the
manifest is the flat phone manifest (no `com.oculus.*` meta-data,
no VR category, no headtracking feature), and there is no
`libopenxr_loader.so` — the engine dlopens that exact name
(verified in `libgodot_android.so` strings), so OpenXR init would
fail and the game would fall back flat. Installable on Quest as a
2D panel app at best. Not a VR build; do not ship it as one.

## Route B: manual SDK splice — implemented, structurally verified

`python3 scripts/quest_manual_apk.py --export` does the whole
thing with SDK build-tools only (aapt2/d8/zipalign/apksigner, the
same manual SDK pattern as the phone APK):

1. Godot non-Gradle Quest export (preset flipped, restored after).
2. Pinned vendor inputs, SHA-256 verified, cached in
   `build/quest/vendor/` (gitignored). Versions are the Godot 4.8
   template's own pins from `godot/android/build/config.gradle`:
   - godot-openxr-vendors 5.2.1-stable addon zip (GitHub release)
     → Meta AAR: `libgodotopenxrvendors.so`, plugin classes,
     `plugin.gdextension`.
   - Khronos `openxr_loader_for_android` 1.1.63 AAR (Maven
     Central, fetched by curl — no Gradle resolution) →
     `libopenxr_loader.so`. This is the loader dependency the
     template's build.gradle would pull; the vendors AAR
     deliberately does not bundle it.
3. Plugin `classes.jar` dexed with d8 → next free `classesN.dex`
   (multidex; minSdk 24).
4. Binary `AndroidManifest.xml` patched in place (AXML re-encode):
   Meta AAR entries — `com.oculus.supportedDevices`
   (quest2|questpro|quest3|quest3s), `com.oculus.vr.focusaware`,
   the three `org.godotengine.plugin.v2.*` meta-data,
   `android.hardware.vr.headtracking`, Khronos OpenXR
   permissions + runtime-broker `<queries>` — plus
   `com.oculus.intent.category.VR` on the launcher intent-filter
   so Quest starts it immersive, not as a panel.
5. zipalign, debug-sign, then verify: apksigner v2/v3 verify,
   zipalign check, aapt2 manifest dump contains every Quest
   entry, spliced libs/dex/assets present. Any miss aborts.

Game-side fixes that had to land with it, or the APK would still
start flat: `xr/openxr/enabled=true` in project.godot (without it
the OpenXR interface never registers), and `try_enable_vr()`
auto-tries on Android (a Quest launch passes no `--vr` arg;
desktop stays `--vr`-gated, phones without a runtime fall back
flat).

Known deltas / honest blockers:

- **No headset test.** Structural verification only. First real
  run may still hit: plugin gdextension loading from the spliced
  assets path, OpenXR + GL Compatibility renderer on Quest
  (untested combination — if it fails, the fix is a Mobile/
  Vulkan renderer preset for Quest, not a global flip), and
  controller/action-map behavior.
- The Meta AAR's `<horizonos:uses-horizonos-sdk>` element is not
  spliced (unknown namespace for aapt2; optional for sideloaded
  immersive apps, required only for Horizon OS SDK targeting).
- Debug-signed sideload only; no store submission path.
- Not wired into `scripts/publish.sh` — publish stays Tyler-gated.

## Route C: fix Gradle — possible, not needed unless B fails on device

Temurin JDK 21 is in `~/workspace/jdks`, SDK build-tools 36.1.0 +
platforms 34/36 are installed. Missing: NDK 29.0.14206865,
Gradle 8.14.5 distribution, and Java proxy config
(`~/.gradle/gradle.properties` systemProps from the proxy env —
never commit those credentials — plus the hatch truststore and
`-Djava.net.preferIPv4Stack=true`). The vendors addon would also
need to live in `godot/addons/` with the Meta plugin enabled in
the preset. Worth doing only if the manual splice fails on a
real headset in a way that points at packaging.

## Route D: build the loader with the NDK — rejected

No NDK installed, and a self-built Khronos loader gains nothing
over the official 1.1.63 AAR (same broker-based runtime
discovery). The manual route is "like the Android APK" precisely
because it needs no NDK and no dependency resolution.

## Threaded meshing

Was: "NOT adopted — Rust meshing + 3 ms budget holds frame."
Now adopted with proof; see docs/THREADED_MESHING.md. Quest is
the main beneficiary (weak CPU, 72–90 Hz frame budget): mesh
computation leaves the main thread entirely, snapshot+upload
stay inside the same 3 ms slice.
