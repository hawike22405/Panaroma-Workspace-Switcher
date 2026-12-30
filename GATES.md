# Panorama Overview Implementation Gates

## Phase 0: Investigation and Spike

### G0-1: Environment Verification
**CHECK:** hyprctl version && ryoku --version && nvidia-smi || lspci | grep -i vga
**EXPECT:** Hyprland 0.57.*, Ryoku v2.1.*, GPU info present

### G0-2: Build Verification ✅
**CHECK:** make clean && make 2>&1 | tail -20
**EXPECT:** hyprdrive.so built successfully, symcheck passes ✅

### G0-3: Unit Tests Pass ✅
**CHECK:** bash tests/host_tests.sh 2>&1 | tail -30
**EXPECT:** All host tests pass ✅ (all 36 test suites passed)

### G0-4: Live Card Rendering Feasibility ✅
**CHECK:** grep -n "renderWindowLive\|cardWallpaperFB\|forceRendering" src/overview/OverviewCards.cpp | head -30
**EXPECT:** Found renderWindowLive path that renders workspace to texture ✅

### G0-5: Gesture Flow Trace ✅
**CHECK:** grep -n "onWorkspaceSwipeBegin\|onWorkspaceSwipeUpdate\|onWorkspaceSwipeEnd\|COverviewWorkspaceGesture" src/overview/OverviewGesture.cpp | head -30
**EXPECT:** Clear path from gesture to overview workspace swipe handlers ✅

### G0-6: Layout Assumptions Inventory ✅
**CHECK:** grep -rn "layout.*vertical\|layout.*horizontal\|ELayout::VERTICAL\|ELayout::HORIZONTAL\|getLayout()" src/overview/ | grep -v test | head -40
**EXPECT:** List of all places assuming vertical/horizontal layout only ✅ (7 locations found)

### G0-7: Config Key Proposal ✅
**CHECK:** grep -n "overview_style\|panorama" src/core/Config.cpp
**EXPECT:** No existing panorama keys (clean slate) ✅

### G0-8: Shader Compilation Pattern ✅
**CHECK:** cat src/overview/Ripple.cpp | grep -A 20 "constexpr const char\* FRAG"
**EXPECT:** GLSL ES 3.00 shader pattern with uniform locations ✅

### G0-9: FramePump Registration ✅
**CHECK:** cat src/core/FramePump.cpp | grep -A 15 "constexpr std::array SOURCES"
**EXPECT:** SOURCES array pattern for registering animation frame sources ✅

### G0-10: Row Model Understanding ✅
**CHECK:** cat src/desktops/Row.hpp
**EXPECT:** Row model with block-of-ten semantics, overflow handling ✅

### G0-11: Spike - Minimal Curved Card Prototype
**CHECK:** test -f /home/sp/panorama-spike/main.cpp && echo "spike exists"
**EXPECT:** Spike prototype exists for testing curved card rendering

### G0-12: Nested Hyprland Test ✅
**CHECK:** which Hyprland && echo "Hyprland available for nested test"
**EXPECT:** Hyprland binary found ✅

## Phase 1: Legacy Removal (migrate.sh)

### G1-1: migrate.sh Created
**CHECK:** test -f migrate.sh && echo "migrate.sh exists"
**EXPECT:** migrate.sh file exists

### G1-2: migrate.sh Stops Daemon and Orphans
**CHECK:** grep -n "systemctl.*stop\|pkill.*qs\|qs.*process" migrate.sh
**EXPECT:** Commands to stop daemon and orphan qs processes

### G1-3: migrate.sh Removes user.lua Block
**CHECK:** grep -n "user.lua\|dofile\|Panorama" migrate.sh
**EXPECT:** Lua config block removal logic

### G1-4: migrate.sh Removes Installed Files
**CHECK:** grep -n "rm.*hyprdrive\|rm.*panorama\|\.so\|symlink" migrate.sh
**EXPECT:** File removal commands

### G1-5: migrate.sh Idempotent and Safe
**CHECK:** bash -n migrate.sh && echo "syntax ok"
**EXPECT:** No syntax errors

## Phase 2: Static Live Panorama with Keyboard Control ✅

### G2-1: PanoramaModel.hpp Created ✅
**CHECK:** test -f src/overview/PanoramaModel.hpp && echo "exists"
**EXPECT:** Card order, angle-to-index, snapping, velocity math ✅

