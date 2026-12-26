// Colorized blaze cursor trail — fork of https://github.com/kovidgoyal/kitty/blob/master/kitty/shaders/custom/cursor-trail-blaze.slang

import kitty_custom_shader_types;

// Trail lifetime in seconds.
static const float DURATION = 0.5;

// Corner radius of the trail in pixels.
static const float TRAIL_RADIUS = 0.0;

// pow(1 - x, 10) via repeated squaring — branchless ease-out.
static float
ease_out10(float x) {
    float y = 1.0 - x;
    float y2 = y * y;
    float y4 = y2 * y2;
    return y4 * y4 * y2;
}

// Smooth blend curve for the progress value.
static float
blend_smooth(float t) {
    float s = t * t;
    return s / (2.0 * (s - t) + 1.0);
}

// SDF of an axis-aligned box.  p = query point, center = box centre, hext = half-extents.
static float
sdBox(float2 p, float2 center, float2 hext) {
    float2 d = abs(p - center) - hext;
    return length(max(d, float2(0.0))) + min(max(d.x, d.y), 0.0);
}

// Single edge contribution for the quadrilateral SDF (signed winding accumulation).
static float
seg(float2 p, float2 a, float2 b, inout float s, float d) {
    float2 e = b - a;
    float2 w = p - a;
    float2 proj = a + e * clamp(dot(w, e) / dot(e, e), 0.0, 1.0);
    d = min(d, dot(p - proj, p - proj));

    float c0 = step(0.0, p.y - a.y);
    float c1 = 1.0 - step(0.0, p.y - b.y);
    float c2 = 1.0 - step(0.0, e.x * w.y - e.y * w.x);
    float allCond = c0 * c1 * c2;
    float noneCond = (1.0 - c0) * (1.0 - c1) * (1.0 - c2);
    s *= lerp(1.0, -1.0, step(0.5, allCond + noneCond));
    return d;
}

// SDF of an arbitrary quadrilateral (uses winding number via four edge contributions).
static float
sdQuad(float2 p, float2 v0, float2 v1, float2 v2, float2 v3) {
    float s = 1.0;
    float d = dot(p - v0, p - v0);
    d = seg(p, v0, v3, s, d);
    d = seg(p, v1, v0, s, d);
    d = seg(p, v2, v1, s, d);
    d = seg(p, v3, v2, s, d);
    return s * sqrt(d);
}

static float2
insetPoint(float2 o, float2 dir, float2 nrm, float r) {
    float a = dot(o, dir);
    float b = dot(o, nrm);
    a -= sign(a) * r;
    b -= sign(b) * r;
    return dir * a + nrm * b;
}

// Returns 0 for diagonal movement (up-left / down-right), 1 otherwise.
// Selects which corner of the parallelogram aligns with the movement direction.
static float
movementVertexFactor(float2 a, float2 b) {
    float c1 = step(b.x, a.x) * step(a.y, b.y);
    float c2 = step(a.x, b.x) * step(b.y, a.y);
    return 1.0 - max(c1, c2);
}

