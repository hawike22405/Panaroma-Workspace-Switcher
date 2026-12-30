#pragma once

// The plugin lifecycle: the one state machine every callback, timer and
// config access answers to. Pure (no Hyprland types) so the host tests hold it.
//
// WHY THIS EXISTS. Binding a plugin: config key before the keys are registered
// aborts Hyprland inside CConfigValue::bind -- measured twice (2026-09-29 at
// load, 2026-12-30 during a hot-swap, warmTick -> search:terminal). The old
// guard was a bool (g_pluginKeysRegistered) that was set true once and never
// cleared: it could not say "shutting down", and direct valueRef() getters
// never consulted it at all. One atomic state, consulted by every entry point
// that can run outside PLUGIN_INIT's synchronous body (timers, hooks, render
// callbacks, mouse handlers), closes that whole class:
//
//   Uninitialized --beginInit()--> Initializing --markReady()--> Ready
//        ^                                                    |
//        |                                                    v
//        +-- beginInit() (fresh image) -- Stopped <--markStopped()-- ShuttingDown
//                                                              ^
//   Ready / Initializing --beginShutdown()---------------------+
//   any state --markFailed()--> Failed (terminal until the image is reloaded)
//
// beginShutdown() is a latch: once shutting down, markReady() cannot resurrect
// the plugin -- only a fresh beginInit() from Stopped (hyprpm reloads in
// process) or process restart can. Config access is permitted ONLY in Ready:
// getValue() returns the type's default and valueRef() returns an unbound
// dummy handle in every other state, so an early or late callback degrades to
// a default value instead of aborting the compositor.

#include <atomic>

namespace Hyprdrive::Lifecycle {

    enum class EState : uint8_t {
        Uninitialized,
        Initializing,
        Ready,
        ShuttingDown,
        Stopped,
        Failed,
    };

    inline std::atomic<EState> g_state{EState::Uninitialized};

    inline EState state() {
        return g_state.load(std::memory_order_acquire);
    }

    // True only when registration finished and shutdown has not begun.
    inline bool ready() {
        return state() == EState::Ready;
    }

    // PLUGIN_INIT's first act. True when this image may proceed: a fresh image
    // (Uninitialized) or one an earlier unload left Stopped (hyprpm reloads
    // in-process; Workers::reopen() has the same shape).
    inline bool beginInit() {
        EState expected = EState::Uninitialized;
        if (g_state.compare_exchange_strong(expected, EState::Initializing, std::memory_order_acq_rel))
            return true;
        expected = EState::Stopped;
        return g_state.compare_exchange_strong(expected, EState::Initializing, std::memory_order_acq_rel);
    }

    // Registration complete: callbacks and config access may proceed.
    inline void markReady() {
        // Never resurrect a shutting-down image: PLUGIN_EXIT sets ShuttingDown
        // first, and a late registerConfig() finishing during teardown must
        // not flip it back.
        EState expected = EState::Initializing;
        g_state.compare_exchange_strong(expected, EState::Ready, std::memory_order_acq_rel);
    }

    // PLUGIN_EXIT's first act, before any module shutdown: no new work is
    // scheduled, no callback may touch configuration from here on.
    inline void beginShutdown() {
        EState current = state();
        while (current != EState::Stopped && current != EState::Failed) {
            if (g_state.compare_exchange_weak(current, EState::ShuttingDown, std::memory_order_acq_rel))
                return;
        }
    }

    inline void markStopped() {
        g_state.store(EState::Stopped, std::memory_order_release);
    }

    // INIT is being abandoned (version mismatch, duplicate instance, a required
    // hook missing): Hyprland dlcloses without PLUGIN_EXIT, so nothing here
    // runs again in this image. Recorded for the debug reporters.
    inline void markFailed() {
        g_state.store(EState::Failed, std::memory_order_release);
    }

    inline const char* name(EState s) {
        switch (s) {
            case EState::Uninitialized: return "uninitialized";
            case EState::Initializing:  return "initializing";
            case EState::Ready:         return "ready";
            case EState::ShuttingDown:  return "shutting-down";
            case EState::Stopped:       return "stopped";
            case EState::Failed:        return "failed";
        }
        return "?";
    }

} // namespace Hyprdrive::Lifecycle
