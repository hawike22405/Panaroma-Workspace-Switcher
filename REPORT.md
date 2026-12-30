# Complete Report — Panorama Overview + ABI/Lifecycle Hardening

**Date:** 30 December 2026
**Branch:** `panorama-overview`, based on `92c028b` ("Show desktop brings windows back after you leave the desktop")
**Author's note:** This file is the pushed record of everything done in the
2026-12-30 working session: the Panorama feature implementation, the
post-crash hardening, every crash that occurred, where the evidence lives,
and the exact state of the machine at push time. Nothing was committed or
activated before this push except as described below.

> **⚠ READ FIRST — current build must not be activated for Panorama.**
> The panorama render path in this commit **crashes the compositor
> (SIGSEGV) when the overview is opened in panorama mode** — see the 15:38
> crash (`crash-reports/hyprlandCrashReport1775.txt`). All unit/sandbox tests
> pass, but live GL pass composition was never exercised in a nested session.
> The packaged `/usr/lib/hyprland/plugins/hyprdrive.so` remains the safe,
> known-good build. At push time the running session has **no hyprdrive
> loaded** and `user.lua`'s load line still points at the removed local build
> (pending a Settings toggle — see §7).

---

## 1. What was done

### 1A. Panorama overview feature

Goal (from the master prompt in `Downloads/Arch Setup/FEATURES(EXP.)/`):
rebuild the Panaroma Workspace Switcher as a native 3D curved panorama
**inside Hyprdrive's overview**, without touching Ryoku/Hyprland's default
workspace switching outside the overview.

Implemented:

- `src/overview/PanoramaModel.hpp/.cpp` — card ring: angles, snapping,
  velocity, detent warp `g(u)=u-(K/2π)sin(2πu)`, finger-delta→angle.
- `src/overview/PanoramaMath.hpp/.cpp` — projection/inverse for hit testing,
  card MVP (placeholder-quality math — see §6).
- `src/overview/PanoramaRender.hpp/.cpp` — per-card framebuffers, GLSL ES
  3.00 shader (ported from the old `panorama.frag`, compiled like `Ripple.cpp`),
  custom pass element, back-to-front drawing. Live cards render via a callback
  into the overview's own background/live passes (see §6 for why this crashed).
- Config keys under `plugin:hyprdrive:` — `overview_style` (`grid` default |
  `panorama`) plus `panorama:curve|gap|zoom_out|shrink|depth_fade|
  swipe_distance|commit_threshold|wrap|live_neighbors` (defaults per spec there).
- Gesture integration (`OverviewSwipe.cpp` branches): 3-finger horizontal
  swipe **only while the overview is open** rotates the ring with detent +
  velocity fling + settle; outside the overview the gesture falls through to
  Hyprland's native workspace swipe untouched. No resting-fingers watchdog.
- Mouse (`OverviewInput.cpp`): wheel = one card per notch; backdrop drag
  (left-drag on empty space, `SBackdropDrag` + `isPointOverBackdrop()` in
  `OverviewHit.cpp`) rotates 1:1. Window drag/swap, search, strip, keyboard
  navigation are inherited unchanged from grid mode.
- Reduced motion: panorama branch requires `Config::motionEnabled()`;
  `anim_scale=0` falls back to grid.

### 1B. Post-crash hardening (after the 12:15–13:00 incidents)

- **Lifecycle state machine** (`src/core/Lifecycle.hpp`): Uninitialized →
  Initializing → Ready → ShuttingDown → Stopped, plus Failed. Shutdown is a
  latch; `markReady` cannot resurrect it.
- **Config safety** (`src/core/Config.hpp/.cpp`): `valueRef()` returns an
  unbound dummy (`good()==false`) for `plugin:` keys outside Ready instead of
  binding (binding an unregistered key aborts Hyprland in
  `CConfigValue::bindInternal`); `getValue()` returns defaults outside Ready;
  all 49 direct-`valueRef` getters return their *registered default* when not
  Ready, before their static handle initializes.
- **Async entry-point gates**: icon-warmer `warmTick`, `agentTerminal` host
  callbacks (registered in `main.cpp`), `Mosaic::onMove`, and the
  `render.pre` hook check `configReady()` before touching configuration.
- **Shutdown order** (`main.cpp`): PLUGIN_EXIT latches ShuttingDown and stops
  the warm timer **first**; `markConfigStopped()` runs before the final
  config reload. Previously the timer stopped near the end of teardown.
