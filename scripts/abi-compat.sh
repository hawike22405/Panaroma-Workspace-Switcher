#!/usr/bin/env bash
# Shared ABI / plugin-load logic for hyprdrive's install, status and tests.
#
# The three ABIs that must never be conflated (2026-12-30 crash report):
#   running    the compositor process Hyprland is executing RIGHT NOW
#   installed  the Hyprland + libraries on disk, i.e. what the NEXT login gets
#   artifact   the hyprdrive.so that was actually built (its manifest)
# A package transaction can leave running != installed for hours; an artifact
# compiled against the installed headers matches the next login but not the
# running session, and vice versa. install.sh decides from these three values.
#
# Sources, in order of authority:
#   running    ryoku-hub desktop plugins list (compositor.abi, live)
#              -> hyprctl version ("Version ABI string:")
#   installed  scripts/generate-build-manifest.sh (from hyprland's version.h --
#              the exact macros the compiler consumed), or the same JSON's
#              compositor.headers when Ryoku Hub answers
#   artifact   hyprdrive.manifest.json written at link time (clientHash + sha256)
#
# Test hooks (documented, default off): HD_ABI_RUNNING_OVERRIDE,
# HD_ABI_INSTALLED_OVERRIDE, HD_RYOKU_HUB, HD_HYPRCTL.
# Sourcing this file defines functions only; executing it runs a diagnosis.

hd_repo_dir() {
    (cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
}

hd_installed_abi() {
    if [[ -n "${HD_ABI_INSTALLED_OVERRIDE:-}" ]]; then
        printf '%s\n' "$HD_ABI_INSTALLED_OVERRIDE"
        return 0
    fi
    bash "$(hd_repo_dir)/scripts/generate-build-manifest.sh" --installed-abi 2>/dev/null
}

hd_running_abi() {
    if [[ -n "${HD_ABI_RUNNING_OVERRIDE:-}" ]]; then
        printf '%s\n' "$HD_ABI_RUNNING_OVERRIDE"
        return 0
    fi
    local hub="${HD_RYOKU_HUB:-ryoku-hub}"
    if command -v "$hub" >/dev/null 2>&1; then
        local abi
        abi="$("$hub" desktop plugins list 2>/dev/null | python3 -c '
import json, sys
try:
    d = json.load(sys.stdin)
except Exception:
    sys.exit(0)
c = d.get("compositor") or {}
if c.get("live") and c.get("abi"):
    print(c["abi"])
' 2>/dev/null || true)"
        if [[ -n "$abi" ]]; then
            printf '%s\n' "$abi"
            return 0
        fi
    fi
    local hyprctl="${HD_HYPRCTL:-hyprctl}"
    if command -v "$hyprctl" >/dev/null 2>&1; then
        "$hyprctl" version 2>/dev/null | sed -n 's/^Version ABI string: //p' | head -n 1
    fi
}

hd_headers_abi() {
    # What installed headers describe, via Ryoku Hub when it answers; empty otherwise.
    local hub="${HD_RYOKU_HUB:-ryoku-hub}"
    command -v "$hub" >/dev/null 2>&1 || return 0
    "$hub" desktop plugins list 2>/dev/null | python3 -c '
import json, sys
try:
    d = json.load(sys.stdin)
except Exception:
    sys.exit(0)
print((d.get("compositor") or {}).get("headers") or "")
' 2>/dev/null || true
}

hd_manifest_field() {
    # hd_manifest_field <manifest.json> <field>
    local manifest="$1" field="$2"
    [[ -f "$manifest" ]] || return 0
    if command -v python3 >/dev/null 2>&1; then
        python3 -c '
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except Exception:
    sys.exit(0)
v = d.get(sys.argv[2], "")
if isinstance(v, dict):
    # artifact.sha256 lives nested; ask for "artifact.sha256" explicitly
    sys.exit(0)
print(v)
' "$manifest" "$field" 2>/dev/null && return 0
    fi
    sed -n "s/.*\"$field\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" "$manifest" | head -n 1
}

hd_manifest_abi() {
    hd_manifest_field "$1" clientHash
}

hd_manifest_sha_ok() {
    # hd_manifest_sha_ok <manifest> <artifact> -- manifest sha256 must match the file.
    local manifest="$1" artifact="$2" want have
    want="$(python3 -c '
import json, sys
try:
    print(json.load(open(sys.argv[1])).get("artifact", {}).get("sha256", ""))
except Exception:
    pass
' "$manifest" 2>/dev/null || true)"
    [[ -n "$want" ]] || return 1
    have="$(sha256sum "$artifact" 2>/dev/null | awk '{print $1}')"
    [[ -n "$have" && "$have" == "$want" ]]
}

# --- Load-declaration scanning -------------------------------------------------
# Every ACTIVE `hl.plugin.load(...hyprdrive.so...)` line in the given Lua files,
# printed as `file:line:rawpath`. Comment lines (after trimming leading space,
# starting with --) are ignored. This is a safety scan, not a Lua parser: the
# property it enforces is ">1 load line => refuse", which needs no semantics.

hd_expand_load_path() {
    # Best-effort canonicalization of the string a load line carries.
    local p="$1"
    case "$p" in
        '~/'*) p="${HOME:-/home/unknown}/${p#'~/'}" ;;
        '/.'*) p="${HOME:-/home/unknown}$p" ;;   # (os.getenv("HOME") or "") .. "/.local/..."
    esac
    if command -v realpath >/dev/null 2>&1; then
        realpath -m "$p" 2>/dev/null || printf '%s' "$p"
    else
        printf '%s' "$p"
    fi
}

