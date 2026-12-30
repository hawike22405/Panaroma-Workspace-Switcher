#!/usr/bin/env bash
# Hyprdrive status: running vs installed vs local/packaged artifacts, load
# declarations, and stale local plugins. Read-only; exits non-zero only when
# the state is unsafe (duplicate loads, or a local hyprdrive that does not
# match the installed headers).
#
# Env overrides (tests): HD_PLUGIN_DIR, HD_USER_LUA, HD_ABI_RUNNING_OVERRIDE,
# HD_ABI_INSTALLED_OVERRIDE, HD_RYOKU_HUB, HD_RYOKU_WM, HD_HYPRCTL.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=abi-compat.sh
source "$SCRIPT_DIR/abi-compat.sh"

PLUGIN_DIR="${HD_PLUGIN_DIR:-$HOME/.local/lib/hyprland/plugins}"
USER_LUA="${HD_USER_LUA:-$HOME/.config/hypr/user.lua}"
CONFIG_DIR="$(dirname "$USER_LUA")"
export HD_USER_LUA="$USER_LUA" HD_CONFIG_DIR="$CONFIG_DIR"
PACKAGED_SO="/usr/lib/hyprland/plugins/hyprdrive.so"
PACKAGED_ABI_FILE="/usr/lib/hyprland/plugins/hyprdrive.abi"

rc=0
say() { printf '[status] %s\n' "$*"; }

RUNNING="$(hd_running_abi)"
INSTALLED="$(hd_installed_abi)"
say "Hyprdrive status"
say "  running ABI:    ${RUNNING:-<compositor not reachable>}"
say "  installed ABI:  ${INSTALLED:-<unknown>}"

# --- Local artifact -------------------------------------------------------------
LOCAL_SO="$PLUGIN_DIR/hyprdrive.so"
LOCAL_ABI_FILE="$PLUGIN_DIR/hyprdrive.abi"
LOCAL_MANIFEST="$PLUGIN_DIR/hyprdrive.manifest.json"
if [[ -f "$LOCAL_SO" ]]; then
    say "  local build:    present ($LOCAL_SO)"
    local_abi=""
    if [[ -f "$LOCAL_MANIFEST" ]]; then
        local_abi="$(hd_manifest_abi "$LOCAL_MANIFEST")"
        if hd_manifest_sha_ok "$LOCAL_MANIFEST" "$LOCAL_SO"; then
            say "  local manifest: sha256 OK"
        else
            say "  local manifest: SHA256 MISMATCH (artifact changed since build; treat as untrusted)"
            rc=1
        fi
    else
        say "  local manifest: MISSING (built before manifest generation, or copied by hand)"
    fi
    if [[ -f "$LOCAL_ABI_FILE" ]]; then
        receipt="$(cat "$LOCAL_ABI_FILE")"
        say "  local .abi:     $receipt"
        [[ -n "$local_abi" && "$receipt" == "$local_abi" ]] \
            || say "  WARNING: .abi receipt disagrees with the manifest clientHash"
    fi
    if [[ -n "$INSTALLED" && -n "$local_abi" && "$local_abi" != "$INSTALLED" ]]; then
        say "  WARNING: local build is STALE for the installed headers (next login would reject it)"
        rc=1
    fi
else
    say "  local build:    absent (Ryoku's packaged build is the only candidate)"
fi

# --- Packaged artifact ------------------------------------------------------------
if [[ -f "$PACKAGED_SO" && -f "$PACKAGED_ABI_FILE" ]]; then
    pkg_abi="$(cat "$PACKAGED_ABI_FILE")"
    if [[ -n "$INSTALLED" && "$pkg_abi" == "$INSTALLED" ]]; then
        say "  packaged build: present, matches installed ABI"
    else
        say "  packaged build: present, ABI $pkg_abi (installed: ${INSTALLED:-unknown})"
    fi
else
    say "  packaged build: not found at $PACKAGED_SO"
fi

# --- Load declarations --------------------------------------------------------------
declare -a LUA_FILES=()
mapfile -t LUA_FILES < <(hd_lua_files)
LOADS="$(hd_scan_hyprdrive_loads "${LUA_FILES[@]}")"
COUNT="$(printf '%s' "$LOADS" | grep -c . || true)"
[[ -n "$LOADS" ]] || COUNT=0
if [[ -n "$LOADS" ]]; then
    say "  load declarations ($COUNT):"
    printf '%s\n' "$LOADS" | sed 's/^/    /'
else
    say "  load declarations: none found"
fi
if [[ "$COUNT" -gt 1 ]]; then
    say "  ERROR: multiple active hyprdrive loads -- dual-load crash risk (2026-12-30). Remove all but one."
    rc=1
fi

# --- Other local plugins (report only; never touched) ------------------------------
say "  other local plugins:"
found=0
for abi in "$PLUGIN_DIR"/*.abi; do
    [[ -f "$abi" ]] || continue
    name="$(basename "$abi" .abi)"
    [[ "$name" == "hyprdrive" ]] && continue
    found=1
    want="$(cat "$abi")"
    so="$PLUGIN_DIR/$name.so"
    if [[ -n "$INSTALLED" && "$want" == "$INSTALLED" ]]; then
        say "    $name: matches installed ABI"
    else
        say "    $name: STALE vs installed ABI (rebuild it against the installed headers; presence: $([[ -f "$so" ]] && echo yes || echo no))"
    fi
done
[[ "$found" == 1 ]] || say "    none"

# --- Panorama -----------------------------------------------------------------------
STYLE="$("${HD_HYPRCTL:-hyprctl}" getoption plugin:hyprdrive:overview_style 2>/dev/null | sed -n 's/^str: //p' | head -n 1 || true)"
if [[ -n "${HD_ABI_RUNNING_OVERRIDE:-}" && -z "$STYLE" ]]; then
    STYLE="<unknown in sandbox probe>"
fi
say "  overview_style: ${STYLE:-<unknown (key absent on the running build)>}"

exit "$rc"
