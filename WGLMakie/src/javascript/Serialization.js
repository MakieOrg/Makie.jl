import * as THREE from "https://cdn.esm.sh/v66/three@0.173/es2021/three.js";
import * as Camera from "./Camera.js";
import * as Plots from "./Plots.js";
import { create_texture, to_three_vector } from "./ThreeHelper.js";
import { get_texture_atlas } from "./TextureAtlas.js";

function create_plot(scene, data) {
    const PlotClass = Plots[data.plot_type]; // Dynamically lookup the class
    if (typeof PlotClass !== "function") {
        throw new Error(`Unknown plot type: ${data.plot_type}`);
    }
    return new PlotClass(scene, data);
}

// global scene cache to look them up for dynamic operations in Makie
// e.g. insert!(scene, plot) / delete!(scene, plot)
const scene_cache = {};
const plot_cache = {};

export function add_plot(scene, plot_data) {
    // fill in the camera uniforms, that we don't sent in serialization per plot
    const p = create_plot(scene, plot_data);
    plot_cache[p.uuid] = p.mesh;
    scene.add(p.mesh);
    scene.screen.request_render?.();
    // execute all next insert callbacks
    const next_insert = new Set(ON_NEXT_INSERT); // copy
    next_insert.forEach((f) => f());
}

export function add_scene(scene_id, three_scene) {
    scene_cache[scene_id] = three_scene;
}

export function find_scene(scene_id) {
    return scene_cache[scene_id];
}

export function delete_scene(scene_id) {
    const scene = scene_cache[scene_id];
    if (!scene) {
        return;
    }
    const siblings = scene.parent_scene?.scene_children;
    const index = siblings?.indexOf(scene) ?? -1;
    if (index >= 0) {
        siblings.splice(index, 1);
    }
    delete_three_scene(scene);
}

export function find_plots(plot_uuids) {
    const plots = [];
    plot_uuids.forEach((id) => {
        const plot = plot_cache[id];
        if (plot) {
            plots.push(plot);
        }
    });
    return plots;
}

export function delete_scenes(scene_uuids, plot_uuids) {
    plot_uuids.forEach((plot_id) => {
        const plot = plot_cache[plot_id];
        if (plot) {
            delete_plot(plot);
        }
    });
    scene_uuids.forEach((scene_id) => {
        delete_scene(scene_id);
    });
}

export function insert_plot(scene_id, plot_data) {
    const scene = find_scene(scene_id);
    plot_data.forEach((plot) => {
        add_plot(scene, plot);
    });
}

export function delete_plots(plot_uuids) {
    const plots = find_plots(plot_uuids);
    plots.forEach(delete_plot);
}

function convert_texture(scene, data) {
    const tex = create_texture(scene, data);
    tex.needsUpdate = true;
    tex.generateMipmaps = data.mipmap;
    tex.minFilter = THREE[data.minFilter];
    tex.magFilter = THREE[data.magFilter];
    tex.anisotropy = data.anisotropy;
    tex.wrapS = THREE[data.wrapS];
    if (data.size.length > 1) {
        tex.wrapT = THREE[data.wrapT];
    }
    if (data.size.length > 2) {
        tex.wrapR = THREE[data.wrapR];
    }
    return tex;
}


export function is_typed_array(data) {
    return data instanceof Float32Array || data instanceof Int32Array || data instanceof Uint32Array;
}

function to_uniform(scene, data) {
    if (data.type !== undefined) {
        if (data.type == "Sampler") {
            return convert_texture(scene, data);
        }
        throw new Error(`Type ${data.type} not known`);
    }
    if (Array.isArray(data) || ArrayBuffer.isView(data)) {
        if (!data.every((x) => typeof x === "number")) {
            // if not all numbers, we just leave it
            return data;
        }
        // else, we convert it to THREE vector/matrix types
        return to_three_vector(data);
    }
    // else, leave unchanged
    return data;
}


export function deserialize_uniforms(scene, data) {
    const result = {};
    for (const name in data) {
        const value = data[name];
        // this is already a uniform - happens when we attach additional
        // uniforms like the camera matrices in a later stage!
        if (value instanceof THREE.Uniform) {
            // nothing needs to be converted
            result[name] = value;
        } else {
            const ser = to_uniform(scene, value);
            result[name] = new THREE.Uniform(ser);
        }
    }
    return result;
}

const ON_NEXT_INSERT = new Set();

export function on_next_insert(f) {
    ON_NEXT_INSERT.add(f);
}