- **Duplicate-instance guard** (`src/core/PluginMaps.hpp` + `PLUGIN_INIT`):
  scans `/proc/self/maps` and refuses to load (throws, same rejection as a
  version mismatch) if a *different* `hyprdrive.so` is already mapped —
  visible across copies, unlike a static flag. Runs before any hook/key
  registration.
- **ABI manifest** (`scripts/generate-build-manifest.sh`, Makefile wiring):
  client hash derived from `/usr/include/hyprland/src/version.h` using
  upstream's exact formula (`PluginAPI.hpp`: `commit_aq_{stripPatch}…`),
  emitted as `build/BuildManifest.hpp` at compile time and
  `hyprdrive.manifest.json` (sha256, size, revisions, timestamp, compiler)
  at link time. Verified byte-identical to `hyprctl version` and the packaged
  `hyprdrive.abi` receipt. The plugin logs `build <ver> abi <BUILD> (running <HASH>)`
  at INFO on init.
- **Transactional installer** (`scripts/install.sh`, `scripts/abi-compat.sh`,
  `scripts/status.sh`, `scripts/reinstall.sh`): flock, prerequisite +
  sha256 + symcheck verification, three-ABI decision (ACTIVATE / STAGE /
  REFUSE_STALE), duplicate-load refusal (with migration of the legacy
  dual-load block `-- ryoku-hyprdrive-panorama-load`), single timestamped
  backup per run, atomic renames, Lua syntax check, Ryoku `plugins sync` as
  the sole load selector with post-install single-load verification, and
  automatic rollback on any failure. `reinstall.sh` no longer issues live
  plugin unload/load commands.
- **Docs/CI**: `docs/ABI-COMPATIBILITY.md` (design, decision matrix,
  supported-version policy), README install/TTY-recovery rewrite,
  `PROGRESS.md`/`GATES.md` session records, `.github/workflows/check.yml`
  (pure host tests ± ASan, shell/Lua syntax, shellcheck, manifest fixture,
  installer sandbox suite — not yet run on GitHub).

### 1C. Activation attempt (supervised, 15:15–15:38)

1. `install.sh --activate` → real Ryoku `plugins sync` did **not** switch the
   load to the local build; installer verification failed closed and
   **rolled back completely**. Session untouched.
2. User toggled Hyprdrive off→on in Ryoku Settings; that regenerated Ryoku's
   block onto the built local path and hot-loaded the panorama build
   (`92c028b2aebe-dirty`). Sync alone does not select a fork build; the
   Settings save flow does.
3. `install.sh --activate` → success (single local load verified, panorama
   config block added below Ryoku's block, Lua valid, backup
   `20261230-151534`). `overview_style=panorama` live.
4. Rebuilt with wiring fixes + `SCROLLOVERVIEW_BUILD_VERSION=panorama-wip1`,
   reinstalled, hot-swapped (unload→load→reload; all clean, new handle,
   version `panorama-wip1`).
5. Smoke test: synthetic 3-finger-up opened the overview → **IFramebuffer live
   rendering crashed the compositor** (§3, crash 4). Screenshot taken during
   the crash also showed broken panorama geometry (scattered triangles —
   placeholder MVP math).

Recovery performed immediately after: unloaded the crashing build from the
auto-restarted session, removed local build files (backed up), stripped the
panorama config block. A `sync`-based revert to packaged did not work
(selection is sticky — see §5), so **at push time the running session has no
hyprdrive loaded and `user.lua:101` still points at the removed local `.so`**
(`pcall` makes this a safe no-op). One Settings toggle off→on restores the
packaged build (see §7).

---

## 2. Crash chronology (all reports in `crash-reports/`)

Originals: `~/.cache/hyprland/hyprlandCrashReport{1786,3139639,1775}.txt`;
copies in this push under `crash-reports/`. Coredumps via `coredumpctl list`.

