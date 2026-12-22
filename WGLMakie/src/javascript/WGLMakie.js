import * as THREE from "https://cdn.esm.sh/v66/three@0.173/es2021/three.js";
import { getWebGLErrorMessage } from "./WEBGL.js";
import {
    delete_scenes,
    insert_plot,
    delete_plots,
    delete_scene,
    delete_three_scene,
    find_plots,
    deserialize_scene,
    on_next_insert,
    scene_cache,
    plot_cache,
    find_scene,
} from "./Serialization.js";

import { events2unitless } from "./Camera.js";
import {get_texture_atlas} from "./TextureAtlas.js";

window.THREE = THREE;

// Glyph delivery is independent of the order in which figures mount.
export function insert_glyphs(batch) {
    get_texture_atlas().insert_glyphs(batch);
}

export function set_glyph_request(request_obs) {
    get_texture_atlas().request_obs = request_obs;
}

export function dispose_screen(screen, notify_close = true) {
    if (Object.keys(screen).length === 0) {
        return;
    }
    const { renderer, picking_target, root_scene, comm } = screen;
    screen.request_render = undefined;
    if (notify_close) {
        // this usually doesn't get through, since the session may already be closed
        // in that case, window_open gets set from session.on_close
        comm.notify({ window_open: false });
    }
    if (renderer) {
        const canvas = renderer.domElement;
        if (canvas.parentNode) {
            canvas.parentNode.removeChild(canvas);
        }
        renderer.state.reset();
        renderer.forceContextLoss();
        renderer.dispose();
    }

    if (screen.texture_atlas) {
        screen.texture_atlas.dispose(); // Frees GPU memory
        screen.texture_atlas.image = null;
        screen.texture_atlas = undefined;
    }
    if (root_scene) {
        delete_three_scene(root_scene);
    }
    if (picking_target) {
        picking_target.dispose();
    }
    if (screen.resizeObserver) {
        screen.resizeObserver.disconnect();
        screen.resizeObserver = undefined;
    }
    if (screen.paste_listener) {
        document.removeEventListener("paste", screen.paste_listener);
        screen.paste_listener = undefined;
    }
    Object.keys(screen).forEach((key) => delete screen[key]);
    return;
}

function check_screen(screen) {
    if (!screen || !screen.renderer) {
        dispose_screen(screen);
        return false;
    }
    const canvas = screen.renderer.domElement;
    if (!document.body.contains(canvas)) {
        console.log("removing WGL context, canvas is not in the DOM anymore!");
        dispose_screen(screen);
        return false;
    }
    return true;
}

export function render_scene(scene, picking = false) {
    const { renderer, camera, px_per_unit } = scene.screen;
    if (!check_screen(scene.screen)) {
        return false;
    }
    // dont render invisible scenes
    if (!scene.visible.value) {
        return true;
    }
    renderer.autoClear = scene.clearscene.value;
    const area = scene.viewport.value;
    if (area) {
        const [x, y, w, h] = area.map((x) => x * px_per_unit);
        renderer.setViewport(x, y, w, h);
        renderer.setScissor(x, y, w, h);
        renderer.setScissorTest(true);
        if (picking) {
            renderer.setClearAlpha(0);
            renderer.setClearColor(new THREE.Color(0), 0.0);
        } else {
            const alpha = scene.backgroundcolor_alpha.value;
            renderer.setClearColor(scene.backgroundcolor.value, alpha);
        }
        renderer.render(scene, camera);
    }
    return scene.scene_children.every((x) => render_scene(x, picking));
}

function start_renderloop(three_scene) {
    const screen = three_scene.screen;
    const { fps } = screen;
    const time_per_frame = (1 / fps) * 1000; // default is 30 fps
    // make sure we immediately render the first frame and dont wait 30ms
    let last_time_stamp = performance.now();
    // Each scene owns its pending frame, including during a resync.
    let scheduled = false;

    function schedule() {
        if (scheduled || three_scene.disposed || !check_screen(screen)) {
            return;
        }
        scheduled = true;
        requestAnimationFrame(renderloop);
    }

    function renderloop(timestamp) {
        scheduled = false;
        if (three_scene.disposed || !check_screen(screen)) {
            return;
        }
        const due = timestamp - last_time_stamp > time_per_frame;
        if (due && (!screen.render_on_demand || screen.requires_update)) {
            // An update during rendering must be able to request another frame.
            screen.requires_update = false;
            screen.frame_count++;
            const all_rendered = render_scene(three_scene);
            if (!all_rendered) {
                // if scenes don't render it means they're not displayed anymore
                // - time to quit the renderin' business
                return;
            }
            last_time_stamp = performance.now();
        }
        if (!screen.render_on_demand || screen.requires_update) {
            schedule();
        }
    }

    // Always target the newest scene after resync.
    screen.request_render = () => {
        screen.requires_update = true;
        schedule();
    };

    function _check_screen() {
        // make sure we delete the screen if the canvas is not in the DOM anymore
        if (three_scene.disposed || !check_screen(screen)) {
            return;
        }
        // rAF may stop when the canvas leaves the DOM.
        setTimeout(_check_screen, 1000);
    }

    // Draw the initial or replacement scene immediately.
    screen.frame_count++;
    render_scene(three_scene);
    screen.requires_update = false;
    _check_screen();
    if (!screen.render_on_demand) {
        schedule();
    }
}