hd_scan_hyprdrive_loads() {
    local file line candidate
    for file in "$@"; do
        [[ -f "$file" ]] || continue
        while IFS= read -r line; do
            # grep -n prefixes "N:"; strip it.
            local body="${line#*:}"
            local lead="${body#"${body%%[![:space:]]*}"}"
            [[ "$lead" == --* ]] && continue
            [[ "$body" == *"plugin.load"* ]] || continue
            while IFS= read -r candidate; do
                candidate="${candidate#\"}"; candidate="${candidate%\"}"
                [[ "$candidate" == *hyprdrive.so* ]] || continue
                printf '%s:%s:%s\n' "$file" "${line%%:*}" "$(hd_expand_load_path "$candidate")"
            done < <(printf '%s' "$body" | grep -o '"[^"]*"' || true)
        done < <(grep -n "hyprdrive\.so" "$file" || true)
    done
}

hd_count_loads() {
    hd_scan_hyprdrive_loads "$@" | grep -c . || true
}

hd_lua_files() {
    # Config files whose load declarations count: the user.lua the installer
    # edits, its neighbours, and one level of literal dofile() targets.
    local dir="${HD_CONFIG_DIR:-${HOME:-}/.config/hypr}"
    local main="${HD_USER_LUA:-$dir/user.lua}"
    local f
    local -a files=()
    [[ -f "$main" ]] && files+=("$main")
    for f in "$dir"/*.lua; do
        [[ -f "$f" ]] || continue
        [[ "$f" == "$main" ]] || files+=("$f")
    done
    # one level of literal dofile("path") / dofile('path') targets in main
    if [[ -f "$main" ]]; then
        while IFS= read -r target; do
            target="${target#\"}"; target="${target%\"}"
            target="${target#\'}"; target="${target%\'}"
            case "$target" in
                '~/'*) target="${HOME:-}/${target#'~/'}" ;;
            esac
            [[ -f "$target" ]] && files+=("$target")
        done < <(grep -o 'dofile([[:space:]]*["'"'"'][^"'"'"']*\.lua["'"'"']' "$main" 2>/dev/null \
                   | sed 's/dofile([[:space:]]*//; s/)$//' || true)
    fi
    # de-duplicate, preserve order
    local -A seen=()
    for f in "${files[@]}"; do
        [[ -n "${seen[$f]:-}" ]] && continue
        seen[$f]=1
        printf '%s\n' "$f"
    done
}

# hd_decision <running> <installed> <artifact> -> ACTIVATION|STAGE|REFUSE_STALE
hd_decision() {
    local running="$1" installed="$2" artifact="$3"
    if [[ -z "$artifact" || -z "$installed" || "$artifact" != "$installed" ]]; then
        printf 'REFUSE_STALE\n'
    elif [[ -n "$running" && "$running" == "$artifact" ]]; then
        printf 'ACTIVATE\n'
    else
        printf 'STAGE\n'
    fi
}

hd_diagnose() {
    local running installed artifact="${HD_ARTIFACT_ABI:-}"
    running="$(hd_running_abi)"
    installed="$(hd_installed_abi)"
    printf 'running ABI:   %s\n' "${running:-<compositor not reachable>}"
    printf 'installed ABI: %s\n' "${installed:-<unknown>}"
    if [[ -n "$artifact" ]]; then
        printf 'artifact ABI:  %s\n' "$artifact"
        printf 'decision:      %s\n' "$(hd_decision "$running" "$installed" "$artifact")"
    fi
    local -a files=()
    mapfile -t files < <(hd_lua_files)
    local loads
    loads="$(hd_scan_hyprdrive_loads "${files[@]}")"
    if [[ -n "$loads" ]]; then
        printf 'hyprdrive load declarations:\n%s\n' "$loads"
    else
        printf 'hyprdrive load declarations: none found\n'
    fi
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    hd_diagnose
fi
