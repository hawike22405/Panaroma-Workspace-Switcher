#pragma once

#include "PanoramaModel.hpp"
#include "PanoramaMath.hpp"

#include <hyprland/src/output/Monitor.hpp>
#include <hyprland/src/render/Context.hpp>
#include <hyprland/src/render/Framebuffer.hpp>
#include <hyprland/src/helpers/time/Time.hpp>

#include <functional>

namespace Hyprdrive::Panorama {

    // Draw the ring. `renderCard`, when set, paints one workspace live into its
    // card framebuffer (called for live cards only; the overview supplies it
    // because PanoramaRender must not know COverview). Non-live cards keep the
    // dim placeholder they were cleared to at allocation.
    void drawPanorama(Render::CRenderContext& ctx, const PanoramaState& state, const ProjectionParams& params, float currentAngle, float alpha, PHLMONITOR monitor,
                      const Time::steady_tp& now, const std::function<void(size_t, SP<Render::IFramebuffer>)>& renderCard = {});

    void releaseGL();

    void markDirty();

} // namespace Hyprdrive::Panorama