/**
 * Get the content size of an element in CSS pixels (excluding padding)
 * @param {Element} element - The element to measure
 * @returns {Array<number>} [width, height] in CSS pixels
 */
function get_element_size(element) {
    if (!element) {
        throw new Error("Element is null or undefined");
    }

    const style = window.getComputedStyle(element);
    const paddingLeft = parseFloat(style.paddingLeft) || 0;
    const paddingRight = parseFloat(style.paddingRight) || 0;
    const paddingTop = parseFloat(style.paddingTop) || 0;
    const paddingBottom = parseFloat(style.paddingBottom) || 0;

    let width, height;

    if (element === document.body) {
        // For body, use window dimensions and subtract padding/margins
        const marginLeft = parseFloat(style.marginLeft) || 0;
        const marginRight = parseFloat(style.marginRight) || 0;
        const marginTop = parseFloat(style.marginTop) || 0;
        const marginBottom = parseFloat(style.marginBottom) || 0;

        width = window.innerWidth - paddingLeft - paddingRight - marginLeft - marginRight;
        height = window.innerHeight - paddingTop - paddingBottom - marginTop - marginBottom;
    } else {
        // For regular elements, use getBoundingClientRect
        const rect = element.getBoundingClientRect();
        width = rect.width - paddingLeft - paddingRight;
        height = rect.height - paddingTop - paddingBottom;
    }

    return [width, height];
}

/**
 * Get the element to observe for resize events
 * @param {HTMLCanvasElement} canvas - The canvas element
 * @param {string|Array} resize_to - The resize mode ("body", "parent", or ["width_mode", "height_mode"])
 * @returns {Element|null} The element to observe for size changes
 */
function get_resize_element(canvas, resize_to) {
    if (!resize_to) {
        return null;
    }
    if (resize_to == "body") {
        return document.body;
    } else if (resize_to == "parent" || (Array.isArray(resize_to) && resize_to.length == 2)) {
        // For parent mode or mixed mode, observe the parent
        const wrapper = canvas.parentElement;
        if (!wrapper) {
            console.error("Canvas has no parent wrapper");
            return null;
        }
        const real_parent = wrapper.parentElement;
        if (!real_parent) {
            console.error("Canvas wrapper has no parent");
            return null;
        }
        return real_parent;
    }
    return null;
}

/**
 * Convert element size to Makie size based on resize mode
 * @param {number} element_width - Width from element in CSS pixels
 * @param {number} element_height - Height from element in CSS pixels
 * @param {number} fixed_width - The fixed/initial width in Makie units
 * @param {number} fixed_height - The fixed/initial height in Makie units
 * @param {string|Array} resize_to - The resize mode
 * @param {number} winscale - Window scale factor
 * @returns {Array<number>} [width, height] in Makie units
 */
function convert_to_makie_size(element_width, element_height, fixed_width, fixed_height, resize_to, winscale) {
    let makie_width = fixed_width;
    let makie_height = fixed_height;

    if (resize_to == "body" || resize_to == "parent") {
        makie_width = element_width;
        makie_height = element_height;
    } else if (Array.isArray(resize_to) && resize_to.length == 2) {
        const [width_mode, height_mode] = resize_to;
        makie_width = width_mode == "parent" ? element_width : fixed_width;
        makie_height = height_mode == "parent" ? element_height : fixed_height;
    }

    // Convert from CSS pixels to Makie units
    return [makie_width / winscale, makie_height / winscale];
}

function get_parent_size(canvas) {
    // The first parent is the wrapper div (width/height: 100%),
    // the second is the actual parent (could be ResizableCard, body, or other container)
    const wrapper = canvas.parentElement;
    if (!wrapper) {
        console.error("Canvas has no parent wrapper - this should not happen!");
        return [canvas.width, canvas.height];
    }

    const real_parent = wrapper.parentElement;
    if (!real_parent) {
        console.error("Canvas wrapper has no parent - this should not happen!");
        return [canvas.width, canvas.height];
    }

    return get_element_size(real_parent);
}

