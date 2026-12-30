# Hyprdrive Hardening — Persistent Progress

_Last updated: 2026-12-30 (Phase 6 complete; Phase 7 report delivered in chat)_
_Branch: `panorama-overview` · Base: `92c028b` · Session: packaged hg_0.9 build running, untouched_

## How to resume

Read this file, then `docs/ABI-COMPATIBILITY.md`, then `git status`. Do **not**
hot-swap plugins, reload config, restart Hyprland, update packages, or install
the local build without explicit user approval (Phase 8 gate). The running
session currently loads `/usr/lib/hyprland/plugins/hyprdrive.so` (hg_0.9) via
Ryoku's managed block; there is no local `hyprdrive.so` override.

## Completed

### Phase 1 — Forensic audit (verified against source, not just the report)
- [x] `scripts/install.sh` (pre-fix) grepped the `.so` for `Version ABI string:` — impossible: hash is `std::format`-assembled at runtime (`PluginAPI.hpp:395-405`). It also targeted Ryoku's markers.
- [x] The user's post-crash `install.sh` edit inserted a *second* `hl.plugin.load` above Ryoku's block → dual-load crash #2 mechanism confirmed in the script as found.
- [x] Crash #1 path confirmed: `warmTick` (`OverviewRender.cpp:515`) → `warmSearchItems` → `promptAllAgents` → `agentReady` → `agentTerminal` (`SearchBackend.cpp:114`) → `getSearchTerminal()` → `getValue` → `valueRef<std::string>` → `CConfigValue` constructor **binds** (`ConfigValue.hpp:43-49`); binding an unregistered `plugin:` key aborts. Hooks are installed at `main.cpp:187-268`, `registerConfig()` only at `:416`; `g_pluginKeysRegistered` was never cleared on shutdown; `stopIconWarmer()` ran near the *end* of `PLUGIN_EXIT`.
- [x] Crash #2 path confirmed: `Mosaic::onMove` (`MosaicGestures.cpp:1222`) through `CConfigValue<std::string>::operator*()` with both copies mapped; no cross-copy duplicate detection existed.
- [x] 45 direct-`valueRef` getters in `Config.cpp` bind with no readiness guard at all.
- [x] Environment: Hyprland 0.57.2 (`11cbc6c5…`), hg_0.9 stack installed **and running**; `ryoku-hub desktop plugins list` JSON reports live ABI == headers ABI; packaged `hyprdrive.abi` receipt matches `hyprctl version` exactly. No local hyprdrive override present. Other plugins (hyprglass etc.) are packaged/running, not stale locals.

### Phase 2 — ABI validation + duplicate-load prevention
- [x] `scripts/generate-build-manifest.sh`: ABI derived from `/usr/include/hyprland/src/version.h` with upstream's exact `stripPatch`; `--installed-abi`, `--header`, `--write` (JSON + sha256) modes. Verified byte-identical to `hyprctl version` and the packaged receipt.
- [x] Makefile: `build/BuildManifest.hpp` generated at compile time; `hyprdrive.manifest.json` written after strip, before symcheck; manifest removed by `make clean`; gitignored.
- [x] `src/core/PluginMaps.hpp`: parses `/proc/self/maps`, finds a *foreign* `hyprdrive.so` by canonical path (deleted mappings and `./` spellings handled).
- [x] `PLUGIN_INIT`: lifecycle begin → maps duplicate guard (throws before any hook/key registration) → existing hash check (now also `markConfigFailed()`).
- [x] Build log line: `build <version> abi <BUILD_ABI> (running <CLIENT_HASH>)` at INFO.

