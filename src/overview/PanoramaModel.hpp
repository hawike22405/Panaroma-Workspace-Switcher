#pragma once

// Panorama model: card order, angle-to-index, snapping, velocity.
// Pure math -- no Hyprland headers, no config. Host-testable.

#include <hyprutils/math/Vector2D.hpp>
#include <vector>
#include <cstddef>

namespace Hyprdrive::Panorama {

using Hyprutils::Math::Vector2D;

struct Card {
    size_t workspaceIndex = 0;   // index into the overview's workspace images
    float  angle = 0.F;          // radians, 0 = front-facing
    float  scale = 1.F;          // 1.0 at front, shrink for side cards
    float  alpha = 1.F;          // depth fade for side cards
    bool   live = true;          // render at full resolution
    float  zDepth = 0.F;         // for back-to-front sorting
};

struct PanoramaState {
    std::vector<Card> cards;
    float  currentAngle = 0.F;     // radians, camera angle
    float  targetAngle = 0.F;      // where we're settling
    float  velocity = 0.F;         // radians/frame
    size_t cardCount = 0;
    bool   wrap = false;           // endless ring
    float  curve = 1.0F;           // 0 = flat, 1 = full curve
    float  gap = 0.04F;            // space between cards (radians)
    float  zoomOut = 0.45F;        // camera pull-back
    float  shrink = 0.10F;         // card shrink when open
    float  depthFade = 0.60F;      // fading of side cards
    int    liveNeighbors = 1;      // live cards on each side
};

struct PanoramaConfig {
    float curve = 1.0F;
    float gap = 0.04F;
    float zoomOut = 0.45F;
    float shrink = 0.10F;
    float depthFade = 0.60F;
    float swipeDistance = 300.F;  // finger travel per card (px)
    float commitThreshold = 0.20F; // fraction needed to advance
    bool  wrap = false;
    int   liveNeighbors = 1;
};

constexpr float PI = 3.14159265358979323846F;
constexpr float TWO_PI = 2.F * PI;

// Build the card ring for the given workspace count and config.
PanoramaState buildRing(size_t workspaceCount, const PanoramaConfig& config, size_t activeIndex);

// Update card angles, scales, alphas from currentAngle.
void updateCards(PanoramaState& state, const PanoramaConfig& config, size_t activeIndex);

// Snap currentAngle to nearest card index.
size_t snapToCard(const PanoramaState& state, size_t activeIndex);

// Apply velocity and return true if still moving.
bool stepVelocity(PanoramaState& state, float dt);

// Convert finger delta (px) to angle delta (radians).
float fingerDeltaToAngle(float deltaPx, float gestureDistance, float curve);

// Hit test: which card (workspaceIndex) is at the given normalized screen coordinate?
// point is in [-1, 1] x [-1, 1] monitor-local render space.
std::optional<size_t> hitTestCard(const PanoramaState& state, const Vector2D& point, float monitorScale);

// Convert card index to angle.
float indexToAngle(const PanoramaState& state, size_t index, size_t activeIndex);

// Clamp angle to valid range (respecting wrap).
float clampAngle(const PanoramaState& state, float angle);

// Detent warp: g(u) = u - (K/2pi)*sin(2pi*u) across one interval.
// K = curve strength, u in [0,1] across one card-to-card step.
float detentWarp(float u, float k);

// Interpolate angle with detent snapping.
float interpolateAngle(float from, float to, float t, float detentStrength);

} // namespace Hyprdrive::Panorama