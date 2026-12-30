#!/usr/bin/env bash
# Transactional Hyprdrive installer (with Panorama support).
#
# Replaces the 2026-12-30 installer that (a) grepped the binary for an ABI
# string that is only assembled at runtime and (b) inserted a second
# hl.plugin.load above Ryoku's managed block, dual-loading two hyprdrive.so
# copies into one compositor (SIGABRT, twice). This installer instead:
#
#   * derives every ABI from authoritative sources (Ryoku Hub JSON for the
#     running compositor, hyprland's version.h for the installed headers, the
#     build manifest for the artifact) -- never from binary string searches;
#   * distinguishes RUNNING vs INSTALLED vs ARTIFACT (hd_decision in
#     abi-compat.sh): activates only when all three match, stages for the
#     next login when only the artifact and installed headers match, and
#     refuses a stale artifact outright;
#   * never creates a second load declaration and never edits inside Ryoku's
#     -- ryoku-hyprdrive:begin/end block: Ryoku's own `plugins sync` is the
#     single authoritative selector, and the result is verified afterwards;
#   * removes the legacy dual-load block (-- ryoku-hyprdrive-panorama-load)
#     that the old installer created, with a backup taken first;
#   * is transactional: flock, staging dir, sha256 verification, atomic
#     renames, one timestamped backup per run, automatic rollback on any
#     failure, Lua syntax check of user.lua before committing to it;
#   * never loads, unloads or reloads anything in the running compositor.
#
# Usage:
#   scripts/install.sh [--dry-run] [--stage-only|--activate]
#   scripts/install.sh --uninstall [--dry-run]
#
# Env overrides (defaults are the production paths; tests use these):
#   HD_PLUGIN_DIR   target plugin dir   (default ~/.local/lib/hyprland/plugins)
#   HD_USER_LUA     config file edited  (default ~/.config/hypr/user.lua)
#   HD_STATE_DIR    backup root         (default ${XDG_STATE_HOME:-~/.local/state}/hyprdrive)
#   HD_RYOKU_WM     ryoku-wm-hyprland binary name/path
#   HD_SKIP_SYMCHECK=1  test-only: skip scripts/symcheck.sh on the artifact

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=abi-compat.sh
source "$SCRIPT_DIR/abi-compat.sh"

MODE="auto"
DRY_RUN=0
ACTION="install"

for arg in "$@"; do
    case "$arg" in
        --dry-run) DRY_RUN=1 ;;
        --stage-only) MODE="stage" ;;
        --activate) MODE="activate" ;;
        --uninstall) ACTION="uninstall" ;;
        -h|--help)
            sed -n '2,32p' "$0"
            exit 0
            ;;
        *) echo "[install] ERROR: unknown argument: $arg" >&2; exit 2 ;;
    esac
done

SRC_SO="${HD_SRC_SO:-$REPO_DIR/hyprdrive.so}"
SRC_MANIFEST="${HD_SRC_MANIFEST:-$REPO_DIR/hyprdrive.manifest.json}"
PLUGIN_DIR="${HD_PLUGIN_DIR:-$HOME/.local/lib/hyprland/plugins}"
USER_LUA="${HD_USER_LUA:-$HOME/.config/hypr/user.lua}"
CONFIG_DIR="$(dirname "$USER_LUA")"
STATE_DIR="${HD_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/hyprdrive}"
RYOKU_WM="${HD_RYOKU_WM:-ryoku-wm-hyprland}"
export HD_USER_LUA="$USER_LUA" HD_CONFIG_DIR="$CONFIG_DIR"

log() { printf '[install] %s\n' "$*"; }
die() { printf '[install] ERROR: %s\n' "$*" >&2; exit 1; }

# --- Lock (no concurrent installs) --------------------------------------------
RUNTIME_DIR="${XDG_RUNTIME_DIR:-/tmp}"
mkdir -p "$RUNTIME_DIR"
exec 9>"$RUNTIME_DIR/hyprdrive-install.lock"
flock -n 9 || die "another hyprdrive installation is in progress (flock on $RUNTIME_DIR/hyprdrive-install.lock)"

# --- Transaction scaffolding ----------------------------------------------------
TXN_ACTIVE=0
STAGE_DIR=""
BACKUP_DIR=""

target_files() {
    printf '%s\n' "$PLUGIN_DIR/hyprdrive.so" "$PLUGIN_DIR/hyprdrive.abi" "$PLUGIN_DIR/hyprdrive.manifest.json" "$USER_LUA"
}