export function wglerror(gl, error) {
    switch (error) {
        case gl.NO_ERROR:
            return "No error";
        case gl.INVALID_ENUM:
            return "Invalid enum";
        case gl.INVALID_VALUE:
            return "Invalid value";
        case gl.INVALID_OPERATION:
            return "Invalid operation";
        case gl.OUT_OF_MEMORY:
            return "Out of memory";
        case gl.CONTEXT_LOST_WEBGL:
            return "Context lost";
        default:
            return "Unknown error";
    }
}
// taken from THREEJS:
//https://github.com/mrdoob/three.js/blob/5303ef2d46b02e7c503ca63cedca0b93cd9c853e/src/renderers/webgl/WebGLProgram.js#L67C1-L89C2
function handleSource(string, errorLine) {
    const lines = string.split("\n");
    const lines2 = [];

    const from = Math.max(errorLine - 6, 0);
    const to = Math.min(errorLine + 6, lines.length);

    for (let i = from; i < to; i++) {
        const line = i + 1;
        lines2.push(`${line === errorLine ? ">" : " "} ${line}: ${lines[i]}`);
    }

    return lines2.join("\n");
}

function getShaderErrors(gl, shader, type) {
    const status = gl.getShaderParameter(shader, gl.COMPILE_STATUS);
    const errors = gl.getShaderInfoLog(shader).trim();

    if (status && errors === "") return "";

    const errorMatches = /ERROR: 0:(\d+)/.exec(errors);
    if (errorMatches) {
        // --enable-privileged-webgl-extension
        // console.log( '**' + type + '**', gl.getExtension( 'WEBGL_debug_shaders' ).getTranslatedShaderSource( shader ) );

        const errorLine = parseInt(errorMatches[1]);
        return (
            type.toUpperCase() +
            "\n\n" +
            errors +
            "\n\n" +
            "In line: " + errorLine + "\n\n" +
            "Source:\n" +
            gl.getShaderSource(shader)
        );
    } else {
        return errors;
    }
}
function on_shader_error(gl, program, glVertexShader, glFragmentShader) {
    const programLog = gl.getProgramInfoLog(program).trim();
    const vertexErrors = getShaderErrors(gl, glVertexShader, "vertex");
    const fragmentErrors = getShaderErrors(gl, glFragmentShader, "fragment");
    const vertexLog = gl.getShaderInfoLog(glVertexShader).trim();
    const fragmentLog = gl.getShaderInfoLog(glFragmentShader).trim();

    const err =
        "THREE.WebGLProgram: Shader Error " +
        wglerror(gl, gl.getError()) +
        " - " +
        "VALIDATE_STATUS " +
        gl.getProgramParameter(program, gl.VALIDATE_STATUS) +
        "\n\n" +
        "Program Info Log:\n" +
        programLog +
        "\n" +
        vertexErrors +
        "\n" +
        fragmentErrors +
        "\n" +
        "Fragment log:\n" +
        fragmentLog +
        "Vertex log:\n" +
        vertexLog;

    Bonito.Connection.send_warning(err);
}

function add_canvas_events(screen, comm, resize_to) {
    const { canvas,  winscale } = screen;

    canvas.addEventListener("webglcontextlost", (event) => {
        dispose_screen(screen);
    });

    function mouse_callback(event) {
        const [x, y] = events2unitless(screen, event);
        comm.notify({ mouseposition: [x, y] });
    }

    const notify_mouse_throttled = Bonito.throttle_function(mouse_callback, 40);

    function mousemove(event) {
        notify_mouse_throttled(event);
        return false;
    }

    canvas.addEventListener("mousemove", mousemove);

    function mousedown(event) {
        comm.notify({
            mousedown: event.buttons,
        });
        return false;
    }
    canvas.addEventListener("mousedown", mousedown);

    function mouseup(event) {
        comm.notify({
            mouseup: event.buttons,
        });
        return false;
    }

    canvas.addEventListener("mouseup", mouseup);

    function wheel(event) {
        comm.notify({
            scroll: [event.deltaX, -event.deltaY],
        });
        event.preventDefault();
        return false;
    }
    canvas.addEventListener("wheel", wheel);

    // Ctrl/Cmd shortcuts don't type their character. AltGr reports as Ctrl+Alt
    // on Windows, but types characters like "@".
    function is_shortcut(event) {
        return (
            (event.ctrlKey || event.metaKey) &&
            !event.getModifierState("AltGraph")
        );
    }

    function keydown(event) {
        // Leave paste to the browser, which reads the clipboard of the machine
        // it runs on, not the one Julia runs on, and fires `paste` below.
        if (is_shortcut(event) && event.key.toLowerCase() === "v") {
            return;
        }
        // Prevent the default browser behavior for `Space`, which is to scroll.
        event.preventDefault();
        comm.notify({
            keydown: [event.code, is_shortcut(event) ? "" : event.key],
        });
        return false;
    }

    canvas.addEventListener("keydown", keydown);

    // Chromium fires `paste` at the body rather than at a focused canvas, so
    // listen on the document and only take it while this canvas has focus.
    function paste(event) {
        if (canvas.getRootNode().activeElement !== canvas) {
            return;
        }
        event.preventDefault();
        const text = event.clipboardData.getData("text/plain");
        if (text) {
            comm.notify({ paste: text });
        }
    }

    document.addEventListener("paste", paste);
    // Store listener in screen for cleanup
    screen.paste_listener = paste;

    function keyup(event) {
        event.preventDefault();
        comm.notify({
            keyup: event.code,
        });
        return false;
    }

    canvas.addEventListener("keyup", keyup);
    // This is a pretty ugly work around......
    // so on keydown, we add the key to the currently pressed keys set
    // if we open the contextmenu before releasing the key, we'll never
    // receive an up event, so the key will stay inside the currently_pressed
    // set... Only option I found is to actually listen to the contextmenu
    // and remove all keys if its opened.
    function contextmenu(event) {
        comm.notify({
            keyup: "delete_keys",
        });
        return false;
    }

    canvas.addEventListener("contextmenu", (e) => e.preventDefault());
    canvas.addEventListener("focusout", contextmenu);

    // Set up ResizeObserver for the parent element
    if (resize_to) {
        const resize_element = get_resize_element(canvas, resize_to);

        if (resize_element) {
            function resize_callback() {
                const [element_width, element_height] = get_element_size(resize_element);
                const [f_width, f_height] = [screen.renderer._width, screen.renderer._height];
                const [width, height] = convert_to_makie_size(
                    element_width,
                    element_height,
                    f_width,
                    f_height,
                    resize_to,
                    winscale
                );

                if (height > 0 && width > 0) {
                    // Send the resize event to Julia
                    comm.notify({ resize: [width, height] });
                }
            }

            const resize_callback_throttled = Bonito.throttle_function(resize_callback, 100);

            // Use ResizeObserver for efficient resize detection
            const resizeObserver = new ResizeObserver((entries) => {
                resize_callback_throttled();
            });

            resizeObserver.observe(resize_element);
            // Store observer in screen for cleanup
            screen.resizeObserver = resizeObserver;
        } else {
            console.warn("Could not find element to observe for resize_to:", resize_to);
        }
    }
}

