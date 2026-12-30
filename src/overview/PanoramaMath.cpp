// Panorama math implementation: projection and its inverse for hit testing.

#include "PanoramaMath.hpp"
#include "PanoramaModel.hpp"

#include <hyprutils/math/Mat3x3.hpp>
#include <cmath>

namespace Hyprdrive::Panorama {

using Hyprutils::Math::Mat3x3;
using Hyprutils::Math::Vector2D;
using Hyprutils::Math::CBox;

std::array<Vector2D, 4> projectCard(const Card& card, const ProjectionParams& params, float currentAngle) {
    // Card local corners in [-0.5, 0.5] x [-0.5, 0.5]
    const float hw = 0.5F * card.scale;
    const float hh = 0.5F * card.scale / params.cardAspect;
    std::array<Vector2D, 4> corners = {
        Vector2D{-hw, -hh},
        Vector2D{ hw, -hh},
        Vector2D{ hw,  hh},
        Vector2D{-hw,  hh}
    };

    // Apply card rotation around Y axis (curved ring)
    const float angle = card.angle;
    const float cosA = std::cos(angle);
    const float sinA = std::sin(angle);
    const float z = params.zoomOut;

    for (auto& c : corners) {
        // Rotate around Y axis (horizontal curve)
        const float x = c.x * cosA - z * sinA;
        const float newZ = c.x * sinA + z * cosA;
        c.x = x;
        // Perspective divide
        const float w = 1.F + newZ;
        c.x /= w;
        c.y /= w;
    }

    // Transform to screen space
    const float cx = params.monitorWidth * 0.5F;
    const float cy = params.monitorHeight * 0.5F;
    for (auto& c : corners) {
        c.x = cx + c.x * params.monitorWidth * 0.5F;
        c.y = cy + c.y * params.monitorHeight * 0.5F;
    }

    return corners;
}

std::optional<std::pair<size_t, Vector2D>> unprojectPoint(const Vector2D& point, const PanoramaState& state,
                                                          const ProjectionParams& params, size_t activeIndex) {
    // Simplified: just check which card's projected bounds contain the point
    for (size_t i = 0; i < state.cards.size(); ++i) {
        const auto corners = projectCard(state.cards[i], params, state.currentAngle);
        // Check if point is inside the quad (simplified: bounding box check)
        float minX = (float)corners[0].x, maxX = (float)corners[0].x;
        float minY = (float)corners[0].y, maxY = (float)corners[0].y;
        for (size_t j = 1; j < 4; ++j) {
            minX = std::min(minX, (float)corners[j].x);
            maxX = std::max(maxX, (float)corners[j].x);
            minY = std::min(minY, (float)corners[j].y);
            maxY = std::max(maxY, (float)corners[j].y);
        }
        if (point.x >= minX && point.x <= maxX && point.y >= minY && point.y <= maxY) {
            // Compute local UV
            Vector2D local = {(point.x - minX) / (maxX - minX), (point.y - minY) / (maxY - minY)};
            return {{i, local}};
        }
    }
    return std::nullopt;
}

CBox cardScreenBounds(const Card& card, const ProjectionParams& params, float currentAngle) {
    const auto corners = projectCard(card, params, currentAngle);
    float minX = (float)corners[0].x, maxX = (float)corners[0].x;
    float minY = (float)corners[0].y, maxY = (float)corners[0].y;
    for (size_t j = 1; j < 4; ++j) {
        minX = std::min(minX, (float)corners[j].x);
        maxX = std::max(maxX, (float)corners[j].x);
        minY = std::min(minY, (float)corners[j].y);
        maxY = std::max(maxY, (float)corners[j].y);
    }
    return CBox{minX, minY, maxX - minX, maxY - minY};
}

float cardDepth(const Card& card, float zoomOut) {
    // Front card (angle 0) = 0, further back = positive
    return std::abs(card.angle) * zoomOut;
}

Mat3x3 cardMVP(const Card& card, const ProjectionParams& params, float currentAngle) {
    // Build the model-view-projection matrix for the card
    // Start with identity
    Mat3x3 mvp = Mat3x3::identity();

    // Scale to card size
    const float hw = 0.5F * card.scale;
    const float hh = 0.5F * card.scale / params.cardAspect;
    mvp.scale({hw * 2.F, hh * 2.F});

    // Rotate around Y axis for curved ring
    const float angle = card.angle;
    const float cosA = std::cos(angle);
    const float sinA = std::sin(angle);
    const float z = params.zoomOut;

    // Create rotation matrix for Y-axis rotation with perspective
    std::array<float, 9> rot = {
        cosA, 0.F, -sinA * z,
        0.F,  1.F, 0.F,
        sinA / z, 0.F, cosA
    };
    Mat3x3 rotMat(rot);
    mvp.multiply(rotMat);

    // Translate to screen center
    mvp.translate({params.monitorWidth * 0.5F, params.monitorHeight * 0.5F});

    // Apply output projection
    Mat3x3 proj = Mat3x3::outputProjection({params.monitorWidth, params.monitorHeight}, Hyprutils::Math::HYPRUTILS_TRANSFORM_NORMAL);
    mvp.multiply(proj);

    return mvp;
}

} // namespace Hyprdrive::Panorama