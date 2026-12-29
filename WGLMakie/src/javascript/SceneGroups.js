import * as THREE from "https://cdn.esm.sh/v66/three@0.173/es2021/three.js";

// `scene.frame_transform`, `scene.clip` and `scene.alpha` apply to a scene and all its
// descendants. This mirrors Makie/src/scene_frames.jl and GLMakie/src/scene_groups.jl.

const IDENTITY = new THREE.Matrix3();
const ROOT_PLACEMENT = { frame: IDENTITY, clip: null };
const FULL_CIRCLE_HALF_ANGLE = Math.PI + 1;

const CLIP_KINDS = { none: 0, rect: 1, sector: 2, mask: 3 };

function matrix3(...columns) {
    return new THREE.Matrix3().fromArray(columns);
}
const translation = (x, y) => matrix3(1, 0, 0, 0, 1, 0, x, y, 1);
const scaling = (x, y) => matrix3(x, 0, 0, 0, y, 0, 0, 0, 1);

function transform_point(matrix, x, y) {
    const point = new THREE.Vector2(x, y).applyMatrix3(matrix);
    return [point.x, point.y];
}

/***********************************************************************************
 * Placement of scenes in the figure
 */

function intersect_rects(a, b) {
    if (!a || !b) return a || b;
    const left = Math.max(a[0], b[0]);
    const bottom = Math.max(a[1], b[1]);
    const right = Math.min(a[0] + a[2], b[0] + b[2]);
    const top = Math.min(a[1] + a[3], b[1] + b[3]);
    return [left, bottom, right - left, top - bottom];
}

function contains_rect(outer, inner) {
    return (
        inner[0] >= outer[0] &&
        inner[1] >= outer[1] &&
        inner[0] + inner[2] <= outer[0] + outer[2] &&
        inner[1] + inner[3] <= outer[1] + outer[3]
    );
}

export function is_empty_rect(rect) {
    return rect[2] <= 0 || rect[3] <= 0;
}

function figure_area(scene) {
    const { _width, _height } = scene.screen.renderer;
    return [0, 0, _width, _height];
}

// Bounding box in figure pixels of a rect relative to the scene's viewport
function bounds_in_figure(frame, area, [x, y, w, h], padding) {
    const corners = [[x, y], [x + w, y], [x, y + h], [x + w, y + h]].map(
        ([cx, cy]) => transform_point(frame, area[0] + cx, area[1] + cy)
    );
    const xs = corners.map((c) => c[0]);
    const ys = corners.map((c) => c[1]);
    const left = Math.floor(Math.min(...xs)) - padding;
    const bottom = Math.floor(Math.min(...ys)) - padding;
    const right = Math.ceil(Math.max(...xs)) + padding;
    const top = Math.ceil(Math.max(...ys)) + padding;
    return [left, bottom, right - left, top - bottom];
}

function resolve_clip(clip, area) {
    if (clip.kind === "viewport") {
        return { kind: "rect", bounds: [0, 0, area[2], area[3]] };
    }
    return clip;
}

/**
 * Resolves transforms and clips of a scene, given the placement of its parent.
 * - `frame`: accumulated frame transform in figure pixels
 * - `clip`: bounding box of everything visible of the scene, in figure pixels
 * - `region`: the scene's own clip region relative to its viewport
 * - `clips_exactly`: whether scissoring with `clip` is all the clipping that's needed
 * - `transformed`: whether the scene has to render with a viewport covering the figure
 */
export function place_scene(scene, parent) {
    const area = scene.viewport.value;
    const own_frame = matrix3(...scene.frame_transform.value);
    const frame = parent.frame.clone().multiply(own_frame);
    const has_identity_frame = frame.equals(IDENTITY);
    const region = resolve_clip(scene.clip.value, area);

    let clip = parent.clip || figure_area(scene);
    if (region.kind !== "none") {
        const padding = has_identity_frame && region.kind === "rect" ? 0 : 1;
        clip = intersect_rects(bounds_in_figure(frame, area, region.bounds, padding), clip);
    }
    const clips_exactly =
        region.kind === "none" ||
        (region.kind === "rect" && has_identity_frame && region.bounds.every(Number.isInteger));
    const transformed = !(has_identity_frame && contains_rect(area, clip));
    return { area, frame, clip, region, clips_exactly, transformed };
}

export function parent_placement(scene) {
    const parent = scene.parent_scene;
    return parent ? place_scene(parent, parent_placement(parent)) : ROOT_PLACEMENT;
}

