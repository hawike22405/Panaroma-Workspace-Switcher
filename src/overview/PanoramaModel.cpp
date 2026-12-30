// Panorama model implementation: card order, angle-to-index, snapping, velocity.

#include "PanoramaModel.hpp"
#include "PanoramaMath.hpp"

#include <cmath>
#include <algorithm>

namespace Hyprdrive::Panorama {

PanoramaState buildRing(size_t workspaceCount, const PanoramaConfig& config, size_t activeIndex) {
    PanoramaState state;
    state.cardCount = workspaceCount;
    state.curve = config.curve;
    state.gap = config.gap;
    state.zoomOut = config.zoomOut;
    state.shrink = config.shrink;
    state.depthFade = config.depthFade;
    state.wrap = config.wrap;
    state.liveNeighbors = config.liveNeighbors;
    state.currentAngle = 0.F;
    state.targetAngle = 0.F;
    state.velocity = 0.F;

    const float CARD_ANGLE = config.gap + TWO_PI / std::max<size_t>(1, workspaceCount);

    state.cards.reserve(workspaceCount);
    for (size_t i = 0; i < workspaceCount; ++i) {
        Card card;
        card.workspaceIndex = i;
        card.angle = (i >= activeIndex ? (i - activeIndex) : (i + workspaceCount - activeIndex)) * CARD_ANGLE;
        if (card.angle > PI) card.angle -= TWO_PI;
        card.scale = 1.F;
        card.alpha = 1.F;
        card.live = (i == activeIndex ||
                     (config.liveNeighbors > 0 &&
                      (i >= activeIndex && i < activeIndex + config.liveNeighbors) ||
                      (i + workspaceCount >= activeIndex && i + workspaceCount < activeIndex + config.liveNeighbors)));
        card.zDepth = std::abs(card.angle) * config.zoomOut;
        state.cards.push_back(card);
    }

    updateCards(state, config, activeIndex);
    return state;
}

void updateCards(PanoramaState& state, const PanoramaConfig& config, size_t activeIndex) {
    const size_t count = state.cards.size();
    if (count == 0) return;

    const float CARD_ANGLE = config.gap + TWO_PI / count;
    const float HALF_ANGLE = CARD_ANGLE * 0.5F;

    for (size_t i = 0; i < count; ++i) {
        auto& card = state.cards[i];

        // Calculate angular distance from current angle
        float angleDiff = card.angle - state.currentAngle;
        // Normalize to [-PI, PI]
        while (angleDiff > PI) angleDiff -= TWO_PI;
        while (angleDiff < -PI) angleDiff += TWO_PI;

        // Scale based on angular distance
        const float absAngle = std::abs(angleDiff);
        if (absAngle < HALF_ANGLE) {
            // Front card or near front
            card.scale = 1.F - config.shrink * (absAngle / HALF_ANGLE);
            card.alpha = 1.F - config.depthFade * (absAngle / HALF_ANGLE);
        } else {
            card.scale = 1.F - config.shrink;
            card.alpha = 1.F - config.depthFade;
        }

        card.zDepth = absAngle * config.zoomOut;
        card.live = (i == activeIndex ||
                     (config.liveNeighbors > 0 &&
                      (absAngle < CARD_ANGLE * config.liveNeighbors)));
    }
}

size_t snapToCard(const PanoramaState& state, size_t activeIndex) {
    if (state.cards.empty()) return activeIndex;

    const float CARD_ANGLE = state.gap + TWO_PI / state.cards.size();
    const float normalizedAngle = fmodf(state.currentAngle + PI, TWO_PI);
    if (normalizedAngle < 0) return 0;
    const size_t idx = static_cast<size_t>(std::round(normalizedAngle / CARD_ANGLE));
    return std::min(idx, state.cards.size() - 1);
}

bool stepVelocity(PanoramaState& state, float dt) {
    if (std::abs(state.velocity) < 0.001F)
        return false;

    state.currentAngle += state.velocity * dt;
    state.velocity *= 0.95F; // friction

    // Clamp if not wrapping
    if (!state.wrap) {
        const float maxAngle = (state.cards.size() - 1) * (state.gap + TWO_PI / state.cards.size());
        state.currentAngle = std::clamp(state.currentAngle, 0.F, maxAngle);
    } else {
        // Wrap around
        while (state.currentAngle < 0.F) state.currentAngle += TWO_PI;
        while (state.currentAngle >= TWO_PI) state.currentAngle -= TWO_PI;
    }

    return std::abs(state.velocity) > 0.001F;
}

float fingerDeltaToAngle(float deltaPx, float gestureDistance, float curve) {
    // Convert finger travel in pixels to angle in radians
    // One gestureDistance = one card step = CARD_ANGLE radians
    // But CARD_ANGLE depends on card count, so we use a base conversion
    // Base: 300px = PI/6 radians (30 degrees) as a reasonable default
    const float BASE_ANGLE_PER_GESTURE = PI / 6.F;
    return (deltaPx / gestureDistance) * BASE_ANGLE_PER_GESTURE * curve;
}

float detentWarp(float u, float k) {
    if (k <= 0.0F)
        return u;

    constexpr float TWO_PI = 6.283185307179586F;
    return u - (k / TWO_PI) * std::sin(TWO_PI * u);
}

float interpolateAngle(float from, float to, float t, float detentStrength) {
    // Simple linear interpolation for now
    // Could add detent warp here if needed
    return from + (to - from) * t;
}

} // namespace Hyprdrive::Panorama