### Phase 3 — Configuration lifecycle + async safety
- [x] `src/core/Lifecycle.hpp`: Uninitialized→Initializing→Ready→ShuttingDown→Stopped, Failed latch; `markReady` cannot resurrect ShuttingDown; shutdown is monotonic.
- [x] `Config.hpp`: `valueRef()` returns an unbound dummy (`good()==false`) for `plugin:` keys outside Ready (never binds); `earlyPluginKey` is lifecycle-based; `configReady()/beginConfigShutdown()/markConfigStopped()/markConfigFailed()/beginPluginInit()` helpers; `g_pluginKeysRegistered` now mirrors lifecycle.
- [x] `Config.cpp`: `registerConfig()` → `markConfigReady()`; readiness guard returning the *registered default* added to all 49 direct getters (mechanical transform, diff-reviewed).
- [x] Entry-point gates: `warmTick` (reschedules, touches nothing), `agentTerminal()` (returns not-ok), `Mosaic::onMove`, `render.pre` hook.
- [x] `PLUGIN_EXIT`: lifecycle latch + `stopIconWarmer()` **first** (removed the late duplicate call); `markConfigStopped()` before the final `HyprlandAPI::reloadConfig()`.

### Phase 4 — Transactional installation + Ryoku integration
- [x] `scripts/abi-compat.sh`: running/installed/artifact ABI sources (Ryoku JSON → hyprctl fallback; version.h via manifest script), `hd_decision()` (ACTIVATE/STAGE/REFUSE_STALE), load-declaration scanner (comments skipped, getenv-concat expanded), manifest sha verification.
- [x] `scripts/install.sh` rewritten: flock, prerequisite/sha256/symcheck verification, running≠installed staging, duplicate-load refusal, legacy dual-load block migration, single timestamped backup, atomic renames, Lua syntax check, Ryoku `plugins sync` as sole selector + post-install single-load verification, automatic rollback. Receipt name fixed to Ryoku's `hyprdrive.abi` (caught by live `status.sh` run).
- [x] `scripts/status.sh` rewritten: read-only diagnosis (three ABIs, local/packaged artifacts, load scan, other local plugins stale report). Verified live: exit 0, packaged matches installed, exactly one load.
- [x] `scripts/reinstall.sh` rewritten: build + install only; **no live plugin unload/load commands** (that was a crash cause).

### Phase 5 — Update handling + recovery (design implemented, hooks deliberately not installed)
- [x] Partial-upgrade state (running ≠ installed) is a first-class decision (STAGE) with explicit user messaging; no auto-reload, no auto-sync on mismatch.
- [x] Fail-closed activation: incompatible artifact → packaged build remains the single load; duplicate state → installer refuses before touching anything; verified single-load postcondition or rollback.
- [x] TTY recovery rewritten in README around `install.sh --uninstall` + Ryoku sync.
- [x] No pacman hook installed (documented manual step in `docs/ABI-COMPATIBILITY.md`, §Package updates).

### Phase 6 — Regression tests ✅
- [x] `tests/unit/lifecycle_test.cpp` — 30 checks pass (also under ASan/UBSan).
- [x] `tests/unit/plugin_maps_test.cpp` — 12 checks pass (also under ASan/UBSan).
- [x] `tests/abi_compat_test.sh` — 47 checks, 0 failed (sandboxed, stubbed Ryoku/Hyprland): activate, idempotency, block byte-preservation, stage-for-next-login, stale refusal, duplicate refusal, legacy migration, dry-run purity, uninstall-to-packaged, install lock, Lua validity.
- [x] `make check` now includes host tests + abi suite. CI workflow added (`.github/workflows/check.yml`): shell syntax, shellcheck, pure host tests ± ASan, manifest derivation fixture, abi suite. (Not yet run on GitHub.)
- [x] Full `make clean && make check` — **PASS** (EXIT=0): symcheck 1092 symbols OK; all host suites OK incl. lifecycle/plugin_maps; abi_compat 47/47. One regression found & fixed during this run: `search_backend_test` build breakage from including `Config.hpp` in `SearchBackend.cpp` — guard moved to the host-callback registration in `main.cpp` (that file must stay Config-free for host tests, per its SHost design).
- [x] Full-suite ASan/UBSan (`HOST_TEST_SANITIZE=1 bash tests/host_tests.sh`) — **PASS** (EXIT=0, 62 binaries OK, no sanitizer reports).
- [x] Manifest verification on the built artifact: JSON valid, `clientHash` == installed ABI == packaged receipt, sha256 + size match the `.so`.
- [ ] Nested-session runtime test — **blocked**: no headless rig in this tree (`tests/rig/` absent). Reported as untested, not passed.