function threejs_module(canvas) {
    // `failIfMajorPerformanceCaveat: false` keeps the browser from returning a
    // null context when it would otherwise refuse the hardware path (e.g. a missconfigured GPU) — it falls back to
    // a software context instead of handing us `null`.
    const context_options = {
        preserveDrawingBuffer: true,
        failIfMajorPerformanceCaveat: false,
    };
    let context = canvas.getContext("webgl2", context_options);
    if (!context) {
        console.warn(
            "WebGL 2.0 not supported by browser, falling back to WebGL 1.0 (Volume plots will not work)"
        );
        context = canvas.getContext("webgl", context_options);
    }
    if (!context) {
        // Sigh, safari or something
        // we return nothing which will be handled by caller
        return;
    }

    const renderer = new THREE.WebGLRenderer({
        antialias: true,
        canvas: canvas,
        context: context,
        powerPreference: "high-performance",
        precision: "highp",
        alpha: true,
        logarithmicDepthBuffer: true
    });

    renderer.debug.onShaderError = on_shader_error;
    renderer.setClearColor("#ffffff");

    return renderer;
}

function set_render_size(screen, width, height) {
    const { renderer, canvas, scalefactor, winscale, px_per_unit } = screen;
    // The displayed size of the canvas, in CSS pixels - which get scaled by the device pixel ratio
    const [swidth, sheight] = [winscale * width, winscale * height];

    const real_pixel_width = Math.ceil(width * px_per_unit);
    const real_pixel_height = Math.ceil(height * px_per_unit);

    renderer._width = width;
    renderer._height = height;

    canvas.width = real_pixel_width;
    canvas.height = real_pixel_height;

    canvas.style.width = swidth + "px";
    canvas.style.height = sheight + "px";

    renderer.setViewport(0, 0, real_pixel_width, real_pixel_height);
    add_picking_target(screen);
    // A resize changes the framebuffer, so we need to redraw. Guarded because
    // set_render_size also runs once during setup, before the loop (and thus
    // request_render) exists; that initial frame is covered by start_renderloop.
    screen.request_render?.();
    return;
}

/**
 * Initialize canvas size early, before scene is fully loaded
 * This ensures layout is fixed and prevents reflow
 */
export function initialize_canvas_size(canvas, resize_to, width, height, px_per_unit, scalefactor) {
    if (!scalefactor) {
        scalefactor = window.devicePixelRatio || 1.0;
    }
    if (!px_per_unit) {
        px_per_unit = scalefactor;
    }

    const pixel_ratio = window.devicePixelRatio || 1.0;
    const winscale = scalefactor / pixel_ratio;

    let initial_width = width;
    let initial_height = height;

    // Calculate size based on resize_to setting using helper functions
    if (resize_to) {
        const resize_element = get_resize_element(canvas, resize_to);
        if (resize_element) {
            const [element_width, element_height] = get_element_size(resize_element);
            // Note: convert_to_makie_size expects Makie units for fixed sizes,
            // but here we're working with CSS pixels, so we pass width/height directly
            // and get back CSS pixel values
            [initial_width, initial_height] = convert_to_makie_size(
                element_width,
                element_height,
                width,
                height,
                resize_to,
                1.0  // Use 1.0 here since we want CSS pixels, not Makie units
            );
        }
    }

    // Set canvas CSS dimensions immediately so layout is fixed
    const swidth = winscale * initial_width;
    const sheight = winscale * initial_height;

    canvas.style.width = swidth + "px";
    canvas.style.height = sheight + "px";

    return [initial_width, initial_height];
}