make_backup() {
    local ts f base
    ts="$(date +%Y%m%d-%H%M%S)"
    BACKUP_DIR="$STATE_DIR/install-backups/$ts"
    mkdir -p "$BACKUP_DIR"
    while IFS= read -r f; do
        base="$(basename "$f")"
        if [[ -f "$f" ]]; then
            cp -a "$f" "$BACKUP_DIR/$base"
        else
            : > "$BACKUP_DIR/$base.absent"
        fi
    done < <(target_files)
    log "Backup of previous state: $BACKUP_DIR"
}

rollback() {
    [[ "$TXN_ACTIVE" == 1 ]] || return 0
    log "Rolling back..."
    local f base
    while IFS= read -r f; do
        base="$(basename "$f")"
        if [[ -f "$BACKUP_DIR/$base.absent" ]]; then
            rm -f "$f"
        elif [[ -f "$BACKUP_DIR/$base" ]]; then
            mkdir -p "$(dirname "$f")"
            cp -a "$BACKUP_DIR/$base" "$f.tmp.$$" && mv "$f.tmp.$$" "$f"
        fi
    done < <(target_files)
    log "Rollback complete. Previous state restored from $BACKUP_DIR (kept for inspection)."
}

cleanup_stage() {
    # Always returns 0: under set -e a false [[ ]] here would kill an otherwise
    # successful install after all mutations (measured in abi_compat_test S2).
    if [[ -n "$STAGE_DIR" && -d "$STAGE_DIR" ]]; then
        rm -rf "$STAGE_DIR"
    fi
    return 0
}

on_exit() {
    local rc=$?
    cleanup_stage
    if [[ "$TXN_ACTIVE" == 1 && "$rc" != 0 ]]; then
        rollback
    fi
    exit "$rc"
}
trap on_exit EXIT

# Mutations go through these so --dry-run changes nothing.
do_cp()    { if [[ "$DRY_RUN" == 1 ]]; then log "[dry-run] cp $*"; else cp "$@"; fi; }
do_mv()    { if [[ "$DRY_RUN" == 1 ]]; then log "[dry-run] mv $*"; else mv "$@"; fi; }
do_rm()    { if [[ "$DRY_RUN" == 1 ]]; then log "[dry-run] rm -f $*"; else rm -f "$@"; fi; }
do_mkdir() { if [[ "$DRY_RUN" == 1 ]]; then log "[dry-run] mkdir -p $*"; else mkdir -p "$@"; fi; }

# Strip blocks owned by installers past and present. Ryoku's markers are NOT
# in this list and are never touched.
strip_our_blocks() {
    local file="$1"
    [[ -f "$file" ]] || return 0
    if [[ "$DRY_RUN" == 1 ]]; then
        log "[dry-run] strip legacy/panorama blocks from $file"
        return 0
    fi
    awk '
        /^-- ryoku-hyprdrive-panorama-load:begin$/ { skip=1; next }
        /^-- ryoku-hyprdrive-panorama-load:end$/   { skip=0; next }
        /^-- hyprdrive-local-load:begin$/          { skip=1; next }
        /^-- hyprdrive-local-load:end$/            { skip=0; next }
        /^-- ryoku-hyprdrive-panorama:begin$/      { skip=1; next }
        /^-- ryoku-hyprdrive-panorama:end$/        { skip=0; next }
        !skip { print }
    ' "$file" > "$file.tmp.$$" && mv "$file.tmp.$$" "$file"
}

lua_check() {
    local file="$1" luac=""
    for c in luac lua5.4 luac5.4 luajit lua; do
        if command -v "$c" >/dev/null 2>&1; then luac="$c"; break; fi
    done
    if [[ -z "$luac" ]]; then
        log "WARNING: no Lua interpreter found; skipping syntax check of $file"
        return 0
    fi
    if [[ "$luac" == luajit ]]; then
        "$luac" -b "$file" /dev/null >/dev/null 2>&1 || die "Lua syntax check failed for $file (luajit)"
    elif [[ "$luac" == lua* && "$luac" != luac* ]]; then
        "$luac" -e "assert(loadfile(arg[1]))" _ "$file" >/dev/null 2>&1 \
            || die "Lua syntax check failed for $file"
    else
        "$luac" -p "$file" || die "Lua syntax check failed for $file"
    fi
}

has_ryoku_block() {
    local f
    while IFS= read -r f; do
        grep -q '^-- ryoku-hyprdrive:begin$' "$f" 2>/dev/null && return 0
    done < <(hd_lua_files)
    return 1
}

