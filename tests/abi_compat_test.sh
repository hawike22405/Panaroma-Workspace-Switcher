#!/usr/bin/env bash
# Installer / ABI regression tests (2026-12-30 crash remediation).
#
# Everything runs in a mktemp sandbox with stubbed ryoku-hub, ryoku-wm-hyprland
# and hyprctl. No real Hyprland session, config or plugin path is ever touched.
# Covers: manifest derivation from version.h, activate, idempotent re-run,
# stage-for-next-login (running != installed), stale artifact refusal,
# duplicate-load refusal, legacy dual-load block migration, dry-run purity,
# uninstall-to-packaged, and the install lock.

set -u
cd "$(dirname "$0")/.."
REPO="$(pwd)"

SANDBOX="$(mktemp -d)"
trap 'rm -rf "$SANDBOX"' EXIT

CHECKS=0
FAILED=0

check() {
    # check <description> <condition...>
    local desc="$1"; shift
    CHECKS=$((CHECKS + 1))
    if "$@" >/dev/null 2>&1; then
        printf 'ok %s\n' "$desc"
    else
        FAILED=$((FAILED + 1))
        printf 'FAIL %s\n' "$desc"
    fi
}

assert_file_contains() { grep -Fq -- "$2" "$1"; }
assert_file_not_contains() { ! grep -Fq -- "$2" "$1"; }

# --- Fixture version.h and hand-computed expected ABI ---------------------------
FIXTURE_ABI="1111111111111111111111111111111111111111_aq_1.2_hu_0.14_hg_0.9_hc_0.1_hlg_0.6"
mkdir -p "$SANDBOX/artifact"
cat > "$SANDBOX/version.h" <<'EOF'
#pragma once
#define GIT_COMMIT_HASH    "1111111111111111111111111111111111111111"
#define GIT_BRANCH         "v9.9.9"
#define GIT_TAG            "v9.9.9"
#define AQUAMARINE_VERSION "1.2.3"
#define AQUAMARINE_VERSION_MAJOR 1
#define AQUAMARINE_VERSION_MINOR 2
#define AQUAMARINE_VERSION_PATCH 3
#define HYPRLANG_VERSION     "0.6.8"
#define HYPRUTILS_VERSION    "0.14.5"
#define HYPRCURSOR_VERSION   "0.1.14"
#define HYPRGRAPHICS_VERSION "0.9.0"
EOF

derived="$(HYPR_VERSION_H="$SANDBOX/version.h" bash scripts/generate-build-manifest.sh --installed-abi)"
check "manifest derivation from version.h (stripPatch formula)" test "$derived" = "$FIXTURE_ABI"

# Stale fixture: different commit -> different ABI.
sed 's/1111111111111111111111111111111111111111/2222222222222222222222222222222222222222/' \
    "$SANDBOX/version.h" > "$SANDBOX/version-stale.h"
STALE_ABI="$(HYPR_VERSION_H="$SANDBOX/version-stale.h" bash scripts/generate-build-manifest.sh --installed-abi)"
check "stale fixture differs" test "$STALE_ABI" != "$FIXTURE_ABI"

