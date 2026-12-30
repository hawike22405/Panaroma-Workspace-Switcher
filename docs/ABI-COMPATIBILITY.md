# ABI compatibility, lifecycle safety and safe installation

How Hyprdrive (including the Panorama overview) decides whether a build may be
loaded, and how the 2026-12-30 session crashes were engineered out. Read this
before touching `scripts/install.sh`, `src/core/Config.hpp` or `PLUGIN_INIT`.

## The three ABIs

Hyprland's plugin compatibility hash (assembled at runtime by
`__hyprland_api_get_client_hash()` in `PluginAPI.hpp`) is:

```
{GIT_COMMIT_HASH}_aq_{stripPatch(AQUAMARINE_VERSION)}_hu_{stripPatch(HYPRUTILS_VERSION)}
_hg_{stripPatch(HYPRGRAPHICS_VERSION)}_hc_{stripPatch(HYPRCURSOR_VERSION)}
_hlg_{stripPatch(HYPRLANG_VERSION)}
```

`stripPatch` keeps everything before the last `.`. The full string does **not**
exist as a literal in the compiled plugin — never grep the binary for it. Every
consumer derives it from an authoritative source instead:

| ABI | Source |
| --- | --- |
| **running** (the live compositor) | `ryoku-hub desktop plugins list` → `compositor.abi`; fallback: `hyprctl version` |
| **installed** (headers on disk = next login) | `scripts/generate-build-manifest.sh`, parsing `/usr/include/hyprland/src/version.h` — the exact macros the compiler consumed; cross-checked against `compositor.headers` from the same Ryoku JSON and against `pkg-config` (headers win, mismatch warns) |
| **artifact** (the built `.so`) | `hyprdrive.manifest.json`, written at link time next to the `.so`: `clientHash`, library versions, source revision, build timestamp, compiler, artifact sha256 + size |

Decision (`hd_decision` in `scripts/abi-compat.sh`):

| running | installed | artifact | result |
| --- | --- | --- | --- |
| = | = | = | **ACTIVATE** — install, Ryoku sync selects it, config block added |
| ≠ | = | = | **STAGE** — install files only; nothing switched; activate after next login |
| any | any | ≠ installed | **REFUSE_STALE** — change nothing; `make clean && make` against the installed headers |

The running≠installed row is the 2026-12-30 12:47–13:00 partial-upgrade window:
the packaged build matched the *new* headers, the running compositor was still
the *old* build, and every source of truth disagreed with one other. The
installer now names that state instead of picking a side.

## Exactly one load, selected by Ryoku

`/usr/lib/hyprland/plugins/hyprdrive.so` and
`~/.local/lib/hyprland/plugins/hyprdrive.so` must never be loaded in the same
Hyprland process: two copies each register the same `plugin:hyprdrive:*` keys
and hooks, and the second mouse move aborted the compositor. Three layers now
prevent it:

1. **Installer**: refuses to run with more than one active load declaration in
   the scanned Lua files (comments ignored). It never writes a load line when
   Ryoku's `-- ryoku-hyprdrive:begin/end` block exists — `ryoku-wm-hyprland
   plugins sync` is the only selector, and the post-install scan verifies
   exactly one load pointing at the expected path, rolling back otherwise.
   The legacy dual-load block (`-- ryoku-hyprdrive-panorama-load`) created by
   the pre-fix installer is removed automatically (backed up first).
2. **Plugin init**: `PLUGIN_INIT` scans `/proc/self/maps` (via
   `src/core/PluginMaps.hpp`) before registering anything. A *different*
   mapped `hyprdrive.so` — visible from either copy, unlike a static flag —
   refuses the load by throwing, the same rejection Hyprland applies to a
   version mismatch. The already-running copy keeps working.
3. **Config**: the panorama block lives *below* Ryoku's block, guarded by
   `hl.get_loaded_plugins()`, and only touches `overview_style`. Ryoku's block
   is bytes-identical before/after an install except for the load path Ryoku
   itself rewrites during sync (asserted in `tests/abi_compat_test.sh`).

## Lifecycle: no config access outside Ready

Binding an unregistered `plugin:` key aborts Hyprland inside
`CConfigValue::bindInternal`. `src/core/Lifecycle.hpp` is the single state
machine every entry point consults:

```
Uninitialized → Initializing → Ready → ShuttingDown → Stopped
                                  ↑           |
                                  +--beginShutdown() (latch: markReady cannot resurrect)