legacy_load_count() {
    # Active hyprdrive loads inside the legacy dual-load block in $USER_LUA.
    [[ -f "$USER_LUA" ]] || { printf '0\n'; return; }
    awk '
        /^-- ryoku-hyprdrive-panorama-load:begin$/ { inb=1; next }
        /^-- ryoku-hyprdrive-panorama-load:end$/   { inb=0; next }
        inb && /plugin\.load/ && /hyprdrive\.so/ && $0 !~ /^[[:space:]]*--/ { n++ }
        END { print n+0 }
    ' "$USER_LUA"
}

verify_loads() {
    # verify_loads <expected-count> <expected-canonical-path|"">
    # Re-scans from disk; in dry-run mode the scan reflects the pre state, so
    # callers skip verification there.
    local want_count="$1" want_path="$2"
    [[ "$DRY_RUN" == 1 ]] && return 0
    local -a files=()
    mapfile -t files < <(hd_lua_files)
    local loads count
    loads="$(hd_scan_hyprdrive_loads "${files[@]}")"
    count="$(printf '%s' "$loads" | grep -c . || true)"
    [[ -n "$loads" ]] || count=0
    if [[ "$count" != "$want_count" ]]; then
        printf '[install] ERROR: expected %s hyprdrive load(s), found %s:\n%s\n' "$want_count" "$count" "$loads" >&2
        return 1
    fi
    if [[ -n "$want_path" && "$count" == 1 ]]; then
        local got
        got="$(printf '%s' "$loads" | cut -d: -f3-)"
        if [[ "$(hd_expand_load_path "$got")" != "$(hd_expand_load_path "$want_path")" ]]; then
            printf '[install] ERROR: load points at %s, expected %s\n' "$got" "$want_path" >&2
            return 1
        fi
    fi
    return 0
}

install_files() {
    # Stage -> verify sha -> atomic rename into place. Caller armed backup+TXN.
    do_mkdir "$PLUGIN_DIR"
    if [[ "$DRY_RUN" == 1 ]]; then
        log "[dry-run] stage $SRC_SO (sha256 verified against manifest) and rename into $PLUGIN_DIR"
        log "[dry-run] write $PLUGIN_DIR/hyprdrive.abi and copy manifest"
        return 0
    fi
    STAGE_DIR="$(mktemp -d "$PLUGIN_DIR/.staging.XXXXXX")"
    cp "$SRC_SO" "$STAGE_DIR/hyprdrive.so"
    hd_manifest_sha_ok "$SRC_MANIFEST" "$STAGE_DIR/hyprdrive.so" \
        || die "staged artifact sha256 does not match its manifest; refusing to install"
    cp "$SRC_MANIFEST" "$STAGE_DIR/hyprdrive.manifest.json"
    mv "$STAGE_DIR/hyprdrive.so" "$PLUGIN_DIR/hyprdrive.so"
    chmod 755 "$PLUGIN_DIR/hyprdrive.so"
    mv "$STAGE_DIR/hyprdrive.manifest.json" "$PLUGIN_DIR/hyprdrive.manifest.json"
    printf '%s\n' "$ARTIFACT_ABI" > "$PLUGIN_DIR/hyprdrive.abi.tmp.$$"
    mv "$PLUGIN_DIR/hyprdrive.abi.tmp.$$" "$PLUGIN_DIR/hyprdrive.abi"
    rmdir "$STAGE_DIR" 2>/dev/null || true
    STAGE_DIR=""
    log "Installed $PLUGIN_DIR/hyprdrive.so (+ .abi receipt + manifest)"
}

PANORAMA_CONFIG_BLOCK='-- ryoku-hyprdrive-panorama:begin
-- Panorama overview (custom hyprdrive build). Applies only while a hyprdrive
-- plugin is loaded; the load itself is selected solely by Ryoku (sync) above.
for _, p in ipairs(hl.get_loaded_plugins()) do
  if p.name == "hyprdrive" then
    hl.config({ plugin = { hyprdrive = { overview_style = "panorama" } } })
    break
  end
end
-- ryoku-hyprdrive-panorama:end'

