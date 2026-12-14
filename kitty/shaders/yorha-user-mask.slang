#language slang 2026
// SPDX-License-Identifier: MIT
import kitty_custom_shader_types;

// Measure each user-message block row so the YoRHa shimmer can round the block's corners.
// The supplied pi nier theme renders user messages on sRGB #3f2e1c; keep USER_RGB in sync
// with yorha-input.slang when that token changes.
// Output channels: r = left edge, g = right edge (pane-relative fractions), b = 1 for a
// user-message row, a = 0. Non-user rows are all zero.
static const bool DETECT_USER_MESSAGES = true;
static const float3 USER_RGB = float3(63.0, 46.0, 28.0) / 255.0;
static const int ROW_SAMPLES = 21;
static const float COLOR_TOLERANCE = 0.0007;
static const float EDGE_STEP = 4.0;
static const float EDGE_GAP = 80.0;
static const int MAX_EDGE_STEPS = 2048;

float3 linear_rgb(float3 rgb) {
    return pow((rgb + 0.055) / 1.055, float3(2.4));
}

bool user_color(float3 color) {
    return all(abs(color - linear_rgb(USER_RGB)) < float3(COLOR_TOLERANCE));
}

// A block row has the user-message background across its width; text glyphs only interrupt
// it briefly, so a couple of matching samples are enough to recognize the row.
bool row_matches(float y, KittyTextures t, float4 pane, out float anchor) {
    int matches = 0;
    anchor = 0.5;
    for (int i = 1; i <= ROW_SAMPLES; i++) {
        float fraction = float(i) / float(ROW_SAMPLES + 1);
        float3 sample_color = t.backbuffer.Sample(float2(pane.x + pane.z * fraction, y)).rgb;
        if (user_color(sample_color)) {
            matches += 1;
            anchor = fraction;
        }
    }
    return matches >= 2;
}

// Walk outward from a matching anchor, bridging brief text glyph gaps, then refine to a pixel.
float find_edge(float y, float start_x, float direction, KittyTextures t, float4 pane, float width_pixels) {
    float limit = direction > 0.0 ? pane.x + pane.z : pane.x;
    float coarse_step = EDGE_STEP / width_pixels;
    float last_match = start_x;
    float gap = 0.0;
    for (int i = 1; i <= MAX_EDGE_STEPS; i++) {
        float x = start_x + direction * coarse_step * float(i);
        if (direction > 0.0 ? x > limit : x < limit) break;
        if (user_color(t.backbuffer.Sample(float2(x, y)).rgb)) {
            last_match = x;
            gap = 0.0;
        } else {
            gap += EDGE_STEP;
            if (gap > EDGE_GAP) break;
        }
    }
    float fine_step = 1.0 / width_pixels;
    float refined = last_match;
    for (int i = 1; i <= int(EDGE_GAP); i++) {
        float x = last_match + direction * fine_step * float(i);
        if (direction > 0.0 ? x > limit : x < limit) break;
        if (user_color(t.backbuffer.Sample(float2(x, y)).rgb)) refined = x;
    }
    return refined;
}

public float4 fragment_main(float4 color, KittyTextures t, KittyCustomShaderData d) {
    float4 pane = d.active_window_geometry;
    float y = t.pos.y;
    if (!DETECT_USER_MESSAGES || pane.z <= 0 || pane.w <= 0 || y <= pane.y || y >= pane.y + pane.w)
        return float4(0, 0, 0, 1);
    float anchor;
    if (!row_matches(y, t, pane, anchor)) return float4(0, 0, 0, 1);
    float ax = pane.x + pane.z * anchor;
    if (!user_color(t.backbuffer.Sample(float2(ax, y)).rgb)) return float4(0, 0, 0, 1);
    float width_pixels = float(d.viewport_size_pixels.x);
    float left = find_edge(y, ax, -1.0, t, pane, width_pixels);
    float right = find_edge(y, ax, 1.0, t, pane, width_pixels);
    // Keep alpha at 1 because pipeline outputs are premultiplied by alpha.
    return float4((left - pane.x) / pane.z, (right - pane.x) / pane.z, 1.0, 1.0);
}