| # | Time (IST) | Signal | Report | Root cause (verified in source) |
|---|---|---|---|---|
| 1 | 12:41:27 | SIGABRT (PID 1786) | `hyprlandCrashReport1786.txt` | `warmTick → … → getSearchTerminal → valueRef<std::string>("plugin:hyprdrive:search:terminal")` binding an unregistered key during live hot-swap. Contributing: hooks installed long before `registerConfig()`, lifecycle bool never cleared, warm timer stopped late in `PLUGIN_EXIT`. |
| 2 | 12:43:28 | SIGABRT (PID 3139639) | `hyprlandCrashReport3139639.txt` | Dual-load: a second `hl.plugin.load` for `~/.local/…/hyprdrive.so` above Ryoku's packaged load mapped **both** copies; they contended on `plugin:hyprdrive:*` and aborted in `Mosaic::onMove` on mouse move. |
| 3 | 12:47–13:00 | — (no crash) | `pacman.log` + screenshots | Partial Arch transaction: `ryoku-hyprdrive` hg_0.9 landed 12:47 over a running hg_0.8 compositor → repeated "Version mismatch" banners until Hyprland/hyprgraphics hg_0.9 landed 13:00. |
| — | 12:15–12:38 | — (installer failure) | terminal output | Installer grepped the `.so` for `Version ABI string:` (assembled at runtime, not a literal) and would have overwritten Ryoku's managed block. |
| 4 | 15:38:13 | SIGSEGV (PID 1775) | `hyprlandCrashReport1775.txt` | **This session's panorama smoke test.** `COverview::render → renderPanorama → drawPanorama → renderCardToFB → renderWorkspaceLive → renderWindowLive → flushPass → COverviewShadowPassElement::draw → renderRoundedShadow` segfaulted. Cause: live window rendering was invoked into a temp framebuffer *inside* the active render pass; the nested `flushPass` executed outer-pass elements (incl. shadows) against the wrong target/context. Secondary: placeholder MVP math produced degenerate triangles (screenshot). |

Notably **not** crashes: kernel/NVIDIA `NVRM` lines recur independently and
appear in none of the backtraces; panorama *math* (angles/detent) was not the
crash cause in #4 — pass composition was.

---

## 3. Test results (what was actually run)