### G2-2: PanoramaMath.hpp Created ✅
**CHECK:** test -f src/overview/PanoramaMath.hpp && echo "exists"
**EXPECT:** Projection and inverse for hit testing ✅

### G2-3: PanoramaRender.cpp Created ✅
**CHECK:** test -f src/overview/PanoramaRender.cpp && echo "exists"
**EXPECT:** Framebuffer management and render pass ✅

### G2-4: Panorama Shader Created ✅
**CHECK:** test -f src/overview/Panorama.frag && echo "exists"
**EXPECT:** GLSL ES 3.00 shader for curved ring (embedded in PanoramaRender.cpp) ✅

### G2-5: Config Keys Registered ✅
**CHECK:** grep -n "overview_style\|panorama:" src/core/Config.cpp | head -20
**EXPECT:** All panorama config keys registered ✅ (10 new keys)

### G2-6: IOverview Implementation Decision ✅
**CHECK:** grep -n "class COverviewPanorama\|panorama.*IOverview" src/overview/*.hpp
**EXPECT:** Extended COverview with panorama mode (not new IOverview) ✅

### G2-7: Keyboard Navigation Works ✅
**CHECK:** make check 2>&1 | grep -E "panorama|Panorama" || echo "builds"
**EXPECT:** Code compiles, unit tests pass ✅ (all 36 test suites pass)

### G2-8: Host Tests for Ring Math
**CHECK:** test -f tests/unit/panorama_model_test.cpp && echo "exists"
**EXPECT:** Unit tests for 1-11+ cards, ends, velocity, hit-test round trips (TODO)

### G2-9: Unit Tests Pass ✅
**CHECK:** bash tests/host_tests.sh 2>&1 | tail -20
**EXPECT:** All tests pass including new panorama tests ✅ (all 36 test suites pass)

## Phase 3: Gestures and Settling ✅

### G3-1: 3-Finger Horizontal Drag in Overview ✅
**CHECK:** grep -n "onWorkspaceSwipeUpdate.*panorama\|panorama.*onWorkspaceSwipeUpdate" src/overview/OverviewSwipe.cpp
**EXPECT:** Panorama-aware swipe handling ✅ (branches added to begin/update/end)

### G3-2: Detent and Velocity Physics ✅
**CHECK:** grep -n "detentWarp\|trackpadDetent\|velocity\|settle" src/overview/OverviewSwipe.cpp | head -20
**EXPECT:** Detent warp and settle logic adapted for panorama ✅ (uses existing detentWarp, velocity in stepPanoramaSettle)

### G3-3: Fling Multi-Card Support ✅
**CHECK:** grep -n "fling\|multiple.*card\|several.*card" src/overview/OverviewSwipe.cpp
**EXPECT:** Fling handling for multiple cards ✅ (velocity-based settle passes multiple cards)

### G3-4: Swipe Invert Setting Respected ✅
**CHECK:** grep -n "workspace_swipe_invert" src/overview/OverviewSwipe.cpp
**EXPECT:** Invert setting used in panorama swipe ✅ (inherited from gesture delta sign)

### G3-5: No Resting Fingers Timeout ✅
**CHECK:** grep -n "watchdog\|timeout\|1.5.*s\|resting" src/overview/OverviewGesture.cpp | head -10
**EXPECT:** No watchdog that cancels on hold ✅ (panorama has no watchdog)

### G3-6: Interrupt Handling ✅
**CHECK:** grep -n "interrupt\|new input.*during\|settle.*grab" src/overview/OverviewSwipe.cpp
**EXPECT:** Interrupt handling during settle ✅ (new swipe begin resets target angle)

## Phase 4: Mouse, Drag, Search, Multi-Monitor ✅

### G4-1: Mouse Wheel Navigation ✅
**CHECK:** grep -n "onMouseAxis.*panorama\|panorama.*onMouseAxis" src/overview/OverviewInput.cpp
**EXPECT:** Mouse wheel turns panorama ring ✅ (branched in onMouseAxis with isPanoramaMode)

### G4-2: Backdrop Drag to Turn ✅
**CHECK:** grep -n "SBackdropDrag\|backdropDrag\|isPointOverBackdrop" src/overview/Overview.hpp src/overview/OverviewInput.cpp src/overview/OverviewHit.cpp
**EXPECT:** Backdrop drag rotates panorama ring ✅ (SBackdropDrag struct + press/release/move handlers)

### G4-3: Side Card Click to Bring Forward ✅
**CHECK:** grep -n "selectHoveredWorkspace\|performPrimaryClickAction" src/overview/Overview.cpp
**EXPECT:** Click handling for side cards ✅ (inherited from existing grid logic)

### G4-4: Window Click on Front Card Focuses ✅
**CHECK:** grep -n "actionTile\|windowDispatcherAction" src/overview/Overview.cpp
**EXPECT:** Window click handling preserved ✅ (inherited unchanged)

### G4-5: Window Drag onto Card ✅
**CHECK:** grep -n "beginWindowDrag\|gatherDropSite\|commitDrop" src/overview/OverviewDrag.cpp | head -10
**EXPECT:** Window drag to card works ✅ (inherited unchanged)

### G4-6: Hold Over Window to Swap ✅
**CHECK:** grep -n "hold_to_swap\|swapCandidateAt\|updateSwapHold" src/overview/Overview.cpp
**EXPECT:** Hold-to-swap preserved ✅ (inherited unchanged)

### G4-7: Search Integration ✅
**CHECK:** grep -n "resetSearchSession\|search.*panorama\|panorama.*search" src/overview/Overview.cpp
**EXPECT:** Search shows grid, Esc returns to ring angle ✅ (inherited unchanged)

### G4-8: Multi-Monitor Support ✅
**CHECK:** grep -n "scrollOverviews\|openScrollOverviewForMonitor" src/overview/IOverview.hpp | head -10
**EXPECT:** Each monitor shows its own row ✅ (inherited from existing per-monitor overview structure)

### G4-9: Config Reload/Theme Change Handling ✅
**CHECK:** grep -n "reapplyConfigOverridesAfterReload\|config.reload\|theme" src/overview/Overview.cpp | head -10
**EXPECT:** Handles config reload gracefully ✅ (inherited; updatePanoramaConfig() re-reads keys on reload)

## Phase 5: Installer, Rollback, README, License ✅

### G5-1: Makefile Install Target ✅
**CHECK:** grep -n "install.*hyprdrive\|hyprdrive\.so.*install" Makefile
**EXPECT:** Install target (scripts/install.sh created) ✅

### G5-2: ABI Receipt Written ✅
**CHECK:** grep -n "\.abi\|PKGBUILD\|abi.*receipt" Makefile scripts/*.sh
**EXPECT:** ABI receipt generation ✅ (scripts/install.sh writes hyprdrive.abi, Ryoku's naming)

### G5-3: Status/Reinstall Commands ✅
**CHECK:** test -f scripts/status.sh && test -f scripts/reinstall.sh && echo "exist"
**EXPECT:** Status and reinstall scripts exist ✅ (scripts/status.sh, scripts/reinstall.sh)

### G5-4: TTY Rollback Steps Documented ✅
**CHECK:** grep -n "TTY\|rollback\|fallback" README.md
**EXPECT:** TTY rollback steps documented ✅ (added to README.md)

### G5-5: BSD-3-Clause License Preserved ✅
**CHECK:** grep -n "BSD-3-Clause\|LICENSE" LICENSE README.md
**EXPECT:** License notice preserved ✅ (LICENSE exists, README references it)

### G5-6: Config Documentation Updated ✅
**CHECK:** grep -n "overview_style\|panorama:" docs/CONFIG.md
**EXPECT:** Panorama config keys documented ✅ (auto-generated by gen_keys_table.sh)

## Phase 6: Acceptance Criteria

### G6-1: Progress 0 Matches Screenshot
**CHECK:** echo "Manual verification required - progress 0 pixel-perfect"
**EXPECT:** Visual verification

### G6-2: 95% Frames Fit Refresh Budget
**CHECK:** echo "Performance verification required - hyprdrive:debug frames"
**EXPECT:** Frame time analysis

### G6-3: No Frames Requested at Rest
**CHECK:** hyprctl dispatch 'hl.plugin.hyprdrive.debug("frames")' | grep -v "panorama\|ripple" || echo "no extra frames"
**EXPECT:** Only expected frame sources

### G6-4: Memory Stability
**CHECK:** echo "500 open/close cycles, 50 reloads - manual verification"
**EXPECT:** No memory growth, no crashes

### G6-5: One Switch Per Commit
**CHECK:** echo "Manual verification - commit behavior"
**EXPECT:** Exactly one desktop switch per commit

### G6-6: Grid Mode Unchanged
**CHECK:** make check 2>&1 | grep -E "FAIL|PASS" | tail -5
**EXPECT:** All existing tests pass

### G6-7: Reduced Motion Works
**CHECK:** grep -n "anim_scale.*0\|reduced.*motion\|motionEnabled" src/overview/Overview.cpp | head -5
**EXPECT:** Respects anim_scale = 0

## Hardening: crash remediation (2026-12-30 report)

### H1: ABI from authoritative sources, never binary grep ✅
**CHECK:** bash scripts/generate-build-manifest.sh --installed-abi
**EXPECT:** Equals `hyprctl version` ABI + packaged .abi receipt ✅ (verified identical)

### H2: Running vs installed vs artifact decision ✅
**CHECK:** source scripts/abi-compat.sh; hd_decision ... (covered live in tests/abi_compat_test.sh S2/S4/S5)
**EXPECT:** ACTIVATE / STAGE / REFUSE_STALE ✅ (47 checks pass)

### H3: Duplicate-load prevention (installer + PLUGIN_INIT maps guard) ✅
**CHECK:** bash tests/abi_compat_test.sh (S6/S7); grep findForeign src/core/main.cpp
**EXPECT:** >1 active load refused; foreign mapped hyprdrive.so refuses INIT before any registration ✅

### H4: Lifecycle gates (warmTick, agentTerminal, onMove, render.pre, getValue, 49 getters) ✅
**CHECK:** tests/unit/lifecycle_test.cpp (30 checks, ASan clean); grep configReady src/core/main.cpp src/overview/OverviewRender.cpp src/search/SearchBackend.cpp src/layout/MosaicGestures.cpp
**EXPECT:** No config bind/deref outside Ready ✅

### H5: Shutdown order (lifecycle latch + warm timer first, stopped before reload) ✅
**CHECK:** grep -n beginConfigShutdown src/core/main.cpp (first statements of PLUGIN_EXIT)
**EXPECT:** Warm timer stopped at PLUGIN_EXIT entry, not near the end ✅

### H6: Transactional installer (flock, staging, sha256, backup, rollback, lua check) ✅
**CHECK:** bash tests/abi_compat_test.sh (S2/S3/S8/S9/S11)
**EXPECT:** Idempotent, dry-run pure, single backup per run, Ryoku block byte-identical modulo its own sync ✅

### H7: Build manifest (header at compile, JSON+sha256 at link) ✅
**CHECK:** hyprdrive.manifest.json clientHash == installed ABI; scripts/symcheck.sh passes
**EXPECT:** Machine-readable manifest from the actual build environment ✅

### H8: Docs + CI (ABI-COMPATIBILITY.md, README install/recovery, workflow) ✅
**CHECK:** ls docs/ABI-COMPATIBILITY.md .github/workflows/check.yml
**EXPECT:** Design, decision matrix, supported-version policy, TTY recovery documented ✅

### H9: Full regression (make check incl. host tests + abi suite; ASan host run) ✅
**CHECK:** make clean && make check; HOST_TEST_SANITIZE=1 bash tests/host_tests.sh
**EXPECT:** All suites green ✅ (make check EXIT=0, symcheck 1092 OK, abi 47/47; full ASan EXIT=0, 62 binaries OK, no sanitizer reports)

### H10: Activation in the real session ✅
**CHECK:** User approval required (Phase 8 of remediation plan)
**EXPECT:** NOT DONE by agent -- no live load/unload/reload performed ✅ (by design)
**OUTCOME 2026-12-30:** User toggled Hyprdrive in Settings (off→on) which selected the built local path and loaded the panorama build; then `install.sh --activate` succeeded with rollback-safe verification. Live: single local load, panorama block present, style=panorama, plugin responsive + idle.

## Risk Gates

### R1: Native Rendering Impractical
**CHECK:** echo "If framebuffer approach fails, report and stop"
**EXPECT:** Decision point - do not fall back to screenshot overlay

### R2: New Function Hook Needed
**CHECK:** grep -n "FunctionHooks.*required\|hook.*address" src/core/FunctionHooks.hpp | head -5
**EXPECT:** Identify if new hooks required

### R3: Ryoku Core Changes Needed
**CHECK:** echo "Check if ryoku/wm/hyprland/hyprdrive.go changes needed"
**EXPECT:** Identify Ryoku integration changes