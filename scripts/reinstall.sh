#!/usr/bin/env bash
# Rebuild hyprdrive and run the transactional installer.
#
# This replaces the old reinstall.sh, which issued live plugin unload/load
# commands -- hot-swapping between /usr/lib and ~/.local copies is precisely
# what crashed the session on 2026-12-30 (twice). The installer stages the
# artifact, verifies ABIs, and lets Ryoku's sync select it; activation takes
# effect at the next config reload or login, never by live plugin surgery.
#
# Usage: scripts/reinstall.sh [--skip-build] [install.sh flags...]

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

SKIP_BUILD=0
ARGS=()
for arg in "$@"; do
    if [[ "$arg" == "--skip-build" ]]; then
        SKIP_BUILD=1
    else
        ARGS+=("$arg")
    fi
done

if [[ "$SKIP_BUILD" != 1 ]]; then
    echo "[reinstall] Building..."
    make -C "$REPO_DIR"
fi

exec bash "$SCRIPT_DIR/install.sh" "${ARGS[@]}"