| Test | Result |
|---|---|
| `make clean && make check` (final wip1 build) | **PASS** — symcheck 1092 symbols OK; all host suites OK; `abi_compat_test` 47/47 |
| `HOST_TEST_SANITIZE=1 bash tests/host_tests.sh` | **PASS** — 62 binaries OK, no sanitizer reports |
| `lifecycle_test` / `plugin_maps_test` | 30 / 12 checks pass (incl. ASan/UBSan) |
| `tests/abi_compat_test.sh` (sandboxed, stubbed Ryoku/Hyprland) | 47 checks, 0 failed — activate, idempotency, block byte-preservation, stage-for-next-login, stale/duplicate refusal, legacy migration, dry-run purity, uninstall, lock, Lua validity |
| Manifest vs artifact | clientHash == installed ABI == packaged receipt; sha256/size match |
| Live status (pre-activation) | running == installed (hg_0.9), exactly 1 packaged load, exit 0 |
| Live overview smoke test (wip1) | **FAIL — compositor SIGSEGV** (crash #4 above) |

The passing suites cover pure logic and installer behaviour. **No test in
this tree exercises live GL pass composition** (there is no nested/headless
rig under `tests/rig/`), which is exactly where crash #4 lived. One
regression was caught by the suite during the session and fixed before push:
including `Config.hpp` in `SearchBackend.cpp` broke its Config-free host
test; the lifecycle guard now lives at the host-callback registration in
`main.cpp`.

---

## 4. File inventory

New: `src/overview/Panorama{Model,Math,Render}.{hpp,cpp}`,
`src/core/Lifecycle.hpp`, `src/core/PluginMaps.hpp`,
`scripts/{abi-compat,generate-build-manifest,install,status,reinstall}.sh`,
`tests/unit/{lifecycle,plugin_maps}_test.cpp`, `tests/abi_compat_test.sh`,
`docs/ABI-COMPATIBILITY.md`, `REPORT.md` (this file), `PROGRESS.md`,
`GATES.md`, `.github/workflows/check.yml`, `crash-reports/*.txt`.
Modified: `Makefile`, `.gitignore`, `README.md`, `docs/CONFIG.md` (regenerated),
`src/core/Config.{cpp,hpp}`, `src/core/PluginParts.hpp`, `src/core/main.cpp`,
`src/overview/{Overview,OverviewHit,OverviewInput,OverviewLifecycle,OverviewRender,OverviewSwipe}.{cpp,hpp}` (as named),
`src/layout/MosaicGestures.cpp`, `src/search/SearchBackend.cpp`,
`tests/host_tests.sh`.

Build artifacts (gitignored, machine-local): `hyprdrive.so`,
`hyprdrive.manifest.json`, `build/`.

Key machine-local locations (not in git):

- Crash originals: `~/.cache/hyprland/hyprlandCrashReport{1786,3139639,1775}.txt`
- Installer backups: `~/.local/state/hyprdrive/install-backups/<timestamp>/`
  (incl. `manual-recovery-20261230-154209/` — removed wip1 build + configs)
- Build/test logs: `/tmp/hyprdrive-build-check*.log`, `/tmp/hyprdrive-asan.log`
- Screenshot: `/tmp/panorama-overview.png`
- Local repo build: `~/ryoku-hyprdrive/hyprdrive.so` (wip1, **do not activate**)

---

## 5. Ryoku selection semantics (learned the hard way)

- `ryoku-wm-hyprland plugins sync` propagates Settings content and
  **preserves the existing load path**; it does not switch packaged↔local.
- Path selection happens on Settings save / hub rebuild flows
  (`builtForThisHyprland` in the wm binary; `plugin-builds.json` signature
  was empty throughout). Hub's *listing* derives `source=built` from files
  alone, which is not the same as sync selecting it.
- The Settings off→on toggle is the supported way to switch selections.
  The installer therefore treats sync as verifier, never as selector, and
  rolls back (leaving a clear message) when the single load does not point
  where expected. Uninstall-to-packaged likewise requires the toggle when
  selection is sticky.

---

## 6. Required fixes before re-activation (in order)

1. **Replace live-into-FB rendering.** Do not call the overview's live window
   passes into a bound temp FB mid-pass. Planned approach: draw each card's
   wallpaper quad in the main pass (custom shader pass, correct homography
   from projected corners), then draw its windows live in the main pass with
   boxes projected+billed through the same corners (grid's proven path, new
   boxes). Fail-closed fallback to grid on any panorama error.
2. **Fix projection math.** Replace placeholder `cardMVP`/`projectCard` with a
   defined ring projection (card centres on a cylinder, perspective divide)
   and its inverse; add golden-value host tests (`tests/unit/geometry_test.cpp`
   style) for 1–11+ cards, ends, velocity, hit-test round-trips, overflow ids
   (`src/desktops/Row.hpp` blocks of ten — never `current ± 1`).
3. **Rebuild ring on workspace-set changes** while open (currently built once
   per open in the constructor).
4. **Test in a nested Hyprland session first.** No rig exists in-tree; create
   or borrow one (headless `Hyprland` + `hyprctl` synthetic gestures per
   `docs/DEBUG.md`) and gate activation on: progress-0 pixel match, frame
   budget on the target GPU, no frames at rest, open/close stability.
5. Re-activate only via login (user-controlled), never by smoke-opening the
   overview in the primary session again.

---

## 7. Recovery (do this first on the affected machine)

Current state at push time: running session has **no hyprdrive loaded**;
`~/.config/hypr/user.lua` line 101 loads the (removed) local path under
`pcall` (safe no-op); panorama config block already stripped.

1. Ryoku Settings → Windows → Hyprdrive: toggle **off**, then **on**, Save.
   (Regenerates the block onto the packaged build; local files are gone.)
2. Verify: `bash scripts/status.sh` → 1 load → `/usr/lib/…/hyprdrive.so`;
   `hyprctl plugins list` after login/reload shows `92c028b2aebe`.
3. Or from a TTY: `bash scripts/install.sh --uninstall` is **not** sufficient
   alone (sync preserves a stale local selection — §5); the Settings toggle
   in step 1 is the reliable restore. Manual fallback: remove the local
   files (already done) and set the single load line to the packaged path
   only as a last resort, knowing Ryoku owns that block.

Until step 1 is done, do not `hyprctl reload` expecting hyprdrive to appear.

---

## 8. Supported versions

Compatibility is hash-equality, not a version range. Verified only for:
Hyprland 0.57.2 (`11cbc6c5…ae6947`) with aq 0.16 / hu 0.14 / hg 0.9 /
hc 0.1 / hlg 0.6. Any other combination must be rebuilt against its headers
and re-verified (see `docs/ABI-COMPATIBILITY.md`). The packaged build's own
hash check remains the last line of defence at load time.
