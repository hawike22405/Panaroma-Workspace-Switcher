// Host test for PluginMaps.hpp: finding a *foreign* hyprdrive.so in
// /proc/self/maps (the 2026-12-30 dual-load crash: ~/.local copy and the
// packaged /usr/lib copy mapped into one process, each blind to the other).
#include "PluginMaps.hpp"

#include <cstdio>
#include <string>

static int g_checks = 0, g_failed = 0;
#define CHECK(c)                                                                                                                                                                   \
    do {                                                                                                                                                                           \
        ++g_checks;                                                                                                                                                                \
        if (!(c)) {                                                                                                                                                                \
            ++g_failed;                                                                                                                                                            \
            std::printf("FAIL %s:%d %s\n", __FILE__, __LINE__, #c);                                                                                                               \
        }                                                                                                                                                                          \
    } while (0)

using Hyprdrive::PluginMaps::findForeign;
using Hyprdrive::PluginMaps::hyprdrivePaths;

static const std::string PACKAGED = "/usr/lib/hyprland/plugins/hyprdrive.so";
static const std::string LOCAL    = "/home/sp/.local/lib/hyprland/plugins/hyprdrive.so";

static std::string mapsWith(std::initializer_list<std::string> paths) {
    std::string text;
    unsigned long long addr = 0x7f0000000000ULL;
    for (const auto& p : paths) {
        char buf[160];
        std::snprintf(buf, sizeof(buf), "%llx-%llx r-xp 00000000 08:01 1234 ", addr, addr + 0x100000ULL);
        text += buf;
        text += p;
        text += '\n';
        addr += 0x200000ULL;
    }
    return text;
}

int main() {
    // Only this image mapped: no foreign copy.
    {
        const auto m = mapsWith({PACKAGED, "/usr/lib/libfoo.so"});
        CHECK(hyprdrivePaths(m).size() == 1);
        CHECK(!findForeign(m, PACKAGED).has_value());
    }
    // The 2026-12-30 shape: packaged copy already mapped, this image is the
    // user copy (and vice versa) -- a foreign copy either way.
    {
        const auto m1 = mapsWith({PACKAGED, LOCAL});
        const auto f1 = findForeign(m1, LOCAL);
        CHECK(f1.has_value() && *f1 == PACKAGED);

        const auto m2 = mapsWith({LOCAL, PACKAGED});
        const auto f2 = findForeign(m2, PACKAGED);
        CHECK(f2.has_value() && *f2 == LOCAL);
    }
    // No hyprdrive mapped at all (own path unknown to the parser input).
    {
        const auto m = mapsWith({"/usr/lib/libc.so.6"});
        CHECK(hyprdrivePaths(m).empty());
        CHECK(!findForeign(m, PACKAGED).has_value());
    }
    // A replaced-underneath mapping renders with " (deleted)": still the same
    // file, still recognized, and NOT foreign to itself.
    {
        const auto m = mapsWith({PACKAGED + " (deleted)"});
        CHECK(hyprdrivePaths(m).size() == 1);
        CHECK(!findForeign(m, PACKAGED).has_value());
    }
    // Lines without a path (anonymous mappings) are skipped, not misparsed.
    {
        const std::string m = "7f0000000000-7f0000100000 rw-p 00000000 00:00 0 \n" + mapsWith({PACKAGED});
        CHECK(hyprdrivePaths(m).size() == 1);
        CHECK(!findForeign(m, PACKAGED).has_value());
    }
    // Canonicalization: a ./ spelling of the same file is the same file.
    {
        const auto m = mapsWith({"/usr/lib/hyprland/plugins/./hyprdrive.so"});
        CHECK(!findForeign(m, PACKAGED).has_value());
    }
    // A different plugin named similarly is not hyprdrive.
    {
        const auto m = mapsWith({"/usr/lib/hyprland/plugins/hyprdrive-look.so"});
        CHECK(hyprdrivePaths(m).empty());
    }

    std::printf("plugin_maps_test: %d checks, %d failed\n", g_checks, g_failed);
    return g_failed ? 1 : 0;
}
