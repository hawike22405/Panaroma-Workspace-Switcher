# Hyprdrive

A Hyprland plugin that brings a mission-control overview of every window,
Mosaic layouts and smooth window motion to Ryoku. It is a fork of
[Hyprdrive](https://github.com/dragosol/Hyprdrive) by dragos, made for
Omarchy, with its dock, its folder stacks and its Omarchy integration taken
out: Ryoku has its own dock, launcher and theme, and Hyprdrive now wears them.

This repository is the plugin. [Ryoku](https://github.com/Ryoku-dev/ryoku)
packages it as `ryoku-hyprdrive` from this repository's `unstable-dev`
branch for its testing track and `main` for stable, and its Settings rebuild
it from the same branch when Hyprland moves; the Ryoku side (the
switch, the settings page, the `user.lua` block) lives in Ryoku.

It is off until you turn it on in Ryoku Settings > Windows > Hyprdrive
(`ryoku-shell hub open hyprdrive`), which warns first which shortcuts it takes.
The plugin loads as `hyprdrive.so`.

## What it adds

- **The overview.** Tap Super (press and release it alone), or swipe up with
  three fingers: every window of the workspace as a grid, and the workspaces
  of your Ryoku desktop (its block of ten, the ones Super+1 to Super+0 reach)
  as a strip along the top. Drag a window onto a strip cell to move it there; hold
  it over another window to swap the two. Start typing to search apps, open
  windows and files, work out sums, or start an AI agent with `/claude ...`.
- **Mosaic**, a third layout beside Dwindle and Scrolling: windows keep their
  own size and gather in one tight cluster, and tile only once they no longer
  fit. Optionally an infinite canvas you pan across.
- **Window behaviour**: show desktop, a fullscreen app on a desktop of its
  own, fixed-size windows tiled at their size, a dragged window carried to the
  next desktop at the screen edge, a hot corner.
- **Motion**: one curve for everything it animates, and motion blur.

## How it fits into Ryoku

- **Off by default, one switch.** The switch is `plugins.hyprdrive.enabled` in
  the window manager's store. Ryoku Settings writes it; Ryoku's Hyprland
  provider (`ryoku/wm/hyprland/hyprdrive.go` in Ryoku) does the rest.
- **It touches no Lua Ryoku ships.** Everything the plugin needs (the load,
  its settings, its binds, each desktop's layout) goes into one fenced block at
  the end of `~/.config/hypr/user.lua`, between `-- ryoku-hyprdrive:begin` and
  `-- ryoku-hyprdrive:end`. Ryoku rewrites only the block; your own lines
  above and below it stay as you wrote them. Turning Hyprdrive off removes the
  block.
- **It asks before taking a shortcut.** Turning it on lists every shortcut it
  adds and every Ryoku one it replaces, checked against your own rebinds. On its
  page each shortcut takes new keys the way Keyboard shortcuts does, and one
  that would replace a Ryoku shortcut stays off until you turn it on.
  `ryoku-wm-hyprland hyprdrive status` prints the same list. The canvas zoom is
  held on any chord (`mosaic:zoom_key`, Super+Alt by default); keys are read
  through the keymap, so a key `kb_options` turns into Super counts as Super.
- **It wears the desktop's style.** The plugin draws in C++, where the Lithic
  library cannot be linked, so it runs `ryoku-hyprdrive-look --watch`
  ([look/](look/)), which reads your choice in Settings > Appearance > Style
  through the Lithic Go library and hands the plugin its roles, planes and
  corner rule as text. The overview's chrome is a solid page plane with a vein
  hairline, cut at 45 degrees in Lithic and rounded in Material, Adwaita and
  Fluent; text is Geologica; a style or colour change shows on the next frame.
  The window cards keep the window's own corner, since they are the windows.
- **Its layout cycle is runtime state, not a setting.** `Super+Shift+L` runs
  `ryoku-wm-hyprland hyprdrive cycle-layout`, which records each desktop's
  layout in `~/.local/state/ryoku/hyprdrive-layouts`; the block replays it.
- **Rebuilds with Hyprland.** It is one of the bundled plugins
  (`ryoku-hub desktop plugins list`), so the doctor and Settings > Windows >
  Window manager rebuild it when Hyprland moves.

## Building

```sh
make            # hyprdrive.so, symcheck, the key table check and the host tests
make look       # the look bridge, ryoku-hyprdrive-look, from look/vendor
make lithic     # refresh look/vendor's Lithic from a Ryoku checkout (RYOKU=../ryoku)
make clean
```

The build needs Hyprland's headers for the version you run, a C++23 compiler
with `#embed` (GCC 15 or Clang 19), and the development files of pixman,
libdrm, pango, cairo, fontconfig, libinput, systemd, wayland, xkbcommon, glib,
lua and xcb. Every key the plugin registers is in [docs/CONFIG.md](docs/CONFIG.md),
generated from `src/core/Config.cpp`. [src/README.md](src/README.md) maps the
source.

## Licence

BSD 3-Clause, as upstream ([LICENSE](LICENSE)): a fork of
[Hyprdrive](https://github.com/dragosol/Hyprdrive) by dragos and contributors.

## Installing Panorama

The installer is transactional and Ryoku-aware. It derives three ABIs — the
**running** compositor's, the **installed** headers' (what the next login gets),
and the **artifact's** (from the build manifest written at link time) — and
acts only on their combination. It never creates a second `hl.plugin.load`,
never edits inside Ryoku's `-- ryoku-hyprdrive:begin/end` block, and never
loads, unloads or reloads anything in the running session. (Both mistakes
crashed the session on 2026-12-30; see [docs/ABI-COMPATIBILITY.md](docs/ABI-COMPATIBILITY.md).)

```sh
make                         # hyprdrive.so + hyprdrive.manifest.json, symcheck, tests
bash scripts/install.sh      # stage for next login, or activate when all three ABIs match
bash scripts/install.sh --dry-run   # report the decision, change nothing
bash scripts/status.sh       # running / installed / local / packaged + load scan
bash scripts/reinstall.sh    # make + install (no live plugin surgery)
bash scripts/install.sh --uninstall # remove local build, Ryoku sync restores packaged
```

- **All three ABIs match** → the local build is installed, Ryoku's sync selects
  it as the single load, and the guarded panorama config block is added. Reload
  the config yourself (`hyprctl reload`) or log out/in to pick it up.
- **Running ≠ installed** (e.g. a package transaction half-applied) → the build
  is *staged* only: files + ABI receipt installed, nothing switched, and the
  installer says so. Log out/in, then run `bash scripts/install.sh --activate`.
- **Artifact ≠ installed headers** → refused before anything changes; rebuild
  with `make clean && make`.
- **More than one active load declaration** → refused, listing them. The legacy
  dual-load block the old installer created (`-- ryoku-hyprdrive-panorama-load`)
  is removed automatically on the next run (backed up first).

Every run takes one timestamped backup under
`~/.local/state/hyprdrive/install-backups/<time>/` and rolls back to it on any
failure. Panorama itself is off by default (`overview_style = "grid"`); the
config block the installer adds sets it to `"panorama"` only while a hyprdrive
plugin is loaded.

## Panorama Recovery (TTY)

If the session will not start after an install or a system update:

1. Switch to a TTY: `Ctrl+Alt+F3` (or any F1–F6) and log in.
2. Remove the local build and let Ryoku restore the packaged one:
   ```sh
   bash ~/ryoku-hyprdrive/scripts/install.sh --uninstall
   # (from the checkout you built in; or manually:)
   rm -f ~/.local/lib/hyprland/plugins/hyprdrive.so{,.abi,.manifest.json}
   ryoku-wm-hyprland plugins sync
   ```
   The uninstaller also removes the panorama config block from `user.lua`
   (one backup is kept). To keep panorama off without uninstalling, change
   `overview_style = "panorama"` to `"grid"` in that block instead.
3. Check what the next login will load:
   ```sh
   bash ~/ryoku-hyprdrive/scripts/status.sh
   ```
4. Return to the graphical session: `Ctrl+Alt+F2` (or your graphical TTY).

Do not add package hooks without asking; an upstream pull request is the lasting fix.