export function has_visible_ancestors(scene) {
    const parent = scene.parent_scene;
    return !parent || (parent.visible.value && has_visible_ancestors(parent));
}

/***********************************************************************************
 * Hit testing
 */

function in_triangle(p, a, b, c) {
    const side = (u, v) => (v[0] - u[0]) * (p[1] - u[1]) - (v[1] - u[1]) * (p[0] - u[0]);
    const sides = [side(a, b), side(b, c), side(c, a)];
    return sides.every((s) => s >= 0) || sides.every((s) => s <= 0);
}

const IN_REGION = {
    none: () => true,
    rect: ([x, y], { bounds }) =>
        x >= bounds[0] && x < bounds[0] + bounds[2] && y >= bounds[1] && y < bounds[1] + bounds[3],
    sector: ([x, y], { center, radii, center_angle, half_angle }) => {
        const [dx, dy] = [x - center[0], y - center[1]];
        const r = Math.hypot(dx, dy);
        const offset = Math.atan2(dy, dx) - center_angle;
        const angle = Math.abs(Math.atan2(Math.sin(offset), Math.cos(offset)));
        return radii[0] <= r && r <= radii[1] && angle <= half_angle;
    },
    mask: (p, { triangles }) => {
        for (let i = 0; i < triangles.length; i += 6) {
            const corner = (j) => [triangles[i + 2 * j], triangles[i + 2 * j + 1]];
            if (in_triangle(p, corner(0), corner(1), corner(2))) return true;
        }
        return false;
    },
};

/**
 * Undoes the frame transforms of a scene, so that the result can be compared
 * with its viewport.
 */
export function figure_px_to_scene_px(scene, x, y) {
    const { frame } = place_scene(scene, parent_placement(scene));
    return transform_point(frame.clone().invert(), x, y);
}

export function is_inside_scene(scene, x, y) {
    const { region, area } = place_scene(scene, parent_placement(scene));
    const [sx, sy] = figure_px_to_scene_px(scene, x, y);
    const p = [sx - area[0], sy - area[1]];
    const parent = scene.parent_scene;
    return IN_REGION[region.kind](p, region) && (!parent || is_inside_scene(parent, x, y));
}

/***********************************************************************************
 * Rendering scenes in their frame
 */

function figure_px_to_ndc([, , width, height]) {
    return translation(-1, -1).multiply(scaling(2 / width, 2 / height));
}

function viewport_ndc_to_figure_px([x, y, w, h]) {
    return translation(x + w / 2, y + h / 2).multiply(scaling(w / 2, h / 2));
}

function affine2d_to_clipspace(m) {
    const [a, b, , c, d, , e, f] = m.elements;
    return new THREE.Matrix4().fromArray([a, b, 0, 0, c, d, 0, 0, 0, 0, 1, 0, e, f, 0, 1]);
}

function set_frame_uniforms(scene, { area, frame, transformed }) {
    if (!transformed) {
        scene.scene_frame.value.identity();
        scene.device_to_figure_px.value.identity();
        return;
    }
    const { px_per_unit } = scene.screen;
    const to_ndc = figure_px_to_ndc(figure_area(scene))
        .multiply(frame)
        .multiply(viewport_ndc_to_figure_px(area));
    scene.scene_frame.value.copy(affine2d_to_clipspace(to_ndc));
    scene.device_to_figure_px.value.copy(
        scaling(px_per_unit, px_per_unit)
            .multiply(frame.clone().invert())
            .multiply(scaling(1 / px_per_unit, 1 / px_per_unit))
    );
}

function set_scissor(screen, rect) {
    screen.renderer.setScissor(...rect.map((x) => x * screen.px_per_unit));
    screen.renderer.setScissorTest(true);
}

function set_viewport(screen, rect) {
    screen.renderer.setViewport(...rect.map((x) => x * screen.px_per_unit));
}

function set_clear_color(scene, picking) {
    const { renderer } = scene.screen;
    if (picking) {
        renderer.setClearColor(new THREE.Color(0), 0.0);
    } else {
        renderer.setClearColor(scene.backgroundcolor.value, scene.backgroundcolor_alpha.value);
    }
}

export function render_placed_scene(scene, placement, picking) {
    const { screen } = scene;
    const { renderer, camera } = screen;
    set_frame_uniforms(scene, placement);
    set_viewport(screen, placement.transformed ? figure_area(scene) : placement.area);
    set_clear_color(scene, picking);
    renderer.autoClear = false;

    set_scissor(screen, placement.clip);
    renderer.clear(scene.clearscene.value, true, false);
    if (!picking && scene.children.some((mesh) => mesh.visible && mesh.alpha_layers?.length)) {
        render_plots_in_layers(scene, placement);
    } else {
        renderer.render(scene, camera);
    }
}

