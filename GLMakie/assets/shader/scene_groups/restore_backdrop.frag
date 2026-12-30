{{GLSL_VERSION}}

#define PI 3.141592653589793
#define CLIP_NONE 0
#define CLIP_RECT 1
#define CLIP_MASK 3

uniform sampler2D backdrop_color;
uniform usampler2D backdrop_objectid;
uniform sampler2DMS clip_mask;
uniform float alpha;
uniform bool restore_objectid;

// clip_frame maps gl_FragCoord to viewport-relative pixels of the clipped scene
// clip_shape: rect -> (center, half widths), annular sector -> (center, rmin, rmax)
// clip_params: (sector center angle, sector half angle, device px per local px, unused)
uniform int clip_kind;
uniform mat3 clip_frame;
uniform vec4 clip_shape;
uniform vec4 clip_params;

layout(location=0) out vec4 fragment_color;
layout(location=1) out uvec2 fragment_groupid;

float rect_sdf(vec2 p) {
    vec2 d = abs(p - clip_shape.xy) - clip_shape.zw;
    return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0);
}

float annular_sector_sdf(vec2 p) {
    vec2 q = p - clip_shape.xy;
    float r = length(q);
    float d = max(clip_shape.z - r, r - clip_shape.w);
    float half_angle = clip_params.y;
    if (half_angle < PI) {
        float a = clip_params.x - 0.5 * PI;
        float ca = cos(a), sa = sin(a);
        q = vec2(ca * q.x + sa * q.y, -sa * q.x + ca * q.y);
        q.x = abs(q.x);
        vec2 c = vec2(sin(half_angle), cos(half_angle));
        float m = length(q - c * clamp(dot(q, c), 0.0, clip_shape.w));
        d = max(d, m * sign(c.y * q.x - c.x * q.y));
    }
    return d;
}

float mask_coverage() {
    float sum = 0.0;
    for (int i = 0; i < {{MASK_SAMPLES}}; i++)
        sum += texelFetch(clip_mask, ivec2(gl_FragCoord.xy), i).r;
    return sum / {{MASK_SAMPLES}};
}

float clip_coverage() {
    if (clip_kind == CLIP_NONE) return 1.0;
    if (clip_kind == CLIP_MASK) return mask_coverage();
    vec2 p = (clip_frame * vec3(gl_FragCoord.xy, 1.0)).xy;
    float d = clip_kind == CLIP_RECT ? rect_sdf(p) : annular_sector_sdf(p);
    return clamp(0.5 - d * clip_params.z, 0.0, 1.0);
}

void main() {
    ivec2 px = ivec2(gl_FragCoord.xy);
    float coverage = clip_coverage();
    float backdrop_weight = 1.0 - alpha * coverage;
    if (restore_objectid ? coverage >= 0.5 : backdrop_weight <= 0.0)
        discard;
    fragment_color = vec4(texelFetch(backdrop_color, px, 0).rgb, backdrop_weight);
    fragment_groupid = texelFetch(backdrop_objectid, px, 0).xy;
}