public float4
fragment_main(float4 color, KittyTextures t, KittyCustomShaderData d) {
    if (d.cursor_trail_color.a <= 0.0) return color;

    if (d.cursor_trail_age < 0.0) return color;
    float age = clamp(d.cursor_trail_age / DURATION, 0.0, 1.0);
    if (age >= 1.0) return color;

    float easedProgress = ease_out10(blend_smooth(age));
    if (easedProgress <= 0.0) return color;

    float4 TRAIL_COLOR = float4(d.cursor_trail_color.rgb, 1.0);
	float4 TRAIL_COLOR_ACCENT = float4(lerp(TRAIL_COLOR.rgb, float3(1.0, 1.0, 1.0), 0.15), 1.0);

    // Work in pixel space for correct aspect-ratio distance measurements.
    float2 pixelDims = float2(d.viewport_size_pixels) * t.viewport.zw;
    float2 px = t.pos * pixelDims;

    // Current cursor rect in pixel space (edge: .x=left .y=right .z=top .w=bottom, y-up).
    float curLeft = d.cursor_trail_edge.x * pixelDims.x;
    float curRight = d.cursor_trail_edge.y * pixelDims.x;
    float curTop = d.cursor_trail_edge.z * pixelDims.y;
    float curBottom = d.cursor_trail_edge.w * pixelDims.y;
    float curWidth = curRight - curLeft;
    float curHeight = curTop - curBottom;
    float2 curCenter = float2((curLeft + curRight) * 0.5, (curTop + curBottom) * 0.5);

    float prevLeft = d.cursor_trail_prev_edge.x * pixelDims.x;
    float prevTop = d.cursor_trail_prev_edge.z * pixelDims.y;
    float prevBottom = d.cursor_trail_prev_edge.w * pixelDims.y;
    float2 prevCenter = float2(
        (d.cursor_trail_prev_edge.x + d.cursor_trail_prev_edge.y) * 0.5 * pixelDims.x,
        (d.cursor_trail_prev_edge.z + d.cursor_trail_prev_edge.w) * 0.5 * pixelDims.y);

    float lineLength = length(curCenter - prevCenter);
    // Alpha fades to 0 at the previous-cursor end, reaching full effect at the current cursor.
    float alphaModifier = min(length(px - curCenter) / (lineLength * easedProgress), 1.0);

    // Build parallelogram vertices in pixel space.
    float vf = movementVertexFactor(curCenter, prevCenter);
    float ivf = 1.0 - vf;
    float2 v0 = float2(lerp(curLeft, curRight, vf), curBottom);
    float2 v1 = float2(lerp(curLeft, curRight, ivf), curTop);
    float2 v2 = float2(prevLeft + curWidth * ivf, prevTop);
    float2 v3 = float2(prevLeft + curWidth * vf, prevBottom);

    // Shrink the quad toward its centre so the nearest edge moves in by r,
    // then "- r" grows it back with rounded corners.
	float2 dir = (prevCenter - curCenter) / max(lineLength, 1e-3);
    float2 nrm = float2(-dir.y, dir.x);
    float2 cen = (v0 + v1 + v2 + v3) * 0.25;
    float2 o0 = v0 - cen;
    float2 o1 = v1 - cen;
    float2 o2 = v2 - cen;
    float2 o3 = v3 - cen;

    float amax = max(max(abs(dot(o0, dir)), abs(dot(o1, dir))),
                     max(abs(dot(o2, dir)), abs(dot(o3, dir))));
    float bmax = max(max(abs(dot(o0, nrm)), abs(dot(o1, nrm))),
                     max(abs(dot(o2, nrm)), abs(dot(o3, nrm))));
    float r = min(TRAIL_RADIUS, min(amax, bmax) * 0.9);

    float2 q0 = cen + insetPoint(o0, dir, nrm, r);
    float2 q1 = cen + insetPoint(o1, dir, nrm, r);
    float2 q2 = cen + insetPoint(o2, dir, nrm, r);
    float2 q3 = cen + insetPoint(o3, dir, nrm, r);

    float sdfCursor = sdBox(px, curCenter, float2(curWidth, curHeight) * 0.5);
    float sdfTrail = sdQuad(px, q0, q1, q2, q3) - r;

    // ~2-pixel anti-aliasing range in pixel space.
    float aaRange = 2.0;
    float4 newColor = color;
    // Inner border accent (red-orange inside the trail edges).
    newColor = lerp(newColor, TRAIL_COLOR_ACCENT, 1.0 - smoothstep(sdfTrail, -aaRange, aaRange * 0.05));
    // Main amber fill.
    newColor = lerp(newColor, TRAIL_COLOR, 1.0 - smoothstep(0.0, aaRange, sdfTrail));
    // Fade: effect is weakest toward the previous cursor end.
    newColor = lerp(color, newColor, 1.0 - alphaModifier);
    // Restore original pixels inside the cursor rectangle.
    float4 ans = lerp(newColor, color, step(sdfCursor, 0.0));
    // Floating windows over the active window hide its cursor and so its trail too
    // if (any(ans != color) && t.windows.covers_active_window(t.pos)) return color;
    return ans;
}