/**
 * Renders `meshes` of a scene, in order. Meshes of the same layer are kept together
 * at the place of the last one, and are faded as a group. This mirrors
 * `Makie.draw_in_layers`.
 */
function render_plots_in_layers(scene, placement) {
    const { screen } = scene;
    const { renderer, camera, compositor } = screen;
    const visible_meshes = scene.children.filter((mesh) => mesh.visible);
    const by_render_order = [...visible_meshes].sort((a, b) => a.renderOrder - b.renderOrder);

    const render_only = (meshes) => {
        if (meshes.length === 0) return;
        meshes.forEach((mesh) => (mesh.visible = true));
        renderer.render(scene, camera);
        meshes.forEach((mesh) => (mesh.visible = false));
    };

    const render_layers = (meshes, depth) => {
        const layer_of = (mesh) => mesh.alpha_layers?.[depth];
        const last_in_layer = new Map(meshes.map((mesh) => [layer_of(mesh)?.id, mesh]));
        let pending = [];
        for (const mesh of meshes) {
            const layer = layer_of(mesh);
            if (!layer) {
                pending.push(mesh);
            } else if (last_in_layer.get(layer.id) === mesh) {
                render_only(pending);
                pending = [];
                const members = meshes.filter((other) => layer_of(other)?.id === layer.id);
                const group = layer.alpha < 1 ? compositor.open_layer(scene, placement, layer.alpha) : undefined;
                render_layers(members, depth + 1);
                if (group) {
                    compositor.close_group(group);
                    set_viewport(screen, placement.transformed ? figure_area(scene) : placement.area);
                }
            }
        }
        render_only(pending);
    };

    visible_meshes.forEach((mesh) => (mesh.visible = false));
    try {
        render_layers(by_render_order, 0);
    } finally {
        visible_meshes.forEach((mesh) => (mesh.visible = true));
    }
}

/***********************************************************************************
 * Groups
 */

const FULLSCREEN_VERTEX_SHADER = `
precision highp float;
in vec3 position;
void main() {
    gl_Position = vec4(position.xy, 0.0, 1.0);
}`;

const CLOSE_GROUP_FRAGMENT_SHADER = `
precision highp float;
precision highp int;
#define PI 3.141592653589793
#define CLIP_NONE ${CLIP_KINDS.none}
#define CLIP_RECT ${CLIP_KINDS.rect}
#define CLIP_MASK ${CLIP_KINDS.mask}

uniform sampler2D backdrop;
uniform sampler2D mask;
uniform float alpha;
uniform bool picking;
uniform bool fade_group;
uniform ivec2 backdrop_origin;

// clip_frame maps gl_FragCoord to viewport-relative pixels of the clipped scene
// clip_shape: rect -> (center, half widths), sector -> (center, rmin, rmax)
// clip_params: (sector center angle, sector half angle, device px per local px)
uniform int clip_kind;
uniform mat3 clip_frame;
uniform vec4 clip_shape;
uniform vec3 clip_params;

out vec4 fragment_color;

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

float clip_coverage() {
    if (clip_kind == CLIP_NONE) return 1.0;
    if (clip_kind == CLIP_MASK) return texelFetch(mask, ivec2(gl_FragCoord.xy), 0).r;
    vec2 p = (clip_frame * vec3(gl_FragCoord.xy, 1.0)).xy;
    float d = clip_kind == CLIP_RECT ? rect_sdf(p) : annular_sector_sdf(p);
    return clamp(0.5 - d * clip_params.z, 0.0, 1.0);
}

void main() {
    float coverage = clip_coverage();
    float opacity = picking ? step(0.5, coverage) : alpha * coverage;
    if (opacity >= 1.0) discard;
    if (fade_group) {
        fragment_color = vec4(opacity);
        return;
    }
    vec4 backdrop_color = texelFetch(backdrop, ivec2(gl_FragCoord.xy) - backdrop_origin, 0);
    fragment_color = picking ? backdrop_color : (1.0 - opacity) * backdrop_color;
}`;

const MASK_VERTEX_SHADER = `
precision highp float;
uniform mat3 local_px_to_ndc;
in vec2 position;
void main() {
    gl_Position = vec4((local_px_to_ndc * vec3(position, 1.0)).xy, 0.0, 1.0);
}`;

const MASK_FRAGMENT_SHADER = `
precision highp float;
out vec4 fragment_color;
void main() {
    fragment_color = vec4(1.0);
}`;