## Pending

- [x] Phase 6 completion: build/check PASS, full ASan PASS, manifest verified (see log below).
- [x] Phase 7: final diff review done; `docs/ABI-COMPATIBILITY.md` written; final report delivered in chat.
- [x] Phase 8 (user-supervised activation): **DONE 2026-12-30** — installer alone could not switch the load (real `ryoku-wm-hyprland plugins sync` kept the packaged path; fail-closed rollback verified live). User toggled Hyprdrive off→on in Ryoku Settings; that regenerated the block onto the built local path and hot-loaded the panorama build. `install.sh --activate` then succeeded: backup `20261230-151534`, single local load verified, panorama block added below Ryoku's (markers intact), Lua valid. Live checks: running plugin `92c028b2aebe-dirty`, `overview_style` = panorama, debug `frames` responsive and idle (no frames at rest).

## Modified / new files (hardening; panorama files from earlier session also uncommitted)

New: `src/core/Lifecycle.hpp`, `src/core/PluginMaps.hpp`, `scripts/abi-compat.sh`,
`scripts/generate-build-manifest.sh`, `docs/ABI-COMPATIBILITY.md`,
`tests/unit/lifecycle_test.cpp`, `tests/unit/plugin_maps_test.cpp`,
`tests/abi_compat_test.sh`, `.github/workflows/check.yml`, `PROGRESS.md` (this file).
Rewritten: `scripts/install.sh`, `scripts/status.sh`, `scripts/reinstall.sh`, README install section.
Modified: `src/core/Config.hpp`, `src/core/Config.cpp`, `src/core/PluginParts.hpp`,
`src/core/main.cpp`, `src/overview/OverviewRender.cpp`, `src/search/SearchBackend.cpp`,
`src/layout/MosaicGestures.cpp`, `Makefile`, `.gitignore`, `tests/host_tests.sh`, `GATES.md`.

## Unresolved issues / risks

1. **Ryoku sync alone does not select a fork-built local `.so`** — resolved by mechanism discovery: the Settings off→on toggle regenerates the block onto the built path; sync then preserves it. Installer verification caught the mismatch and rolled back before the toggle, and verified success after it. (No forgery of Ryoku state was needed.)
2. **No nested/headless runtime rig** in tree → live gesture/render behaviour of the new binary inside a compositor is untested by automation. PLUGIN_INIT duplicate guard and lifecycle gates are unit/sandbox tested only.
3. **Other-TU direct `valueRef` statics** (Theme/Motion/Mosaic/Window/DropIndicator/FlightBlur/Compat) are covered by entry-point gates + dummy-outside-Ready, but a hypothetical unguarded first call pre-Ready in those TUs would cache the dummy. Mitigated by hook ordering (callbacks gated) — flagged for future audit, not observed reachable.
4. **CI workflow untested on GitHub** (no push performed, by instruction).
5. `shellcheck` unavailable locally — scripts verified with `bash -n` + the 47-check sandbox suite instead.

## Test results log

| When | What | Result |
| --- | --- | --- |
| 2026-12-30 | `lifecycle_test` (normal + ASan/UBSan) | 30 checks, 0 failed |
| 2026-12-30 | `plugin_maps_test` (normal + ASan/UBSan) | 12 checks, 0 failed |
| 2026-12-30 | `tests/abi_compat_test.sh` | 47 checks, 0 failed |
| 2026-12-30 | TU compile smoke (7 hardened TUs) | clean (pre-existing deprecation warnings only) |
| 2026-12-30 | `scripts/status.sh` live | exit 0; running==installed hg_0.9; 1 packaged load |
| 2026-12-30 | `make clean && make check` | PASS (EXIT=0): symcheck 1092 OK, all host suites OK, abi_compat 47/47 |
| 2026-12-30 | Full ASan/UBSan host suite | PASS (EXIT=0, 62 binaries OK) |
| 2026-12-30 | Manifest vs artifact (json/sha256/size) | all match installed ABI |
| 2026-12-30 | `make check` run 1 (pre-fix) | FAIL: search_backend_test build (Config.hpp include) — fixed, see Phase 6 |
