# VR — Meta Quest + SteamVR (OpenXR)

Tyler ruling: VR for Quest (sideload APK) AND SteamVR users, same
OpenXR implementation, motion-controller full parity (break/place/
move/menu), comfort (snap turn, vignette, seated/standing), flat
default, `--vr` flag or home-screen offer when a runtime is present.

Status honestly: OpenXR init code path ships (`xr/openxr/enabled`
in project.godot; `--vr` on desktop, auto-try on Android since a
Quest launch passes no args; flat mode if no runtime). Quest APK
builds on the VM without Gradle via the manual SDK splice in
`scripts/quest_manual_apk.py` (docs/QUEST.md) — structurally
verified, debug-signed sideload. No headset hardware test
possible from the VM: Tyler's headset is the real test, including
whether OpenXR + GL Compatibility renderer works on Quest. Controller bindings target
Quest Touch / Index / Vive wands via OpenXR action sets (Godot
default action map); performance preset = Performance shader +
reduced chunk radius recommendation for Quest GPU.

SteamVR setup: install SteamVR, set it as OpenXR runtime, launch
Argutara with `--vr`; if no runtime/headset, game starts flat
and says so.