function overlay_mesh(positions, item_size, uniforms, vertexShader, fragmentShader) {
    const geometry = new THREE.BufferGeometry();
    geometry.setAttribute("position", new THREE.BufferAttribute(positions, item_size));
    const material = new THREE.RawShaderMaterial({
        uniforms,
        vertexShader,
        fragmentShader,
        glslVersion: THREE.GLSL3,
        blending: THREE.NoBlending,
        side: THREE.DoubleSide,
        depthTest: false,
        depthWrite: false,
    });
    const mesh = new THREE.Mesh(geometry, material);
    mesh.frustumCulled = false;
    const scene = new THREE.Scene();
    scene.add(mesh);
    return { scene, mesh, uniforms };
}

function create_close_pass() {
    const uniforms = {
        backdrop: new THREE.Uniform(null),
        mask: new THREE.Uniform(null),
        alpha: new THREE.Uniform(1),
        picking: new THREE.Uniform(false),
        fade_group: new THREE.Uniform(false),
        backdrop_origin: new THREE.Uniform(new THREE.Vector2()),
        clip_kind: new THREE.Uniform(CLIP_KINDS.none),
        clip_frame: new THREE.Uniform(new THREE.Matrix3()),
        clip_shape: new THREE.Uniform(new THREE.Vector4()),
        clip_params: new THREE.Uniform(new THREE.Vector3()),
    };
    const triangle = new Float32Array([-1, -1, 0, 3, -1, 0, -1, 3, 0]);
    return overlay_mesh(triangle, 3, uniforms, FULLSCREEN_VERTEX_SHADER, CLOSE_GROUP_FRAGMENT_SHADER);
}

function create_mask_pass() {
    const uniforms = { local_px_to_ndc: new THREE.Uniform(new THREE.Matrix3()) };
    return overlay_mesh(new Float32Array(6), 2, uniforms, MASK_VERTEX_SHADER, MASK_FRAGMENT_SHADER);
}

function clip_uniforms(region) {
    if (region.kind === "rect") {
        const [x, y, w, h] = region.bounds;
        return { shape: [x + w / 2, y + h / 2, w / 2, h / 2], center_angle: 0, half_angle: 0 };
    }
    const full_circle = region.half_angle >= Math.PI - 1e-4;
    return {
        shape: [...region.center, ...region.radii],
        center_angle: region.center_angle,
        half_angle: full_circle ? FULL_CIRCLE_HALF_ANGLE : region.half_angle,
    };
}

/**
 * Applies alpha and clip shapes to a scene and its descendants. The image is copied
 * before the group renders. The group then renders normally on top of it, and
 * afterwards the copy is blended back in where the group is clipped or transparent.
 * Textures are created with the first group that needs them.
 */
export class SceneGroupCompositor {
    constructor(screen) {
        this.screen = screen;
        this.textures = new Map();
        this.mask_target = undefined;
        this.close_pass = undefined;
        this.mask_pass = undefined;
        this.depth = 0;
    }

    is_reusable(texture, width, height) {
        const { canvas } = this.screen;
        const image = texture?.image;
        const is_large_enough = image?.width >= width && image?.height >= height;
        return is_large_enough && image.width <= canvas.width && image.height <= canvas.height;
    }

    device_area(rect) {
        const { canvas, px_per_unit } = this.screen;
        const [x, y, w, h] = rect.map((v) => v * px_per_unit);
        const left = Math.max(0, Math.floor(x));
        const bottom = Math.max(0, Math.floor(y));
        const right = Math.min(canvas.width, Math.ceil(x + w));
        const top = Math.min(canvas.height, Math.ceil(y + h));
        return [left, bottom, Math.max(1, right - left), Math.max(1, top - bottom)];
    }

    copy_image([x, y, width, height], picking) {
        const { renderer } = this.screen;
        const key = `${this.depth} ${picking ? "picking" : "color"}`;
        let texture = this.textures.get(key);
        if (!this.is_reusable(texture, width, height)) {
            texture?.dispose();
            texture = new THREE.FramebufferTexture(width, height);
            texture.type = picking ? THREE.FloatType : THREE.UnsignedByteType;
            this.textures.set(key, texture);
        }
        // three.js copies into the active texture unit, but only activates unit 0 if
        // `texture` isn't bound to it yet
        renderer.state.activeTexture(renderer.getContext().TEXTURE0);
        renderer.copyFramebufferToTexture(texture, new THREE.Vector2(x, y));
        return texture;
    }