any state → Failed (init abandoned: version mismatch, duplicate instance)
```

- `Config::valueRef()` returns an **unbound dummy** (`good() == false`) for
  `plugin:` keys whenever the state is not Ready, instead of constructing a
  binding handle.
- `Config::getValue()` returns the type's default outside Ready.
- All 49 direct-`valueRef` getters in `Config.cpp` return their *registered
  default* outside Ready, before the `static` handle is ever initialized.
- Async entry points gate on `configReady()`: the icon-warmer timer
  (`warmTick`, the 12:41 crash path via `search:terminal`), `agentTerminal()`,
  `Mosaic::onMove` (the 12:43 crash path), and the `render.pre` hook.
- `PLUGIN_EXIT` flips to ShuttingDown and stops the warm timer **first**;
  `markConfigStopped()` runs before the final config reload. Hot-swapping is
  therefore safe against *our* callbacks, but the supported update path is
  still stage → next login: live unload/load cycling remains unsupported.

## Transactional installation

`scripts/install.sh` (see its header for the full contract): flock against
concurrent installs, prerequisite + sha256 + symcheck verification in a staging
directory, one timestamped backup (`~/.local/state/hyprdrive/install-backups/`)
of every file it will touch, atomic renames, Lua syntax check of the edited
`user.lua`, post-install load scan, and automatic rollback to the backup on
any failure. `--dry-run` changes nothing; `--uninstall` removes the local
build and lets Ryoku sync restore the packaged load. Nothing installs
system-wide, nothing touches package-owned files, and no `hyprctl plugin
load/unload/reload` is ever issued.

## Supported versions

Compatibility is **hash equality**, not a semver range: a build is supported
exactly when its manifest `clientHash` equals the installed headers' ABI.
There is no universal compatibility claim across Hyprland releases.

Verified on the development machine (2026-12-30):

| Component | Version |
| --- | --- |
| Hyprland | 0.57.2, commit `11cbc6c5…ae6947` |
| Aquamarine / Hyprutils / Hyprgraphics / Hyprcursor / Hyprlang | 0.16.0 / 0.14.5 / 0.9.0 / 0.1.14 / 0.6.8 |
| Client hash | `11cbc6c5…ae6947_aq_0.16_hu_0.14_hg_0.9_hc_0.1_hlg_0.6` |

To support a new upstream version: rebuild against its headers
(`make clean && make`), confirm `make check` (including
`tests/abi_compat_test.sh`) passes, smoke-test in a nested Hyprland session,
then activate. Unsupported combinations are refused by the installer and by
`PLUGIN_INIT`'s own hash check — the desktop keeps the packaged build instead
of crash-looping.

## Package updates

A partial Arch transaction (plugins before Hyprland, as at 12:47) is exactly
the running≠installed state above: `scripts/status.sh` reports it, the
installer stages instead of activating, and nothing reboots or reloads behind
your back. No pacman hook is installed — automation after package transactions
was considered and deliberately left as a documented manual step
(`scripts/status.sh` after updates; rebuild stale plugins with
`ryoku-hub desktop plugins rebuild --stale`). If a hook is ever wanted, it
must only *report* stale plugins, never auto-activate a build.

## Tests

- `tests/unit/lifecycle_test.cpp`, `tests/unit/plugin_maps_test.cpp` — pure
  state machine and maps parsing (also clean under ASan/UBSan via
  `HOST_TEST_SANITIZE=1 bash tests/host_tests.sh`).
- `tests/abi_compat_test.sh` — 47 checks in a stubbed sandbox (fake
  `ryoku-hub` / `ryoku-wm-hyprland` / `hyprctl`): activate, idempotency,
  stage-for-next-login, stale refusal, duplicate-load refusal, legacy-block
  migration, dry-run purity, uninstall-to-packaged, install lock, and
  byte-identical preservation of Ryoku's block.
- Runtime behaviour inside a live compositor is **not** covered by automated
  tests here (no nested-session rig in this tree); gesture/render paths are
  exercised manually in a nested Hyprland before activation.
