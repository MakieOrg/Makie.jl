precision highp float;
precision highp int;

in vec2 frag_uv;
in vec4 frag_color;

in vec3 o_normal;
in vec3 o_camdir;
in float o_clip_distance[8];
flat in uint frag_instance_id;
flat in int o_triangle_index;

uniform int uniform_num_clip_planes;
uniform vec3 light_color;
uniform vec3 ambient;
uniform vec3 light_direction;

// set by the JS side per scene, not part of the uniform dict
uniform mat4 projection;
uniform mat4 view;
uniform vec2 resolution;
uniform mat3 device_to_figure_px;

// gl_FragCoord without the frame transforms of the scene
vec2 figure_px() {
    return (device_to_figure_px * vec3(gl_FragCoord.xy, 1.0)).xy;
}

// Smoothes out edge around 0 light intensity, see GLMakie
float smooth_zero_max(float x) {
    const float c = 0.00390625, xswap = 0.6406707120152759, yswap = 0.20508383900190955;
    const float shift = 1.0 + xswap - yswap;
    float pow8 = x + shift;
    pow8 = pow8 * pow8; pow8 = pow8 * pow8; pow8 = pow8 * pow8;
    return x < yswap ? c * pow8 : x;
}

vec3 blinnphong(vec3 N, vec3 V, vec3 L, vec3 color){
    float backlight = get_backlight();
    float diff_coeff = smooth_zero_max(dot(L, -N)) +
        backlight * smooth_zero_max(dot(L, N));

    // specular coefficient
    vec3 H = normalize(L + V);

    float spec_coeff = pow(max(dot(H, -N), 0.0), get_shininess()) +
        backlight * pow(max(dot(H, N), 0.0), get_shininess());
    if (diff_coeff <= 0.0)
        spec_coeff = 0.0;

    // final lighting model
    return light_color * vec3(
        get_diffuse() * diff_coeff * color +
        get_specular() * spec_coeff
    );
}

vec4 get_color(vec3 color, vec2 uv, bool colorrange, bool colormap){
    return vec4(color, 1.0);
}

vec4 get_color(vec4 color, vec2 uv, bool colorrange, bool colormap){
    return color;
}

vec4 get_color(bool color, vec2 uv, bool colorrange, bool colormap){
    return frag_color;  // color not in uniform
}

vec2 apply_uv_transform(mat3 transform, vec2 uv){ return (transform * vec3(uv, 1)).xy; }
vec2 apply_uv_transform(sampler2D transforms, vec2 uv){
    // can't have matrices in a texture so we have 3x vec2 instead
    mat3 transform;
    transform[0] = vec3(texelFetch(transforms, ivec2(3 * int(frag_instance_id) + 0, 0), 0).xy, 0);
    transform[1] = vec3(texelFetch(transforms, ivec2(3 * int(frag_instance_id) + 1, 0), 0).xy, 0);
    transform[2] = vec3(texelFetch(transforms, ivec2(3 * int(frag_instance_id) + 2, 0), 0).xy, 0);
    return (transform * vec3(uv, 1)).xy;
}

vec4 get_color(sampler2D color, vec2 uv, bool colorrange, bool colormap){
    if (get_pattern()) {
        vec2 pos = apply_uv_transform(wgl_uv_transform, figure_px());
        // vec2 pos = vec2(gl_FragCoord.xy) / vec2(textureSize(color, 0));
        return texture(color, pos);
    } else {
        return texture(color, uv);
    }
}

vec4 get_color_from_cmap(float value, sampler2D color_map, vec2 colorrange) {
    float cmin = colorrange.x;
    float cmax = colorrange.y;
    if (value <= cmax && value >= cmin) {
        // in value range, continue!
    } else if (value < cmin) {
        return get_lowclip_color();
    } else if (value > cmax) {
        return get_highclip_color();
    } else {
        // isnan is broken (of course) -.-
        // so if outside value range and not smaller/bigger min/max we assume NaN
        return get_nan_color();
    }
    float i01 = clamp((value - cmin) / (cmax - cmin), 0.0, 1.0);
    // 1/0 corresponds to the corner of the colormap, so to properly interpolate
    // between the colors, we need to scale it, so that the ends are at 1 - (stepsize/2) and 0+(stepsize/2).
    float stepsize = 1.0 / float(textureSize(color_map, 0));
    i01 = (1.0 - stepsize) * i01 + 0.5 * stepsize;
    return texture(color_map, vec2(i01, 0.0));
}

