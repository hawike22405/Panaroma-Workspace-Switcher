#pragma once

// Panorama math: projection and its inverse for hit testing.
// Matches the shader's vertex transform exactly.

#include <hyprutils/math/Box.hpp>
#include <hyprutils/math/Vector2D.hpp>
#include <optional>

#include "PanoramaModel.hpp"

namespace Hyprdrive::Panorama {

using Hyprutils::Math::CBox;
using Hyprutils::Math::Vector2D;

struct ProjectionParams {
    float monitorWidth;      // render px
    float monitorHeight;     // render px
    float monitorScale;      // output scale factor
    float cardAspect;        // card width / height
    float zoomOut;           // camera pull-back
    float curve;             // 0 = flat, 1 = full curve
    float shrink;            // card shrink factor
    float depthFade;         // alpha fade for side cards
    float gap;               // radians between cards
};

// Project a card's local quad to screen space.
// Returns the 4 corners in monitor-local render px.
std::array<Vector2D, 4> projectCard(const Card& card, const ProjectionParams& params, float currentAngle);

// Inverse projection: given a screen point, find which card (and where on it) was hit.
// Returns {cardIndex, localUV} where localUV is in [0,1]x[0,1] on the card.
std::optional<std::pair<size_t, Vector2D>> unprojectPoint(const Vector2D& point, const PanoramaState& state,
                                                          const ProjectionParams& params, size_t activeIndex);

// Get the card's screen-space bounding box for culling.
CBox cardScreenBounds(const Card& card, const ProjectionParams& params, float currentAngle);

// Calculate card depth (z) for back-to-front sorting.
// Front card (angle 0) = 0, further back = positive.
float cardDepth(const Card& card, float zoomOut);

// Compute card transform matrix (for shader uniform).
// Returns model-view-projection as Mat3x3.
Hyprutils::Math::Mat3x3 cardMVP(const Card& card, const ProjectionParams& params, float currentAngle);

} // namespace Hyprdrive::Panorama