# --- Artifacts -------------------------------------------------------------------
TRUE_BIN="$(command -v true)"
case "$TRUE_BIN" in
    /*) ;;
    *) TRUE_BIN="/usr/bin/true" ;;
esac
cp "$TRUE_BIN" "$SANDBOX/artifact/hyprdrive.so"
HYPR_VERSION_H="$SANDBOX/version.h" bash scripts/generate-build-manifest.sh \
    --write "$SANDBOX/artifact/hyprdrive.manifest.json" "$SANDBOX/artifact/hyprdrive.so"
check "artifact manifest written" test -s "$SANDBOX/artifact/hyprdrive.manifest.json"

mkdir -p "$SANDBOX/artifact-stale"
printf 'stale-bytes\n' > "$SANDBOX/artifact-stale/hyprdrive.so"
HYPR_VERSION_H="$SANDBOX/version-stale.h" bash scripts/generate-build-manifest.sh \
    --write "$SANDBOX/artifact-stale/hyprdrive.manifest.json" "$SANDBOX/artifact-stale/hyprdrive.so"

# --- Stub binaries ------------------------------------------------------------------
make_stubs() {
    local bin="$1"
    mkdir -p "$bin"
    cat > "$bin/ryoku-hub" <<'EOF'
#!/usr/bin/env bash
python3 -c '
import json, os, sys
abi = os.environ.get("HD_TEST_RUNNING_ABI", "")
headers = os.environ.get("HD_TEST_HEADERS_ABI", abi)
print(json.dumps({"compositor": {"version": "0.57.2", "commit": "x", "abi": abi, "live": bool(abi), "headers": headers}, "plugins": []}))
'
EOF
    cat > "$bin/hyprctl" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
    version)
        printf 'Hyprland 0.57.2 (test)\nVersion ABI string: %s\n' "${HD_TEST_RUNNING_ABI:-}"
        ;;
    getoption)
        printf 'str: grid\nset: false\n'
        ;;
    *) exit 1 ;;
esac
EOF
    cat > "$bin/ryoku-wm-hyprland" <<'EOF'
#!/usr/bin/env bash
# Mimics Ryoku's selector: point the single managed load at the local build
# iff its .abi receipt matches the installed headers ABI; otherwise back at
# the packaged build.
if [[ "${1:-} ${2:-}" == "plugins sync" ]]; then
    printf 'sync\n' >> "$HD_TEST_SYNC_LOG"
    local_abi=""
    [[ -f "$HD_PLUGIN_DIR/hyprdrive.abi" ]] && local_abi="$(cat "$HD_PLUGIN_DIR/hyprdrive.abi")"
    if [[ -n "$local_abi" && "$local_abi" == "${HD_TEST_INSTALLED_ABI:-}" ]]; then
        target="$HD_PLUGIN_DIR/hyprdrive.so"
    else
        target="/usr/lib/hyprland/plugins/hyprdrive.so"
    fi
    awk -v local="$target" '
        /^-- ryoku-hyprdrive:begin$/ { b=1 }
        /^-- ryoku-hyprdrive:end$/   { b=0 }
        b {
            line=$0
            gsub(/"[^"]*hyprdrive\.so"/, "\"" local "\"", line)
            print line
            next
        }
        { print }
    ' "$HD_USER_LUA" > "$HD_USER_LUA.tmp" && mv "$HD_USER_LUA.tmp" "$HD_USER_LUA"
    printf '{"synced":true}\n'
fi
exit 0
EOF
    chmod +x "$bin/ryoku-hub" "$bin/hyprctl" "$bin/ryoku-wm-hyprland"
}

base_user_lua() {
    cat <<'EOF'
-- user settings above (must survive)
hl.config({ general = { border_size = 3 } })
-- ryoku-hyprdrive:begin
-- Hyprdrive, from Ryoku Settings. Ryoku rewrites everything between these lines.
pcall(hl.plugin.load, "/usr/lib/hyprland/plugins/hyprdrive.so")
local function ryoku_hyprdrive_loaded()
  for _, p in ipairs(hl.get_loaded_plugins()) do
    if p.name == "hyprdrive" then return true end
  end
  return false
end
if ryoku_hyprdrive_loaded() then
  hl.config({ plugin = { hyprdrive = { scale = 0.82 } } })
end
-- ryoku-hyprdrive:end
-- user line below (must survive)
local my_marker = true
EOF
}

setup_scenario() {
    local name="$1"
    SB="$SANDBOX/$name"
    mkdir -p "$SB/.config/hypr" "$SB/.local/lib/hyprland/plugins" "$SB/rt"
    make_stubs "$SB/bin"
    export HOME="$SB"
    export XDG_RUNTIME_DIR="$SB/rt"
    export HD_PLUGIN_DIR="$SB/.local/lib/hyprland/plugins"
    export HD_USER_LUA="$SB/.config/hypr/user.lua"
    export HD_CONFIG_DIR="$SB/.config/hypr"
    export HD_STATE_DIR="$SB/.local/state/hyprdrive"
    export HD_RYOKU_WM="$SB/bin/ryoku-wm-hyprland"
    export HD_RYOKU_HUB="$SB/bin/ryoku-hub"
    export HD_HYPRCTL="$SB/bin/hyprctl"
    export HD_ABI_INSTALLED_OVERRIDE="$FIXTURE_ABI"
    export HD_TEST_INSTALLED_ABI="$FIXTURE_ABI"
    export HD_TEST_HEADERS_ABI="$FIXTURE_ABI"
    export HD_TEST_SYNC_LOG="$SB/sync.log"
    export HD_SRC_SO="$SANDBOX/artifact/hyprdrive.so"
    export HD_SRC_MANIFEST="$SANDBOX/artifact/hyprdrive.manifest.json"
    export HD_SKIP_SYMCHECK=1
    unset HD_ABI_RUNNING_OVERRIDE
}

run_install() {
    bash "$REPO/scripts/install.sh" "$@" 2>&1
}

block_without_load() {
    # Strip the load line; everything else in Ryoku's block must stay identical.
    awk '/^-- ryoku-hyprdrive:begin$/ {b=1} b {print} /^-- ryoku-hyprdrive:end$/ {b=0}' "$1" \
        | grep -v 'hyprdrive\.so'
}

load_count() {
    ( source "$REPO/scripts/abi-compat.sh" >/dev/null 2>&1; hd_count_loads "$HD_USER_LUA" )
}

# ==============================================================================
# S2: activate (running == installed == artifact)
# ==============================================================================
setup_scenario s2
export HD_TEST_RUNNING_ABI="$FIXTURE_ABI"
base_user_lua > "$HD_USER_LUA"
block_without_load "$HD_USER_LUA" > "$SB/block-before.txt"
out="$(run_install)"; rc=$?
check "S2 activate exits 0" test "$rc" = 0
check "S2 exactly one load" test "$(load_count)" = 1
check "S2 load points at local build" assert_file_contains "$HD_USER_LUA" "$HD_PLUGIN_DIR/hyprdrive.so"
check "S2 ryoku markers intact (1 begin)" test "$(grep -c '^-- ryoku-hyprdrive:begin$' "$HD_USER_LUA")" = 1
check "S2 ryoku block otherwise byte-identical" diff <(block_without_load "$HD_USER_LUA") "$SB/block-before.txt"
check "S2 user settings above preserved" assert_file_contains "$HD_USER_LUA" "border_size = 3"
check "S2 user line below preserved" assert_file_contains "$HD_USER_LUA" "local my_marker = true"
check "S2 panorama config block present once" test "$(grep -c '^-- ryoku-hyprdrive-panorama:begin$' "$HD_USER_LUA")" = 1
check "S2 .abi receipt matches" test "$(cat "$HD_PLUGIN_DIR/hyprdrive.abi")" = "$FIXTURE_ABI"
check "S2 manifest copied" test -s "$HD_PLUGIN_DIR/hyprdrive.manifest.json"
check "S2 sync invoked once" test "$(grep -c sync "$HD_TEST_SYNC_LOG" 2>/dev/null || echo 0)" = 1
if command -v luac >/dev/null 2>&1; then
    check "S2 user.lua is valid Lua" luac -p "$HD_USER_LUA"
fi

# ==============================================================================
# S3: idempotent re-run on the S2 sandbox
# ==============================================================================
out="$(run_install)"; rc=$?
check "S3 re-run exits 0" test "$rc" = 0
check "S3 still exactly one load" test "$(load_count)" = 1
check "S3 panorama block still once" test "$(grep -c '^-- ryoku-hyprdrive-panorama:begin$' "$HD_USER_LUA")" = 1

# ==============================================================================
# S9 (run here, reuses S2 state): uninstall back to packaged
# ==============================================================================
out="$(run_install --uninstall)"; rc=$?
check "S9 uninstall exits 0" test "$rc" = 0
check "S9 local .so removed" test ! -f "$HD_PLUGIN_DIR/hyprdrive.so"
check "S9 panorama config gone" assert_file_not_contains "$HD_USER_LUA" "ryoku-hyprdrive-panorama:begin"
check "S9 exactly one load (packaged)" test "$(load_count)" = 1
check "S9 load points at packaged build" assert_file_contains "$HD_USER_LUA" '"/usr/lib/hyprland/plugins/hyprdrive.so"'

# ==============================================================================
# S4: stage-only (running ABI differs from installed)
# ==============================================================================
setup_scenario s4
export HD_TEST_RUNNING_ABI="$STALE_ABI"
base_user_lua > "$HD_USER_LUA"
out="$(run_install)"; rc=$?
check "S4 stage exits 0" test "$rc" = 0
check "S4 local .so staged" test -f "$HD_PLUGIN_DIR/hyprdrive.so"
check "S4 load still packaged" assert_file_contains "$HD_USER_LUA" '"/usr/lib/hyprland/plugins/hyprdrive.so"'
check "S4 load still single" test "$(load_count)" = 1
check "S4 no panorama config block yet" assert_file_not_contains "$HD_USER_LUA" "ryoku-hyprdrive-panorama:begin"
check "S4 sync not invoked" test ! -f "$HD_TEST_SYNC_LOG"
check "S4 output explains next login" grep -qi 'next login' <<<"$out"

# S4b: --activate refused in the same mismatch state
out="$(run_install --activate)"; rc=$?
check "S4b --activate refused on ABI mismatch" test "$rc" != 0

# ==============================================================================
# S5: stale artifact refused, nothing changes
# ==============================================================================
setup_scenario s5
export HD_TEST_RUNNING_ABI="$FIXTURE_ABI"
export HD_SRC_SO="$SANDBOX/artifact-stale/hyprdrive.so"
export HD_SRC_MANIFEST="$SANDBOX/artifact-stale/hyprdrive.manifest.json"
base_user_lua > "$HD_USER_LUA"
before="$(sha256sum "$HD_USER_LUA" | awk '{print $1}')"
out="$(run_install)"; rc=$?
check "S5 stale artifact refused" test "$rc" != 0
check "S5 user.lua unchanged" test "$(sha256sum "$HD_USER_LUA" | awk '{print $1}')" = "$before"
check "S5 nothing installed" test ! -f "$HD_PLUGIN_DIR/hyprdrive.so"

# ==============================================================================
# S6: duplicate load declarations refused
# ==============================================================================
setup_scenario s6
export HD_TEST_RUNNING_ABI="$FIXTURE_ABI"
base_user_lua > "$HD_USER_LUA"
printf 'pcall(hl.plugin.load, "/usr/lib/hyprland/plugins/hyprdrive.so")\n' >> "$HD_USER_LUA"
before="$(sha256sum "$HD_USER_LUA" | awk '{print $1}')"
out="$(run_install)"; rc=$?
check "S6 duplicate loads refused" test "$rc" != 0
check "S6 user.lua unchanged" test "$(sha256sum "$HD_USER_LUA" | awk '{print $1}')" = "$before"
check "S6 nothing installed" test ! -f "$HD_PLUGIN_DIR/hyprdrive.so"

# ==============================================================================
# S7: legacy dual-load block migrated away
# ==============================================================================
setup_scenario s7
export HD_TEST_RUNNING_ABI="$FIXTURE_ABI"
{
    printf '%s\n' '-- ryoku-hyprdrive-panorama-load:begin'
    printf 'pcall(hl.plugin.load, "/home/sp/.local/lib/hyprland/plugins/hyprdrive.so")\n'
    printf '%s\n' '-- ryoku-hyprdrive-panorama-load:end'
    base_user_lua
} > "$HD_USER_LUA"
out="$(run_install)"; rc=$?
check "S7 legacy migration exits 0" test "$rc" = 0
check "S7 legacy block gone" assert_file_not_contains "$HD_USER_LUA" "ryoku-hyprdrive-panorama-load"
check "S7 exactly one load" test "$(load_count)" = 1
check "S7 load is the local build" assert_file_contains "$HD_USER_LUA" "$HD_PLUGIN_DIR/hyprdrive.so"

# ==============================================================================
# S8: dry-run changes nothing
# ==============================================================================
setup_scenario s8
export HD_TEST_RUNNING_ABI="$FIXTURE_ABI"
base_user_lua > "$HD_USER_LUA"
before="$(sha256sum "$HD_USER_LUA" | awk '{print $1}')"
out="$(run_install --dry-run)"; rc=$?
check "S8 dry-run exits 0" test "$rc" = 0
check "S8 user.lua unchanged" test "$(sha256sum "$HD_USER_LUA" | awk '{print $1}')" = "$before"
check "S8 nothing installed" test ! -f "$HD_PLUGIN_DIR/hyprdrive.so"
check "S8 sync not invoked" test ! -f "$HD_TEST_SYNC_LOG"

# ==============================================================================
# S11: concurrent install lock
# ==============================================================================
if command -v flock >/dev/null 2>&1; then
    setup_scenario s11
    export HD_TEST_RUNNING_ABI="$FIXTURE_ABI"
    base_user_lua > "$HD_USER_LUA"
    ( flock -x 9; sleep 3 ) 9>"$XDG_RUNTIME_DIR/hyprdrive-install.lock" &
    holder=$!
    sleep 0.5
    out="$(run_install)"; rc=$?
    check "S11 concurrent install refused" test "$rc" != 0
    check "S11 lock message" grep -q 'another hyprdrive installation' <<<"$out"
    wait "$holder" 2>/dev/null || true
fi

printf 'abi_compat_test: %d checks, %d failed\n' "$CHECKS" "$FAILED"
exit "$([ "$FAILED" = 0 ] && echo 0 || echo 1)"
