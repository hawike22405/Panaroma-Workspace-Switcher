// Panorama render pass: framebuffers and drawing.
// Ports panorama.frag to GLSL ES 3.00, compiles like Ripple.cpp.

#include "PanoramaRender.hpp"
#include "PanoramaModel.hpp"
#include "PanoramaMath.hpp"
// #include "OverviewCards.hpp" // for renderWindowLive, etc.
#include "MotionClock.hpp"

#include <hyprland/src/Compositor.hpp>
#include <hyprland/src/event/EventBus.hpp>
#include <hyprland/src/helpers/time/Time.hpp>
#include <hyprland/src/output/Monitor.hpp>
#include <hyprland/src/render/Context.hpp>
#include <hyprland/src/render/Framebuffer.hpp>
#include <hyprland/src/render/OpenGL.hpp>
#include <hyprland/src/render/Renderer.hpp>
#include <hyprland/src/render/Shader.hpp>
#include <hyprland/src/render/pass/PassElement.hpp>
#include <hyprland/src/render/pass/ClearPassElement.hpp>

#include <algorithm>
#include <array>
#include <cmath>
#include <vector>
#include <numeric>

namespace Hyprdrive::Panorama {

namespace {

struct PanoramaCardFB {
    size_t workspaceIndex = 0;
    SP<Render::IFramebuffer> fb;
    SP<Render::ITexture> tex;
    Vector2D size{};
    Time::steady_tp lastUpdate{};
    bool dirty = true;
    bool halfRes = false;
};

constexpr const char* VERT = R"#(#version 300 es
uniform mat3 mvp;
in vec2 pos;
in vec2 texcoord;
out vec2 v_texcoord;
void main() {
    vec3 p = mvp * vec3(pos, 1.0);
    gl_Position = vec4(p.xy, 0.0, p.z);
    v_texcoord = texcoord;
}
)#";

constexpr const char* FRAG = R"#(#version 300 es
precision highp float;
in vec2 v_texcoord;
uniform sampler2D tex;
uniform float uAlpha;
uniform float uDepthFade;
uniform float uAngle;       // card angle from center (0 = front)
uniform float uCurve;       // curvature strength
uniform float uShrink;      // shrink factor for side cards
uniform float uZoomOut;     // camera pull-back
layout(location = 0) out vec4 fragColor;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }

void main() {
    // Base texture sample
    vec4 color = texture(tex, v_texcoord);
    
    // Apply alpha from overview state
    color.a *= uAlpha;
    
    // Depth fade based on angle from center
    float angleFade = 1.0 - uDepthFade * min(abs(uAngle) / 1.57, 1.0); // 1.57 = PI/2
    color.a *= angleFade;
    
    // Premultiplied alpha
    color.rgb *= color.a;
    
    fragColor = color;
}
)#";

SP<CShader> g_panoramaShader;
bool g_panoramaShaderFailed = false;
GLint g_locMVP = -1, g_locTex = -1, g_locAlpha = -1, g_locDepthFade = -1;
GLint g_locAngle = -1, g_locCurve = -1, g_locShrink = -1, g_locZoomOut = -1;

SP<CShader> getShader() {
    if (g_panoramaShader || g_panoramaShaderFailed)
        return g_panoramaShader;
    auto s = makeShared<CShader>();
    if (!s->createProgram(VERT, FRAG, true, true)) {
        g_panoramaShaderFailed = true;
        Log::logger->log(Log::ERR, "[hyprdrive] panorama shader failed to build; falling back to grid");
        return {};
    }
    g_locMVP = glGetUniformLocation(s->program(), "mvp");
    g_locTex = glGetUniformLocation(s->program(), "tex");
    g_locAlpha = glGetUniformLocation(s->program(), "uAlpha");
    g_locDepthFade = glGetUniformLocation(s->program(), "uDepthFade");
    g_locAngle = glGetUniformLocation(s->program(), "uAngle");
    g_locCurve = glGetUniformLocation(s->program(), "uCurve");
    g_locShrink = glGetUniformLocation(s->program(), "uShrink");
    g_locZoomOut = glGetUniformLocation(s->program(), "uZoomOut");
    g_panoramaShader = s;
    return g_panoramaShader;
}

