#pragma once

// Duplicate-instance detection from /proc/self/maps. Pure text handling, so
// the host tests hold it (tests/unit/plugin_maps_test.cpp).
//
// WHY MAPS, AND WHY NOT A STATIC BOOL. Two copies of hyprdrive.so loaded from
// different paths (2026-12-30: a user copy loaded ahead of Ryoku's packaged
// copy) each carry their OWN statics, their own config-value caches and their
// own hooks, all contending on the same plugin:hyprdrive:* namespace -- the
// second mouse move aborted the compositor. A process-local "already loaded"
// flag cannot see the other copy. The kernel's map list can: every mapped
// hyprdrive.so in this process is visible from either copy, by canonical path.
// PLUGIN_INIT checks it before registering anything and refuses (throws, the
// same rejection Hyprland applies to a version mismatch) when a *different*
// hyprdrive.so is already mapped. Same-path reload (hyprpm) maps only itself.
// Fail-closed on purpose: a hardlink under a second name is reported as a
// duplicate too -- load the plugin by one canonical path.

#include <filesystem>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace Hyprdrive::PluginMaps {

    inline std::string canonicalKey(std::string_view path) {
        std::error_code ec;
        std::filesystem::path p{std::string{path}};
        if (!p.is_absolute()) {
            if (const auto cur = std::filesystem::current_path(ec); !ec)
                p = cur / p;
        }
        const auto canon = std::filesystem::weakly_canonical(p, ec);
        return ec ? std::string{path} : canon.string();
    }

    // Every mapped pathname ending in /hyprdrive.so, in map order. A trailing
    // " (deleted)" (the file was replaced under a running mapping) is part of
    // the kernel's rendering, not of the path.
    inline std::vector<std::string> hyprdrivePaths(std::string_view mapsText) {
        std::vector<std::string> out;
        size_t                   pos = 0;
        while (pos < mapsText.size()) {
            const size_t       nl   = mapsText.find('\n', pos);
            const std::string_view line = mapsText.substr(pos, nl == std::string_view::npos ? std::string_view::npos : nl - pos);
            pos                       = nl == std::string_view::npos ? mapsText.size() : nl + 1;

            const size_t slash = line.find('/');
            if (slash == std::string_view::npos)
                continue;
            std::string path{line.substr(slash)};
            constexpr std::string_view DELETED = " (deleted)";
            if (path.ends_with(DELETED))
                path.resize(path.size() - DELETED.size());
            if (path.ends_with("/hyprdrive.so"))
                out.push_back(std::move(path));
        }
        return out;
    }

    // The first mapped hyprdrive.so that is NOT this image's own file, if any.
    inline std::optional<std::string> findForeign(std::string_view mapsText, std::string_view ownPath) {
        const std::string own = canonicalKey(ownPath);
        for (const auto& path : hyprdrivePaths(mapsText)) {
            if (canonicalKey(path) != own)
                return path;
        }
        return std::nullopt;
    }

} // namespace Hyprdrive::PluginMaps
