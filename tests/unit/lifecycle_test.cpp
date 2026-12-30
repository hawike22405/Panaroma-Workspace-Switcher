// Host test for Lifecycle.hpp: the plugin state machine every callback and
// config access answers to. One storyline in one binary (the state is process
// global, as it is in the plugin): init, ready, late ready must not resurrect
// a shutting-down image, shutdown latch, stopped, re-init for hyprpm reload.
#include "Lifecycle.hpp"

#include <cstdio>
#include <string_view>

namespace L = Hyprdrive::Lifecycle;

static int g_checks = 0, g_failed = 0;
#define CHECK(c)                                                                                                                                                                   \
    do {                                                                                                                                                                           \
        ++g_checks;                                                                                                                                                                \
        if (!(c)) {                                                                                                                                                                \
            ++g_failed;                                                                                                                                                            \
            std::printf("FAIL %s:%d %s\n", __FILE__, __LINE__, #c);                                                                                                               \
        }                                                                                                                                                                          \
    } while (0)

int main() {
    // Fresh image: nothing may touch configuration yet.
    CHECK(L::state() == L::EState::Uninitialized);
    CHECK(!L::ready());

    // markReady before beginInit is a no-op (registration cannot complete an
    // init that never began).
    L::markReady();
    CHECK(L::state() == L::EState::Uninitialized);
    CHECK(!L::ready());

    // PLUGIN_INIT begins.
    CHECK(L::beginInit());
    CHECK(L::state() == L::EState::Initializing);
    CHECK(!L::ready());

    // A second beginInit while initializing is refused.
    CHECK(!L::beginInit());

    // Registration completes.
    L::markReady();
    CHECK(L::state() == L::EState::Ready);
    CHECK(L::ready());

    // beginInit while ready is refused (no double-init of a live plugin).
    CHECK(!L::beginInit());
    CHECK(L::state() == L::EState::Ready);

    // PLUGIN_EXIT begins: the latch closes. Config access stops at once.
    L::beginShutdown();
    CHECK(L::state() == L::EState::ShuttingDown);
    CHECK(!L::ready());

    // A late markReady (a registerConfig finishing during teardown) must NOT
    // resurrect the plugin.
    L::markReady();
    CHECK(L::state() == L::EState::ShuttingDown);
    CHECK(!L::ready());

    // Shutdown is idempotent, and beginInit stays refused while shutting down.
    L::beginShutdown();
    CHECK(L::state() == L::EState::ShuttingDown);
    CHECK(!L::beginInit());

    // Teardown completes; a hyprpm in-process reload may begin again from
    // Stopped (Workers::reopen()'s shape).
    L::markStopped();
    CHECK(L::state() == L::EState::Stopped);
    CHECK(!L::ready());
    CHECK(L::beginInit());
    CHECK(L::state() == L::EState::Initializing);
    L::markReady();
    CHECK(L::ready());

    // A failed init latches Failed and refuses both re-init and resurrection;
    // beginShutdown must not drag it back to ShuttingDown.
    L::markFailed();
    CHECK(L::state() == L::EState::Failed);
    CHECK(!L::ready());
    CHECK(!L::beginInit());
    L::beginShutdown();
    CHECK(L::state() == L::EState::Failed);
    L::markReady();
    CHECK(L::state() == L::EState::Failed);

    // Names are stable strings for the debug reporter.
    CHECK(std::string_view(L::name(L::EState::Ready)) == "ready");
    CHECK(std::string_view(L::name(L::EState::ShuttingDown)) == "shutting-down");

    std::printf("lifecycle_test: %d checks, %d failed\n", g_checks, g_failed);
    return g_failed ? 1 : 0;
}