struct CPanoramaPassElement : public IPassElement {
    CPanoramaPassElement(const Card& card, const PanoramaCardFB& cardFB, const ProjectionParams& params,
                         float currentAngle, float alpha)
        : m_card(card), m_cardFB(cardFB), m_params(params), m_currentAngle(currentAngle), m_alpha(alpha) {}

    std::vector<UP<IPassElement>> draw(Render::CRenderContext& ctx) override {
        const auto MONITOR = ctx.m_data.pMonitor.lock();
        const auto CUR = ctx.m_data.currentFB;
        const auto PROGRAM = getShader();
        if (!MONITOR || !CUR || !PROGRAM || !m_cardFB.tex || !m_cardFB.tex->ok())
            return {};

        const Vector2D RES = MONITOR->m_transformedSize;
        if (RES.x < 2 || RES.y < 2)
            return {};

        // Get card MVP
        auto mvp = cardMVP(m_card, m_params, m_currentAngle);

        glActiveTexture(GL_TEXTURE0);
        m_cardFB.tex->bind();
        m_cardFB.tex->setTexParameter(GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
        m_cardFB.tex->setTexParameter(GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
        m_cardFB.tex->setTexParameter(GL_TEXTURE_MAG_FILTER, GL_LINEAR);
        m_cardFB.tex->setTexParameter(GL_TEXTURE_MIN_FILTER, GL_LINEAR);

        const auto S = Render::GL::g_pHyprOpenGL->useShader(PROGRAM);
        glUniformMatrix3fv(g_locMVP, 1, GL_TRUE, mvp.getMatrix().data());
        glUniform1i(g_locTex, 0);
        glUniform1f(g_locAlpha, m_alpha);
        glUniform1f(g_locDepthFade, m_params.depthFade);
        glUniform1f(g_locAngle, m_card.angle);
        glUniform1f(g_locCurve, m_params.curve);
        glUniform1f(g_locShrink, m_params.shrink);
        glUniform1f(g_locZoomOut, m_params.zoomOut);

        // Draw full-screen quad (the card is positioned by MVP)
        glBindVertexArray(S->getUniformLocation(SHADER_SHADER_VAO));
        glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
        glBindVertexArray(0);
        m_cardFB.tex->unbind();

        Render::GL::g_pHyprOpenGL->blend(true);
        glBlendFunc(GL_ONE, GL_ONE_MINUS_SRC_ALPHA);

        return {};
    }

    ePassElementType type() override { return EK_CUSTOM; }
    bool needsLiveBlur(Render::CRenderContext&) override { return false; }
    bool needsPrecomputeBlur(Render::CRenderContext&) override { return false; }
    std::optional<CBox> boundingBox(Render::CRenderContext& ctx) override {
        const auto MONITOR = ctx.m_data.pMonitor.lock();
        if (!MONITOR) return std::nullopt;
        auto bounds = cardScreenBounds(m_card, m_params, m_currentAngle);
        if (!bounds.w || !bounds.h) return std::nullopt;
        return bounds.copy().scale(1.F / MONITOR->m_scale).round();
    }
    CRegion opaqueRegion(Render::CRenderContext&) override { return {}; }
    const char* passName() override { return "panorama-card"; }

private:
    Card m_card;
    PanoramaCardFB m_cardFB;
    ProjectionParams m_params;
    float m_currentAngle;
    float m_alpha;
};

std::vector<PanoramaCardFB> g_cardFBs;
PanoramaState g_state;
ProjectionParams g_params;
float g_currentAngle = 0.F;
bool g_dirty = true;

} // anonymous namespace

// Public API functions (outside anonymous namespace for external linkage)
void drawPanorama(Render::CRenderContext& ctx, const PanoramaState& state, const ProjectionParams& params, float currentAngle, float alpha, PHLMONITOR monitor,
                  const Time::steady_tp& now, const std::function<void(size_t, SP<Render::IFramebuffer>)>& renderCard);

void releaseGL();

void markDirty();

void ensureCardFBs(Render::CRenderContext& ctx, const PanoramaState& state, const ProjectionParams& params);

void renderCardToFB(size_t cardIdx, PHLMONITOR monitor, const Time::steady_tp& now, const PanoramaState& state, const ProjectionParams& params,
                    const std::function<void(size_t, SP<Render::IFramebuffer>)>& renderCard);

// Public API implementations
void drawPanorama(Render::CRenderContext& ctx, const PanoramaState& state, const ProjectionParams& params, float currentAngle, float alpha, PHLMONITOR monitor,
                  const Time::steady_tp& now, const std::function<void(size_t, SP<Render::IFramebuffer>)>& renderCard) {
    if (state.cards.empty()) return;

    if (g_dirty || g_params.monitorWidth != params.monitorWidth) {
        ensureCardFBs(ctx, state, params);
        g_params = params;
        g_dirty = false;
    }

    // Sort cards back-to-front by zDepth
    std::vector<size_t> order(state.cards.size());
    std::iota(order.begin(), order.end(), 0);
    std::sort(order.begin(), order.end(), [&](size_t a, size_t b) {
        return state.cards[a].zDepth > state.cards[b].zDepth;
    });

    // Render each card to its FB (front card and neighbors at full res)
    for (size_t idx : order) {
        if (idx < g_cardFBs.size() && state.cards[idx].live) {
            renderCardToFB(idx, monitor, now, state, params, renderCard);
        }
    }

    // Draw cards back-to-front
    for (size_t idx : order) {
        if (idx >= g_cardFBs.size()) continue;
        const auto& card = state.cards[idx];
        auto& fbo = g_cardFBs[idx];
        if (!fbo.tex || !fbo.tex->ok()) continue;

        ctx.m_pass.add(makeUnique<CPanoramaPassElement>(card, fbo, params, currentAngle, alpha));
    }
}

void releaseGL() {
    for (auto& fbo : g_cardFBs) {
        if (fbo.fb) fbo.fb->release();
        fbo.fb.reset();
        fbo.tex.reset();
    }
    g_cardFBs.clear();
    if (Render::GL::g_pHyprOpenGL && g_panoramaShader) {
        Render::GL::g_pHyprOpenGL->makeEGLCurrent();
        g_panoramaShader.reset();
        g_panoramaShaderFailed = false;
    }
}

void markDirty() {
    g_dirty = true;
}

void ensureCardFBs(Render::CRenderContext& ctx, const PanoramaState& state, const ProjectionParams& params) {
    g_cardFBs.clear();
    g_cardFBs.reserve(state.cards.size());

    for (const auto& card : state.cards) {
        PanoramaCardFB fbo;
        fbo.workspaceIndex = card.workspaceIndex;
        fbo.halfRes = !card.live;

        // Live cards render the full desktop into a monitor-sized FB (the
        // overview's own passes draw in monitor coordinates); non-live cards
        // get a half-size dim placeholder, cleared once here so the ring
        // never samples uninitialized memory.
        const auto CARDW = (int)(params.monitorWidth * (card.live ? 1.F : 0.5F));
        const auto CARDH = (int)(params.monitorHeight * (card.live ? 1.F : 0.5F));
        fbo.size = {sc<float>(CARDW), sc<float>(CARDH)};

        fbo.fb = g_pHyprRenderer->createFB("hyprdrive-panorama-card");
        if (!fbo.fb || !fbo.fb->alloc(CARDW, CARDH)) {
            Log::logger->log(Log::WARN, "[hyprdrive] failed to allocate panorama card FB");
            continue;
        }
        fbo.tex = fbo.fb->getTexture();
        if (!card.live) {
            const auto GUARD = g_pHyprRenderer->bindTempFB(ctx, fbo.fb);
            g_pHyprRenderer->draw(ctx, CClearPassElement::SClearData{CHyprColor{0.F, 0.F, 0.F, 0.85F}}, {});
        }
        fbo.dirty = true;
        g_cardFBs.push_back(std::move(fbo));
    }
}

void renderCardToFB(size_t cardIdx, PHLMONITOR monitor, const Time::steady_tp& now, const PanoramaState& state, const ProjectionParams& params,
                    const std::function<void(size_t, SP<Render::IFramebuffer>)>& renderCard) {
    if (cardIdx >= g_cardFBs.size()) return;
    auto& fbo = g_cardFBs[cardIdx];
    if (!fbo.fb || !fbo.fb->isAllocated()) return;

    const auto& card = state.cards[cardIdx];
    // Paint this workspace live into its card FB via the overview's callback
    // (bindTempFB + its background/live passes; see Overview.cpp).
    if (renderCard)
        renderCard(card.workspaceIndex, fbo.fb);
    fbo.dirty = false;
    fbo.lastUpdate = now;
}

} // namespace Hyprdrive::Panorama