    needs_group(scene, placement, picking) {
        return !placement.clips_exactly || (!picking && scene.alpha.value < 1);
    }

    open_layer(scene, placement, alpha) {
        const layer_placement = { ...placement, clips_exactly: true };
        return { ...this.open_group(scene, layer_placement, false), alpha };
    }

    open_group(scene, placement, picking) {
        const area = this.device_area(placement.clip);
        const backdrop = this.copy_image(area, picking);
        this.depth += 1;
        return { scene, placement, picking, backdrop, origin: area.slice(0, 2), alpha: scene.alpha.value };
    }

    close_group({ scene, placement, picking, backdrop, origin, alpha }) {
        this.depth -= 1;
        this.close_pass ??= create_close_pass();
        const { renderer, px_per_unit } = this.screen;
        const { uniforms } = this.close_pass;
        const region = placement.clips_exactly ? { kind: "none" } : placement.region;

        uniforms.backdrop.value = backdrop;
        uniforms.backdrop_origin.value.fromArray(origin);
        uniforms.mask.value = region.kind === "mask" ? this.render_mask(scene, placement) : backdrop;
        uniforms.alpha.value = alpha;
        uniforms.picking.value = picking;
        uniforms.clip_kind.value = CLIP_KINDS[region.kind];

        if (region.kind === "rect" || region.kind === "sector") {
            const { frame, area } = placement;
            const { shape, center_angle, half_angle } = clip_uniforms(region);
            const device_px_per_local_px = px_per_unit * Math.sqrt(Math.abs(frame.determinant()));
            uniforms.clip_shape.value.fromArray(shape);
            uniforms.clip_params.value.set(center_angle, half_angle, device_px_per_local_px);
            uniforms.clip_frame.value.copy(
                translation(-area[0], -area[1])
                    .multiply(frame.clone().invert())
                    .multiply(scaling(1 / px_per_unit, 1 / px_per_unit))
            );
        }

        set_viewport(this.screen, figure_area(scene));
        set_scissor(this.screen, placement.clip);
        renderer.autoClear = false;
        if (picking) {
            this.draw_close_pass(false, THREE.NoBlending);
        } else {
            // the canvas has premultiplied alpha, so all channels interpolate linearly
            this.draw_close_pass(true, THREE.CustomBlending, THREE.ZeroFactor, THREE.SrcAlphaFactor);
            this.draw_close_pass(false, THREE.CustomBlending, THREE.OneFactor, THREE.OneFactor);
        }
    }

    draw_close_pass(fade_group, blending, blendSrc = THREE.OneFactor, blendDst = THREE.ZeroFactor) {
        const { renderer, camera } = this.screen;
        const { scene, mesh, uniforms } = this.close_pass;
        uniforms.fade_group.value = fade_group;
        Object.assign(mesh.material, { blending, blendSrc, blendDst });
        mesh.material.uniformsNeedUpdate = true;
        renderer.render(scene, camera);
    }

    render_mask(scene, { frame, area, region }) {
        this.mask_pass ??= create_mask_pass();
        const { renderer, camera, canvas } = this.screen;
        const { mesh, uniforms } = this.mask_pass;
        if (this.mask_target?.width != canvas.width || this.mask_target?.height != canvas.height) {
            this.mask_target?.dispose();
            this.mask_target = new THREE.WebGLRenderTarget(canvas.width, canvas.height, {
                samples: 4,
                depthBuffer: false,
                minFilter: THREE.NearestFilter,
                magFilter: THREE.NearestFilter,
            });
        }
        // buffer attributes can't be resized
        mesh.geometry.dispose();
        mesh.geometry = new THREE.BufferGeometry();
        mesh.geometry.setAttribute("position", new THREE.BufferAttribute(region.triangles, 2));
        uniforms.local_px_to_ndc.value.copy(
            figure_px_to_ndc(figure_area(scene)).multiply(frame).multiply(translation(area[0], area[1]))
        );

        const target = renderer.getRenderTarget();
        renderer.setRenderTarget(this.mask_target);
        renderer.setClearColor(new THREE.Color(0), 0.0);
        renderer.clear(true, false, false);
        renderer.autoClear = false;
        renderer.render(this.mask_pass.scene, camera);
        renderer.setRenderTarget(target);
        return this.mask_target.texture;
    }

    dispose() {
        this.textures.forEach((texture) => texture.dispose());
        this.textures.clear();
        this.mask_target?.dispose();
        for (const pass of [this.close_pass, this.mask_pass]) {
            pass?.mesh.geometry.dispose();
            pass?.mesh.material.dispose();
        }
    }
}