// Glyph SDFs no longer ride plot data: they arrive on the root glyph channel
// (`WGLMakie.insert_glyphs` evaljs batches, ordered BEFORE the scene snapshot)
// and any gap self-heals through the atlas pull (`ensure_glyphs`), so there is
// nothing to pre-walk here anymore.
export function deserialize_scene(data, screen, parent_scene = null) {
    const scene = new THREE.Scene();
    scene.screen = screen;
    scene.parent_scene = parent_scene;
    scene.deregister_callbacks = [];
    function on(observable, callback = () => {}) {
        const update = value => {
            callback(value);
            screen.request_render?.();
        };
        observable.on(update);
        scene.deregister_callbacks.push(() => observable.off(update));
    }
    const { canvas } = screen;
    add_scene(data.uuid, scene);
    scene.scene_uuid = data.uuid;
    scene.frustumCulled = false;
    scene.viewport = data.viewport;
    scene.backgroundcolor = data.backgroundcolor;
    scene.backgroundcolor_alpha = data.backgroundcolor_alpha;
    scene.clearscene = data.clearscene;
    scene.visible = data.visible;
    scene.frame_transform = data.frame_transform;
    scene.clip = data.clip;
    scene.alpha = data.alpha;
    // set when rendering, depending on the transforms and clips of all ancestors
    scene.scene_frame = new THREE.Uniform(new THREE.Matrix4());
    scene.device_to_figure_px = new THREE.Uniform(new THREE.Matrix3());

    const camera = new Camera.MakieCamera();
    // Give the camera a back-ref to the screen so update_matrices can request a
    // redraw under on-demand rendering. One camera per scene, all sharing this
    // screen, so the ref is unambiguous.
    camera.screen = screen;

    scene.wgl_camera = camera;

    function update_cam(camera_matrices, force) {
        if (!force) {
            // we use the threejs orbit controls, if the julia connection is gone
            // at least for 3d ... 2d is still a todo, and will stay static right now
            if (!(Bonito.can_send_to_julia && Bonito.can_send_to_julia())) {
                return;
            }
        }
        const [view, projection, resolution, eyepos] = camera_matrices;
        camera.update_matrices(view, projection, resolution, eyepos);
    }

    if (data.cam3d_state) {
        Camera.attach_3d_camera(
            canvas,
            camera,
            data.cam3d_state,
            data.light_direction,
            scene
        );
    }

    update_cam(data.camera.value, true); // force update on first call

    on(data.camera, update_cam);
    for (const observable of [data.viewport, data.backgroundcolor,
        data.backgroundcolor_alpha, data.clearscene, data.visible,
        data.frame_transform, data.clip, data.alpha]) {
        on(observable);
    }

    if (data.camera_relative_light.value) {
        camera.update_light_dir(data.light_direction.value);
        scene.light_direction = camera.light_direction;
        on(data.light_direction, (value) => {
            camera.update_light_dir(value);
        });
    } else {
        const light_dir = new THREE.Vector3().fromArray(
            data.light_direction.value
        );
        scene.light_direction = new THREE.Uniform(light_dir);
        on(data.light_direction, (value) => {
            scene.light_direction.value.fromArray(value);
        });
    }

    const ambient = new THREE.Vector3().fromArray(data.ambient.value);
    scene.ambient = new THREE.Uniform(ambient);
    on(data.ambient, (value) => {
        scene.ambient.value.fromArray(value);
    })

    const light_color = new THREE.Vector3().fromArray(data.light_color.value);
    scene.light_color = new THREE.Uniform(light_color);
    on(data.light_color, (value) => {
        scene.light_color.value.fromArray(value);
    })

    data.plots.forEach((plot_data) => {
        add_plot(scene, plot_data);
    });
    scene.scene_children = data.children.map(child => deserialize_scene(child, screen, scene));
    return scene;
}

export function delete_plot(plot) {
    const screen = plot.plot_object.parent?.screen;
    plot.plot_object.dispose();
    screen?.request_render?.();
}

export function delete_three_scene(scene) {
    scene.disposed = true;
    scene.parent_scene = null;
    scene.deregister_callbacks.forEach(off => off());
    scene.orbitcontrols?.dispose();
    delete scene_cache[scene.scene_uuid];
    scene.scene_children.forEach(delete_three_scene);
    while (scene.children.length > 0) {
        delete_plot(scene.children[0]);
    }
}

export { scene_cache, plot_cache };