export function setup_scene_init(session_id, wrapper, canvas, width, height, resize_to, px_per_unit, scalefactor, real_size, canvas_width, scene_serialized, comm, framerate, render_on_demand, done_init) {
    // A notebook cell may disappear while its module or scene snapshot loads.
    if (!wrapper || !canvas) return;
    const spinner = wrapper.querySelector('.wglmakie-spinner');
    try {
        // Calculate and apply the correct canvas size based on resize_to setting
        // This ensures the canvas has correct dimensions and layout is fixed
        // before serialization starts, preventing reflow
        let final_width = width;
        let final_height = height;

        if (resize_to) {
            const sizes = initialize_canvas_size(
                canvas,
                resize_to,
                width,
                height,
                px_per_unit,
                scalefactor
            );
            final_width = sizes[0];
            final_height = sizes[1];
        }

        // Send the real size to Julia to trigger scene resize and serialization
        real_size.notify([final_width, final_height]);

        const init_scene = (scene_data) => {
            if (!canvas.isConnected) return;
            // Resync replaces the scene graph while keeping the renderer and canvas.
            const screen = canvas.wglmakie_screen;
            const is_resync = !!(screen && screen.renderer);
            try {
                if (is_resync) {
                    const old_scene = screen.root_scene;
                    if (old_scene) {
                        delete_three_scene(old_scene);
                    }
                    const three_scene = deserialize_scene(scene_data, screen);
                    screen.root_scene = three_scene;
                    start_renderloop(three_scene);
                } else {
                    const renderer = create_scene(
                        wrapper, canvas, canvas_width, scene_data, comm, final_width, final_height,
                        framerate, render_on_demand, resize_to, px_per_unit, scalefactor
                    );
                    // The first frame is drawn — reveal it now (the spinner removal and
                    // the drawn content composite together on the next frame, so there's
                    // no blank flash).
                    spinner?.remove();
                    // Bonito frees the session once its DOM left the document. Release
                    // the WebGL context then: Julia can no longer reach the session, and
                    // waiting for the garbage collector lets Chromium evict live contexts
                    // after sixteen of them.
                    Bonito.Sessions.on_free(session_id, () => {
                        const screen = canvas.wglmakie_screen;
                        if (screen && !canvas.isConnected) dispose_screen(screen, false);
                    });
                    // Signal init-done only after the browser has actually painted that
                    // frame (two rAFs), so Julia's `wait_for_display` means "on screen".
                    requestAnimationFrame(() => requestAnimationFrame(() => done_init.notify(true)));
                }
            } catch (e) {
                Bonito.Connection.send_error("error initializing scene", e);
                if (!is_resync) {
                    done_init.notify(e);
                    spinner?.remove();
                }
                return;
            }
            // stays registered: `scene_serialized` delivers resync snapshots
        };
        if (scene_serialized.value) {
            // If scene is already serialized, initialize immediately
            init_scene(scene_serialized.value);
        } else {
            // Otherwise, wait for serialization to complete
            scene_serialized.on(init_scene);
        }
    } catch (e) {
        Bonito.Connection.send_error("error setting up scene", e);
        done_init.notify(e);
        spinner?.remove();
        return;
    }
}

function add_picking_target(screen) {
    const { picking_target, canvas } = screen;
    const [w, h] = [canvas.width, canvas.height];
    if (picking_target) {
        if (picking_target.width == w && picking_target.height == h) {
            return
        } else {
            picking_target.dispose();
        }
    }
    // BIG TODO here...
    // We should only make the picking target as big as the area we're picking
    // e.g. for just the mouse position it should be 1x1
    // Or we should just always bind the target and render to it in one pass
    // 1) One Pass:
    //      Only works on WebGL 2.0, which is still not as widely supported
    //      Also it's a bit more complicated to setup
    // 2) Only Area we pick
    //      It's currently not as easy to change the offset + area of the camera
    //      So, we'll need to make that easier first
    screen.picking_target = new THREE.WebGLRenderTarget(w, h, {
        type: THREE.FloatType,
        minFilter: THREE.NearestFilter,
        magFilter: THREE.NearestFilter,
    });
    return;
}