vec4 get_color(bool color, vec2 uv, vec2 colorrange, sampler2D colormap){
    if (get_interpolate_in_fragment_shader()) {
        return get_color_from_cmap(frag_color.x, colormap, colorrange);
    } else {
        return frag_color;
    }
}
vec4 get_color(float value, vec2 uv, vec2 colorrange, sampler2D colormap) {
    return get_color_from_cmap(value, colormap, colorrange);
}
vec4 get_color(sampler2D values, vec2 uv, vec2 colorrange, sampler2D colormap){
    float value = texture(values, uv).x;
    return get_color_from_cmap(value, colormap, colorrange);
}

vec4 get_color(sampler2D color, vec2 uv, bool colorrange, sampler2D colormap){
    return texture(color, uv);
}

// Edge stroking is only compiled into stroked (de-indexed) mesh programs. Behind a
// runtime strokewidth check the code still costs, e.g. most of the frame time of a
// full-screen mesh on software rasterizers.
#ifdef MESH_STROKE
// Edge stroking, ported from GLMakie's mesh_stroke.frag. stroke_data holds 9 texels per
// triangle: 3x corner positions with the width multiplier of the edge from that corner
// to the next, then per corner 2x wing edge endpoints with their width multipliers
// (0 = unused slot). Wings let stroke bands continue across triangulation edges.

vec4 fetch_stroke_texel(int idx) {
    int width = textureSize(stroke_data, 0).x;
    return texelFetch(stroke_data, ivec2(idx % width, idx / width), 0);
}

// screen position in logical pixels, NDC depth (including depth_shift, like
// gl_FragCoord.z) in z
vec3 stroke_screen_space(vec3 position) {
    vec4 clip = projection * view * model_f32c * vec4(position, 1);
    vec3 ndc = clip.xyz / clip.w;
    return vec3((0.5 * ndc.xy + 0.5) * resolution, ndc.z + get_depth_shift());
}

float stroke_distance_to_segment(vec2 p, vec2 a, vec2 b) {
    vec2 ab = b - a;
    float len2 = dot(ab, ab);
    if (len2 < 1e-20)
        return length(p - a);
    float t = clamp(dot(p - a, ab) / len2, 0.0, 1.0);
    return length(p - a - t * ab);
}

float stroke_edge_factor(vec2 frag_px, vec2 a, vec2 b, float width_multiplier) {
    if (width_multiplier <= 0.0)
        return 1.0;
    float aa_radius = 0.7;
    float width = width_multiplier * get_strokewidth();
    return smoothstep(-aa_radius, aa_radius, stroke_distance_to_segment(frag_px, a, b) - width);
}

// A wing band may only paint fragments whose surface plane the wing edge actually
// touches. A wing that merely projects nearby in screen space (the surface folding
// back on itself, the far side of a curved shape) lies at a different depth than the
// fragment's plane extrapolated to the same screen position, so it is rejected here.
float stroke_wing_factor(vec2 frag_px, vec3 a, vec3 b, float width_multiplier, float frag_z, vec2 z_gradient) {
    if (width_multiplier <= 0.0)
        return 1.0;

    vec2 ab = b.xy - a.xy;
    float len2 = dot(ab, ab);
    float t = len2 < 1e-20 ? 0.0 : clamp(dot(frag_px - a.xy, ab) / len2, 0.0, 1.0);
    vec2 closest = a.xy + t * ab;
    float dist = length(frag_px - closest);

    float wing_z = mix(a.z, b.z, t);
    float plane_z = frag_z + dot(z_gradient, closest - frag_px);
    float z_tolerance = (abs(z_gradient.x) + abs(z_gradient.y)) * (dist + 1.0) + 1e-4;
    if (abs(wing_z - plane_z) > z_tolerance)
        return 1.0;

    float aa_radius = 0.7;
    float width = width_multiplier * get_strokewidth();
    return smoothstep(-aa_radius, aa_radius, dist - width);
}

