#language slang 2026
// SPDX-License-Identifier: MIT
import kitty_custom_shader_types;

// Detect input panels drawn between two long horizontal rules near the bottom of the pane.
// Claude-style panels rule their input in neutral gray; themed TUIs such as pi draw the same
// rule pair in their own border color, so a tinted pair whose rules share one color counts too.
// A panel can be narrower than the pane when the application docks a sidebar beside it, so each
// rule row is sampled across the pane and the rule's horizontal extent is stored in the mask's
// blue and alpha channels for the main shader.
static const bool DETECT_RULED_PANELS = true;
static const bool DETECT_TINTED_RULES = true;
static const int SEARCH_PIXELS = 192;
static const float BOTTOM_PIXELS = 320.0;
static const int RULE_SAMPLES = 7;
static const float COLOR_TOLERANCE = 0.005;

// The colorless, mid-tone rules of a Claude-style panel.
bool neutral_rule(float3 color) {
    return color.r > 0.06 && color.r < 0.65 && abs(color.r - color.g) < 0.005 && abs(color.g - color.b) < 0.005;
}

// A rule drawn in a themed border color: still dimmer than text, but tinted rather than gray.
bool tinted_rule(float3 color) {
    return all(color > float3(0.02)) && all(color < float3(0.8));
}

// The window background itself never rules a panel, whatever its brightness.
bool background_row(float3 color, float3 background) {
    return all(abs(color - background) < float3(0.002));
}

bool matches_color(float x, float y, float3 color, KittyTextures t) {
    return all(abs(t.backbuffer.Sample(float2(x, y)).rgb - color) < float3(COLOR_TOLERANCE));
}

// Measure a rule's horizontal span as pane-relative fractions from a matching anchor column.
float2 rule_extent(float y, float anchor, float3 rule_color, KittyTextures t, float4 pane) {
    float ax = pane.x + pane.z * anchor;
    if (!matches_color(ax, y, rule_color, t)) return float2(anchor, anchor);
    float left_lo = pane.x;
    float left_hi = ax;
    for (int i = 0; i < 12; i++) {
        float middle = 0.5 * (left_lo + left_hi);
        if (matches_color(middle, y, rule_color, t)) left_hi = middle; else left_lo = middle;
    }
    float right_lo = ax;
    float right_hi = pane.x + pane.z;
    for (int i = 0; i < 12; i++) {
        float middle = 0.5 * (right_lo + right_hi);
        if (matches_color(middle, y, rule_color, t)) right_lo = middle; else right_hi = middle;
    }
    return float2((left_hi - pane.x) / pane.z, (right_lo - pane.x) / pane.z);
}

// A rule spans a contiguous part of the panel width, so its row repeats one flat color across
// enough sampled columns. Returns the run's color and one matching anchor fraction.
bool uniform_row(float y, KittyTextures t, float4 pane, float3 background, out float3 color, out float anchor) {
    color = float3(0.0);
    anchor = 0.5;
    int run_length = 0;
    int best_length = 0;
    float3 run_color = float3(0.0);
    float3 best_color = float3(0.0);
    float best_anchor = 0.5;
    for (int i = 1; i <= RULE_SAMPLES; i++) {
        float fraction = float(i) / float(RULE_SAMPLES + 1);
        float3 sample_color = t.backbuffer.Sample(float2(pane.x + pane.z * fraction, y)).rgb;
        if (background_row(sample_color, background)) {
            run_length = 0;
            continue;
        }
        if (run_length > 0 && all(abs(sample_color - run_color) < float3(COLOR_TOLERANCE))) {
            run_length += 1;
        } else {
            run_length = 1;
            run_color = sample_color;
        }
        if (run_length > best_length) {
            best_length = run_length;
            best_color = run_color;
            best_anchor = fraction;
        }
    }
    if (best_length < 3) return false;
    color = best_color;
    anchor = best_anchor;
    return true;
}

// Pixels from this row to the nearest matching rule above (direction 1) or below (direction -1).
int nearest_rule(float y, float height, KittyTextures t, float4 pane, float3 background, float direction, bool tinted, out float3 color, out float2 extent) {
    color = float3(0.0);
    extent = float2(0.0);
    for (int offset = 1; offset <= SEARCH_PIXELS; offset++) {
        float rule_y = y + direction * float(offset) / height;
        float3 found;
        float anchor;
        if (!uniform_row(rule_y, t, pane, background, found, anchor)) continue;
        if (!(tinted ? tinted_rule(found) : neutral_rule(found))) continue;
        color = found;
        extent = rule_extent(rule_y, anchor, found, t, pane);
        return offset;
    }
    return 0;
}

public float4 fragment_main(float4 color, KittyTextures t, KittyCustomShaderData d) {
    float4 pane = d.active_window_geometry;
    float y = t.pos.y;
    float height = float(d.viewport_size_pixels.y);
    if (!DETECT_RULED_PANELS || pane.z <= 0 || pane.w <= 0 || y <= pane.y || y >= pane.y + pane.w
        || (y - pane.y) * height > BOTTOM_PIXELS) return float4(0, 0, 0, 1);

    float3 background = d.active_window_background.rgb;
    float3 self = float3(0.0);
    float self_anchor;
    bool self_is_rule = uniform_row(y, t, pane, background, self, self_anchor)
        && (neutral_rule(self) || (DETECT_TINTED_RULES && tinted_rule(self)));
    if (self_is_rule) return float4(0, 0, 0, 1);

    float3 above_color = float3(0.0);
    float3 below_color = float3(0.0);
    float2 above_extent = float2(0.0);
    float2 below_extent = float2(0.0);
    int above = nearest_rule(y, height, t, pane, background, 1.0, false, above_color, above_extent);
    int below = nearest_rule(y, height, t, pane, background, -1.0, false, below_color, below_extent);
    bool panel = above > 0 && below > 0 && above + below >= 12 && above + below <= SEARCH_PIXELS;

    // A themed panel rules its top and bottom with one color, so unmatched rules nearby do not pair.
    if (!panel && DETECT_TINTED_RULES) {
        above = nearest_rule(y, height, t, pane, background, 1.0, true, above_color, above_extent);
        below = nearest_rule(y, height, t, pane, background, -1.0, true, below_color, below_extent);
        panel = above > 0 && below > 0 && all(abs(above_color - below_color) < float3(0.02))
            && above + below >= 12 && above + below <= SEARCH_PIXELS;
    }
    if (!panel) return float4(0, 0, 0, 1);
    // Rules interrupted by title or status text can report a shorter span, so the panel takes
    // the union of both rules' spans.
    float start = min(above_extent.x, below_extent.x);
    float end = max(above_extent.y, below_extent.y);
    bool edge = min(above, below) <= 2;
    return float4(1.0, edge ? 1.0 : 0.0, start, end);
}