function create_scene(
    wrapper,
    canvas,
    canvas_width,
    scenes,
    comm,
    width,
    height,
    fps,
    render_on_demand,
    resize_to,
    px_per_unit,
    scalefactor
) {
    if (!scalefactor) {
        scalefactor = window.devicePixelRatio || 1.0;
    }
    if (!px_per_unit) {
        px_per_unit = scalefactor;
    }

    const renderer = threejs_module(canvas);

    if (!renderer) {
        // The browser refused a WebGL context (returns `null`). Show the
        // WebGL-error message and bail — continuing with an undefined renderer
        // throws `Cannot set properties of undefined (setting '_width')` in
        // set_render_size and takes down the whole page init.
        const warning = getWebGLErrorMessage();
        // wrapper.removeChild(canvas)
        wrapper.appendChild(warning);
        return;
    }

    const camera = new THREE.PerspectiveCamera(45, 1, 0, 100);
    camera.updateProjectionMatrix();
    const pixel_ratio = window.devicePixelRatio || 1.0;
    const winscale = scalefactor / pixel_ratio;

    const screen = {
        renderer,
        camera,
        fps,
        canvas,
        px_per_unit,
        scalefactor,
        winscale,
        comm,
        texture_atlas: undefined,
        // Shared across scene replacements; request_render wakes an idle loop.
        render_on_demand: render_on_demand !== false,
        requires_update: true,
        frame_count: 0,
    };
    canvas.wglmakie_screen = screen;

    add_canvas_events(screen, comm, resize_to);
    set_render_size(screen, width, height);

    const three_scene = deserialize_scene(scenes, screen);
    console.log(three_scene)
    screen.root_scene = three_scene;
    start_renderloop(three_scene);

    canvas_width.on((w_h) => {
        // `renderer.setSize` correctly updates `canvas` dimensions
        set_render_size(screen, ...w_h);
        // Setting `canvas.width/height` clears the drawing buffer. Without an
        // immediate redraw the canvas stays blank until the next renderloop
        // tick (up to ~1/fps later), which shows up as flicker / black frames
        // while continuously resizing (e.g. dragging a split-pane divider).
        // Re-render right after the resize. Deferred to a microtask so sibling
        // observable updates from the same message (notably the scene viewport,
        // which `resize!` updates alongside the canvas size) are applied first;
        // the microtask still runs before the browser paints, so no blank frame
        // reaches the screen.
        queueMicrotask(() => {
            if (screen.root_scene) {
                render_scene(screen.root_scene);
            }
        });
    });
    const gl = renderer.getContext();
    const err = gl.getError();
    if (err != gl.NO_ERROR) {
        throw new Error("WebGL error: " + wglerror(gl, err));
    }
    return renderer;
}

function set_picking_uniforms(
    scene,
    last_id,
    picking,
    picked_plots,
    plots,
    id_to_plot
) {
    scene.children.forEach((plot, index) => {
        const { material } = plot;
        const { uniforms } = material;
        if (picking) {
            uniforms.object_id.value = last_id + index;
            uniforms.picking.value = true;
            material.blending = THREE.NoBlending;
        } else {
            // clean up after picking
            uniforms.picking.value = false;
            material.blending = THREE.NormalBlending;
            // we also collect the picked/matched plots as part of the clean up
            const id = uniforms.object_id.value;
            if (id in picked_plots) {
                picked_plots[id].forEach(index => {
                    plots.push([plot, index]);
                });
                id_to_plot[id] = plot; // create mapping from id to plot at the same time
            }
        }
    });
    let next_id = last_id + scene.children.length;
    scene.scene_children.forEach((scene) => {
        next_id = set_picking_uniforms(
            scene,
            next_id,
            picking,
            picked_plots,
            plots,
            id_to_plot
        );
    });
    return next_id;
}

function decode_float_to_uint(r, g) {
    const lower = Math.round(r * 65535);
    const upper = Math.round(g * 65535);
    return (upper << 16) | lower;
}

function read_pixels(renderer, picking_target, x, y, w, h) {
    const nbytes = w * h * 4;
    const pixel_bytes = new Float32Array(nbytes);
    //read the pixel
    renderer.readRenderTargetPixels(
        picking_target,
        x, // x
        y, // y
        w, // width
        h, // height
        pixel_bytes
    );
    const result = [];
    for (let i = 0; i < pixel_bytes.length; i += 4) {
        const r = pixel_bytes[i];
        const g = pixel_bytes[i + 1];
        const b = pixel_bytes[i + 2];
        const a = pixel_bytes[i + 3];
        const id = decode_float_to_uint(r, g);
        const index = decode_float_to_uint(b, a);
        result.push([id, index]);
    }
    return result;
}

/**
 *
 * @param {*} scene
 * @param {*} x in scene unitless pixel space
 * @param {*} y in scene unitless pixel space
 * @param {*} w in scene unitless pixel space
 * @param {*} h in scene unitless pixel space
 * @returns
 */