vec4 apply_stroke(vec4 color) {
    if (get_strokewidth() <= 0.0)
        return color;

    int base = 9 * o_triangle_index;
    vec4 c0 = fetch_stroke_texel(base + 0);
    vec4 c1 = fetch_stroke_texel(base + 1);
    vec4 c2 = fetch_stroke_texel(base + 2);
    vec3 corners[3] = vec3[3](
        stroke_screen_space(c0.xyz),
        stroke_screen_space(c1.xyz),
        stroke_screen_space(c2.xyz)
    );
    vec2 frag_px = figure_px() / px_per_unit - get_viewport_origin();
    // gl_FragCoord.z interpolates the plane's NDC depth linearly in screen space,
    // matching the wing endpoint depths from stroke_screen_space. The gradient is
    // per physical pixel, so scale it to the logical pixels used for distances.
    float frag_z = 2.0 * gl_FragCoord.z - 1.0;
    vec2 z_gradient = px_per_unit * vec2(dFdx(frag_z), dFdy(frag_z));

    float face_factor = 1.0;
    face_factor = min(face_factor, stroke_edge_factor(frag_px, corners[0].xy, corners[1].xy, c0.w));
    face_factor = min(face_factor, stroke_edge_factor(frag_px, corners[1].xy, corners[2].xy, c1.w));
    face_factor = min(face_factor, stroke_edge_factor(frag_px, corners[2].xy, corners[0].xy, c2.w));

    for (int i = 0; i < 3; i++) {
        for (int k = 0; k < 2; k++) {
            vec4 wing = fetch_stroke_texel(base + 3 + 2 * i + k);
            if (wing.w > 0.0) {
                vec3 endpoint = stroke_screen_space(wing.xyz);
                face_factor = min(face_factor, stroke_wing_factor(frag_px, corners[i], endpoint, wing.w, frag_z, z_gradient));
            }
        }
    }

    return mix(get_strokecolor(), color, face_factor);
}
#else
vec4 apply_stroke(vec4 color) { return color; }
#endif

vec2 encode_uint_to_float(uint value) {
    float lower = float(value & 0xFFFFu) / 65535.0;
    float upper = float(value >> 16u) / 65535.0;
    return vec2(lower, upper);
}

vec4 pack_int(uint id, uint index) {
    vec4 unpack;
    unpack.rg = encode_uint_to_float(id);
    unpack.ba = encode_uint_to_float(index);
    return unpack;
}

// for picking indices in image, heatmap, surface
uint picking_index_from_uv(sampler2D img, vec2 uv) {
    ivec2 size = textureSize(img, 0);
    ivec2 jl_idx = clamp(ivec2(uv * vec2(size)), ivec2(0), size-1);
    uint idx = uint(jl_idx.x + jl_idx.y * size.x);
    return idx;
}

// These should not get hit
uint picking_index_from_uv(float img, vec2 uv) { return frag_instance_id; }
uint picking_index_from_uv(bool img, vec2 uv) {
    return frag_instance_id;
}
uint picking_index_from_uv(vec3 img, vec2 uv) { return frag_instance_id; }
uint picking_index_from_uv(vec4 img, vec2 uv) { return frag_instance_id; }

void main()
{
    for (int i = 0; i < uniform_num_clip_planes; i++) {
        if (o_clip_distance[i] < 0.0) {
            discard;
        }
    }

    vec4 real_color = get_color(uniform_color, frag_uv, get_uniform_colorrange(), uniform_colormap);
    vec3 shaded_color = real_color.rgb;

    if(get_shading()){
        vec3 L = light_direction;
        vec3 N = normalize(o_normal);
        vec3 light = blinnphong(N, normalize(o_camdir), L, real_color.rgb);
        shaded_color = ambient * real_color.rgb + light;
    }

    if (picking && (real_color.a > 0.1)) {
        if (PICKING_INDEX_FROM_UV) {
            fragment_color = pack_int(object_id, picking_index_from_uv(uniform_color, frag_uv));
        } else {
            fragment_color = pack_int(object_id, frag_instance_id);
        }
        return;
    }

    vec4 out_color = apply_stroke(vec4(shaded_color, real_color.a));

    if (out_color.a <= 0.0){
        discard;
    }
    fragment_color = out_color;
}