LOCAL_LOAD_BLOCK="-- hyprdrive-local-load:begin
-- Standalone (no Ryoku-managed block found): the single hyprdrive load.
pcall(hl.plugin.load, \"$PLUGIN_DIR/hyprdrive.so\")
-- hyprdrive-local-load:end"

# ==============================================================================
if [[ "$ACTION" == "uninstall" ]]; then
    RUNNING_ABI="$(hd_running_abi)"
    INSTALLED_ABI="$(hd_installed_abi)"
    log "Uninstalling local hyprdrive (packaged build remains available via Ryoku)..."
    log "  running:   ${RUNNING_ABI:-<not reachable>}  installed: ${INSTALLED_ABI:-<unknown>}"

    if [[ "$DRY_RUN" == 1 ]]; then
        BACKUP_DIR="(dry-run: no backup taken)"
    else
        make_backup
    fi
    TXN_ACTIVE=1
    [[ "$DRY_RUN" == 1 ]] && TXN_ACTIVE=0

    do_rm "$PLUGIN_DIR/hyprdrive.so" "$PLUGIN_DIR/hyprdrive.abi" "$PLUGIN_DIR/hyprdrive.manifest.json"
    strip_our_blocks "$USER_LUA"
    if [[ "$DRY_RUN" == 0 && -f "$USER_LUA" ]]; then
        lua_check "$USER_LUA"
    fi

    if has_ryoku_block; then
        if command -v "$RYOKU_WM" >/dev/null 2>&1; then
            if [[ "$DRY_RUN" == 1 ]]; then
                log "[dry-run] $RYOKU_WM plugins sync (restore packaged load)"
            else
                "$RYOKU_WM" plugins sync >/dev/null || die "ryoku-wm-hyprland plugins sync failed"
                verify_loads 1 "/usr/lib/hyprland/plugins/hyprdrive.so" \
                    || die "after sync the single load does not point at the packaged plugin; rolling back"
            fi
        else
            log "WARNING: $RYOKU_WM not found; Ryoku's block still points at the (now removed) local path."
            log "WARNING: restore it with 'ryoku-wm-hyprland plugins sync' once available, before next login."
        fi
    fi

    TXN_ACTIVE=0
    log "Uninstall complete. Backup kept at $BACKUP_DIR"
    log "Note: if a local hyprdrive is loaded in the running session, it stays loaded until next login (nothing was unloaded live)."
    exit 0
fi

# ==============================================================================
# Install / activate
# ==============================================================================
[[ -f "$SRC_SO" ]] || die "built plugin not found: $SRC_SO (run 'make' first)"
[[ -f "$SRC_MANIFEST" ]] || die "build manifest not found: $SRC_MANIFEST (run 'make' first; it is written at link time)"

ARTIFACT_ABI="$(hd_manifest_abi "$SRC_MANIFEST")"
[[ -n "$ARTIFACT_ABI" ]] || die "manifest $SRC_MANIFEST has no clientHash; refusing to guess the ABI from the binary"
hd_manifest_sha_ok "$SRC_MANIFEST" "$SRC_SO" || die "artifact sha256 does not match its manifest; rebuild with 'make'"

if [[ "${HD_SKIP_SYMCHECK:-0}" != 1 ]]; then
    bash "$SCRIPT_DIR/symcheck.sh" "$SRC_SO" >/dev/null || die "symcheck failed for $SRC_SO; refusing to install"
fi

RUNNING_ABI="$(hd_running_abi)"
INSTALLED_ABI="$(hd_installed_abi)"
[[ -n "$INSTALLED_ABI" ]] || die "could not determine the installed Hyprland ABI (/usr/include/hyprland/src/version.h missing?)"
HEADERS_ABI="$(hd_headers_abi)"
if [[ -n "$HEADERS_ABI" && "$HEADERS_ABI" != "$INSTALLED_ABI" ]]; then
    log "WARNING: Ryoku headers ABI ($HEADERS_ABI) differs from version.h ABI ($INSTALLED_ABI); the manifest was built from version.h"
fi

DECISION="$(hd_decision "$RUNNING_ABI" "$INSTALLED_ABI" "$ARTIFACT_ABI")"
log "running ABI:   ${RUNNING_ABI:-<compositor not reachable>}"
log "installed ABI: $INSTALLED_ABI"
log "artifact ABI:  $ARTIFACT_ABI"
log "decision:      $DECISION"

if [[ "$DECISION" == "REFUSE_STALE" ]]; then
    die "artifact does not match the installed Hyprland headers; rebuild with 'make clean && make' against the installed headers (nothing was changed)"
fi

EFFECTIVE="$DECISION"
if [[ "$MODE" == "stage" ]]; then
    EFFECTIVE="STAGE"
elif [[ "$MODE" == "activate" && "$DECISION" != "ACTIVATE" ]]; then
    die "--activate requires running == installed == artifact (running: ${RUNNING_ABI:-<unreachable>}); use the default staged install and activate after the next login"
fi

# --- Duplicate-load preflight (before any mutation) -----------------------------
declare -a LUA_FILES=()
mapfile -t LUA_FILES < <(hd_lua_files)
LOAD_LINES="$(hd_scan_hyprdrive_loads "${LUA_FILES[@]}")"
LOAD_COUNT="$(printf '%s' "$LOAD_LINES" | grep -c . || true)"
[[ -n "$LOAD_LINES" ]] || LOAD_COUNT=0
LEGACY_COUNT="$(legacy_load_count)"
EFFECTIVE_LOADS=$((LOAD_COUNT - LEGACY_COUNT))
if [[ "$EFFECTIVE_LOADS" -gt 1 ]]; then
    printf '[install] ERROR: %s active hyprdrive load declarations (outside the legacy block); refusing to guess which is authoritative:\n%s\n' "$EFFECTIVE_LOADS" "$LOAD_LINES" >&2
    exit 1
fi
if [[ "$LEGACY_COUNT" -gt 0 ]]; then
    log "Legacy dual-load block (-- ryoku-hyprdrive-panorama-load) found with $LEGACY_COUNT load(s): it will be removed (2026-12-30 crash cause), after backup."
fi

STANDALONE_LOAD=0
if has_ryoku_block; then
    if [[ "$EFFECTIVE" == "ACTIVATE" ]] && ! command -v "$RYOKU_WM" >/dev/null 2>&1; then
        die "Ryoku's managed block is present but $RYOKU_WM was not found; refusing to edit its load line by hand. Install ryoku-wm-hyprland or stage only."
    fi
elif [[ "$EFFECTIVE" == "ACTIVATE" && "$EFFECTIVE_LOADS" == 0 ]]; then
    STANDALONE_LOAD=1
    log "No Ryoku-managed block and no existing load: a single standalone load block will be added."
fi

if [[ "$DRY_RUN" == 1 ]]; then
    log "[dry-run] would back up, stage-install the plugin, $(
        if [[ "$EFFECTIVE" == "ACTIVATE" ]]; then echo "add the panorama config block, run '$RYOKU_WM plugins sync' and verify exactly one load"; else echo "remove any legacy dual-load block, and leave activation for the next login"; fi
    )"
    log "[dry-run] decision=$EFFECTIVE (running==installed==artifact: $([[ "$DECISION" == ACTIVATE ]] && echo yes || echo no))"
    exit 0