export function pick_native(scene, _x, _y, _w, _h, apply_ppu=true) {
    const { renderer, picking_target, px_per_unit } = scene.screen;
    if (apply_ppu) {
        [_x, _y, _w, _h] = [_x, _y, _w, _h].map((x) => Math.round(x * px_per_unit));
    }
    const [x, y, w, h] = [_x, _y, _w, _h];
    // render the scene
    renderer.setRenderTarget(picking_target);
    set_picking_uniforms(scene, 1, true);
    const rendered = render_scene(scene, true);
    if (!rendered) {
        return;
    }
    renderer.setRenderTarget(null); // reset render target
    const picked_plots_array = read_pixels(
        renderer,
        picking_target,
        x,
        y,
        w,
        h
    );

    const picked_plots = {};

    picked_plots_array.forEach(([id, index]) => {
        if (!picked_plots[id]) {
            picked_plots[id] = [];
        }
        // Assuming the number of indices per plot
        // is less than ~100, linear search is fine.
        if (!picked_plots[id].includes(index)) {
            picked_plots[id].push(index);
        }
    })

    // dict of plot_uuid => primitive_index (e.g. instance id or triangle index)
    const plots = [];
    const id_to_plot = {};
    set_picking_uniforms(scene, 0, false, picked_plots, plots, id_to_plot);
    const picked_plots_matrix = picked_plots_array.map(([id, index]) => {
        const p = id_to_plot[id];
        return [p ? p.plot_uuid : null, index];
    });
    const plot_matrix = { data: picked_plots_matrix, size: [w, h] };

    return [plot_matrix, plots];
}

// For debugging the pixelbuffer
export function get_picking_buffer(scene) {
    const { renderer, picking_target } = scene.screen;
    const [w, h] = [picking_target.width, picking_target.height];
    // render the scene
    renderer.setRenderTarget(picking_target);
    set_picking_uniforms(scene, 1, true);
    const rendered = render_scene(scene, true);
    if (!rendered) {
        return;
    }
    renderer.setRenderTarget(null); // reset render target
    const picked_plots_array = read_pixels(
        renderer,
        picking_target,
        x,
        y,
        w,
        h
    );
    return {picked_plots_array, w, h};
}

export function pick_closest(scene, xy, range) {
    const { canvas, px_per_unit, renderer} = scene.screen;
    const [ width, height ] = [renderer._width, renderer._height];

    if (!(1.0 <= xy[0] <= width && 1.0 <= xy[1] <= height)) {
        return [null, 0];
    }

    const x0 = Math.max(1, Math.floor(px_per_unit * (xy[0] - range)));
    const y0 = Math.max(1, Math.floor(px_per_unit * (xy[1] - range)));
    const x1 = Math.min(canvas.width, Math.ceil(px_per_unit * (xy[0] + range)));
    const y1 = Math.min(canvas.height, Math.ceil(px_per_unit * (xy[1] + range)));

    const dx = x1 - x0;
    const dy = y1 - y0;
    const picked = pick_native(scene, x0, y0, dx, dy, false);
    if (!picked) {
        return [null, 0];
    }
    const [plot_data, _] = picked;
    const plot_matrix = plot_data.data;
    let min_dist = px_per_unit * px_per_unit * range * range;
    let selection = [null, 0];
    const x = xy[0] * px_per_unit + 1 - x0;
    const y = xy[1] * px_per_unit + 1 - y0;
    let pindex = 0;
    // read_pixels returns rows (y) of dx pixels each
    for (let j = 1; j <= dy; j++) {
        for (let i = 1; i <= dx; i++) {
            const d = Math.pow(x - i, 2) + Math.pow(y - j, 2);
            const [plot_uuid, index] = plot_matrix[pindex];
            pindex = pindex + 1;
            if (d < min_dist && plot_uuid) {
                min_dist = d;
                selection = [plot_uuid, index];
            }
        }
    }
    return selection;
}

export function pick_sorted(scene, xy, range) {
    const { canvas, px_per_unit, renderer } = scene.screen;
    const [width, height] = [renderer._width, renderer._height];

    if (!(1.0 <= xy[0] <= width && 1.0 <= xy[1] <= height)) {
        return null;
    }

    const x0 = Math.max(1, Math.floor(px_per_unit * (xy[0] - range)));
    const y0 = Math.max(1, Math.floor(px_per_unit * (xy[1] - range)));
    const x1 = Math.min(canvas.width, Math.ceil(px_per_unit * (xy[0] + range)));
    const y1 = Math.min(canvas.height, Math.ceil(px_per_unit * (xy[1] + range)));

    const dx = x1 - x0;
    const dy = y1 - y0;
    const picked = pick_native(scene, x0, y0, dx, dy, false);
    if (!picked) {
        return null;
    }
    const [plot_data, selected] = picked;
    if (selected.length == 0) {
        return null;
    }
    const plot_matrix = plot_data.data;
    const distances = selected.map((x) => 1e30);
    const x = xy[0] * px_per_unit + 1 - x0;
    const y = xy[1] * px_per_unit + 1 - y0;
    let pindex = 0;
    // read_pixels returns rows (y) of dx pixels each
    for (let j = 1; j <= dy; j++) {
        for (let i = 1; i <= dx; i++) {
            const d = Math.pow(x - i, 2) + Math.pow(y - j, 2);
            const [plot_uuid, index] = plot_matrix[pindex];
            pindex = pindex + 1;
            const plot_index = selected.findIndex(
                (x) => x[0].plot_uuid == plot_uuid && x[1] == index
            );
            if (plot_index >= 0 && d < distances[plot_index]) {
                distances[plot_index] = d;
            }
        }
    }

    const sorted_indices = Array.from(Array(distances.length).keys()).sort(
        (a, b) =>
            distances[a] < distances[b] ? -1 : (distances[b] < distances[a]) | 0
    );
    return sorted_indices.map((idx) => {
        const [plot, index] = selected[idx];
        return [plot.plot_uuid, index];
    });
}

export function pick_native_uuid(scene, x, y, w, h) {
    const picked = pick_native(scene, x, y, w, h);
    if (!picked) {
        return [];
    }
    const [_, picked_plots] = picked;
    return picked_plots.map(([p, index]) => [p.plot_uuid, index]);
}

export function pick_native_matrix(scene, x, y, w, h) {
    const picked = pick_native(scene, x, y, w, h);
    if (!picked) {
        return { data: [], size: [0, 0] };
    }
    return picked[0];
}

export function register_popup(popup, scene, plots_to_pick, callback, options = {}) {
    if (!scene || !scene.screen) {
        // scene not initialized or removed already
        return;
    }
    const { trigger = "click", range = 0 } = options;
    const { canvas } = scene.screen;

    function place(event, result) {
        if (!popup.classList.contains("show")) {
            popup.classList.add("show");
        }
        popup.style.left = event.pageX + "px";
        popup.style.top = event.pageY + "px";
        if (typeof result === "string" || result instanceof String) {
            popup.innerText = result;
        } else {
            popup.innerHTML = result;
        }
    }

    function process(event) {
        const [x, y] = events2unitless(scene.screen, event);
        if (range > 0) {
            // Other plots (axis background, grid lines) are usually closer than the
            // target, so take the closest pick that belongs to plots_to_pick
            const picks = pick_sorted(scene, [x, y], range) ?? [];
            const hit = picks.find(([uuid, _]) => plots_to_pick.has(uuid));
            if (hit) {
                place(event, callback(plot_cache[hit[0]], hit[1]));
            } else {
                popup.classList.remove("show");
            }
        } else {
            const picked = pick_native(scene, x, y, 1, 1);
            if (!picked) {
                return;
            }
            const [_, picks] = picked;
            if (picks.length == 1) {
                const [plot, index] = picks[0];
                if (plots_to_pick.has(plot.plot_uuid)) {
                    place(event, callback(plot, index));
                }
            } else {
                popup.classList.remove("show");
            }
        }
    }

    if (trigger === "hover") {
        // The popup follows the cursor, so it must not take the mouse events:
        // otherwise moving onto it fires canvas mouseleave, which hides it again.
        popup.style.pointerEvents = "none";
        let pending = null, pressed = false, scheduled = false;
        canvas.addEventListener("mousedown", () => {
            pressed = true;
            popup.classList.remove("show");
            // Registered per press, so no window listener outlives the canvas
            window.addEventListener("mouseup", () => { pressed = false; }, { once: true });
        });
        canvas.addEventListener("mouseleave", () => { pending = null; popup.classList.remove("show"); });
        canvas.addEventListener("mousemove", (e) => {
            pending = e;
            if (scheduled) return;
            scheduled = true;
            requestAnimationFrame(() => {
                scheduled = false;
                if (pending && !pressed) {
                    const ev = pending;
                    pending = null;
                    process(ev);
                }
            });
        });
    } else {
        canvas.addEventListener("mousedown", process);
    }

    canvas.addEventListener("keyup", (event) => {
        if (event.key === "Escape") {
            popup.classList.remove("show");
        }
    });
}

window.WGL = {
    deserialize_scene,
    threejs_module,
    start_renderloop,
    delete_plots,
    insert_plot,
    find_plots,
    delete_scene,
    find_scene,
    scene_cache,
    plot_cache,
    dispose_screen,
    delete_scenes,
    create_scene,
    events2unitless,
    on_next_insert,
    register_popup,
    render_scene,
    get_texture_atlas,
    get_parent_size,
    get_element_size,
    get_resize_element,
    convert_to_makie_size,
    initialize_canvas_size,
    setup_scene_init,
};

export {
    deserialize_scene,
    threejs_module,
    start_renderloop,
    delete_plots,
    insert_plot,
    find_plots,
    delete_scene,
    find_scene,
    scene_cache,
    plot_cache,
    delete_scenes,
    create_scene,
    events2unitless,
    on_next_insert,
    get_texture_atlas,
    get_parent_size,
    get_element_size,
    get_resize_element,
    convert_to_makie_size,
};