fi

# --- Transaction ------------------------------------------------------------------
make_backup
TXN_ACTIVE=1

install_files

# Config edits: strip ours/legacy everywhere, then (activation only) re-add.
# Order matters: a standalone load must execute BEFORE the config guard below
# it checks get_loaded_plugins(), so the load block goes first.
strip_our_blocks "$USER_LUA"
if [[ "$EFFECTIVE" == "ACTIVATE" ]]; then
    do_mkdir "$CONFIG_DIR"
    [[ -f "$USER_LUA" ]] || : > "$USER_LUA"
    if [[ "$STANDALONE_LOAD" == 1 ]]; then
        printf '\n%s\n' "$LOCAL_LOAD_BLOCK" >> "$USER_LUA"
    fi
    printf '\n%s\n' "$PANORAMA_CONFIG_BLOCK" >> "$USER_LUA"
fi
if [[ -f "$USER_LUA" ]]; then
    lua_check "$USER_LUA"
fi

CANON_LOCAL="$(hd_expand_load_path "$PLUGIN_DIR/hyprdrive.so")"
if [[ "$EFFECTIVE" == "ACTIVATE" ]]; then
    if has_ryoku_block; then
        log "Running '$RYOKU_WM plugins sync' (Ryoku selects the single load)..."
        "$RYOKU_WM" plugins sync >/dev/null || die "ryoku-wm-hyprland plugins sync failed"
    fi
    verify_loads 1 "$CANON_LOCAL" \
        || die "post-install verification failed: exactly one load pointing at the local build was expected"
elif [[ "$EFFECTIVE" == "STAGE" ]]; then
    # Nothing may point at the local build yet, and the legacy block must be gone.
    verify_loads "$EFFECTIVE_LOADS" "" \
        || die "post-stage verification failed: unexpected load declarations"
fi

TXN_ACTIVE=0
cleanup_stage

log "Install complete (mode: $EFFECTIVE). Backup: $BACKUP_DIR"
if [[ "$EFFECTIVE" == "ACTIVATE" ]]; then
    log "Nothing was loaded/unloaded/reloaded in the running session by this installer."
    log "To use the new build now, reload the config yourself (running ABI matches): hyprctl reload"
    log "Or simply log out/in. To return to grid mode: set overview_style to \"grid\" in the panorama block."
else
    log "Staged for the NEXT login only (running ABI differs from installed). The running session was not touched."
    log "After you next log in, run: bash scripts/install.sh --activate"
fi
