@testset "Scene redraw and listener disposal" begin
    checks = Bonito.evaljs_value(
        edisplay.browserdisplay.handler.session, js"""
        (() => {
            const Observable = Object.values(WGL.scene_cache)[0].viewport.constructor;
            const observable = value => new Observable("test-redraw", value);
            const identity = [1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1];
            let redraws = 0;
            const data = {
                uuid: "test-scene-redraw", viewport: observable([0,0,4,4]),
                backgroundcolor: observable("#ffffff"), backgroundcolor_alpha: observable(1),
                clearscene: observable(true), visible: observable(true),
                camera: observable([identity, identity, [4,4], [0,0,1]]),
                camera_relative_light: observable(false), light_direction: observable([0,0,-1]),
                ambient: observable([0,0,0]), light_color: observable([1,1,1]),
                frame_transform: observable([1,0,0, 0,1,0, 0,0,1]),
                clip: observable({kind: "viewport"}), alpha: observable(1),
                plots: [], children: []
            };
            const screen = {canvas: document.createElement("canvas"), request_render: () => redraws++};
            const scene = WGL.deserialize_scene(data, screen);
            redraws = 0;
            const keys = ["viewport", "backgroundcolor", "backgroundcolor_alpha", "clearscene",
                "visible", "light_direction", "ambient", "light_color",
                "frame_transform", "clip", "alpha"];
            for (const key of keys) data[key].notify(data[key].value, true);
            const checks = [redraws === keys.length];
            WGL.delete_scene(data.uuid);
            const before = redraws;
            for (const key of keys) data[key].notify(data[key].value, true);
            checks.push(redraws === before && scene.disposed);
            return checks;
        })()
        """
    )
    @test checks == [true, true]
end

@testset "Removed notebook output skips delayed initialization" begin
    checks = run(
        edisplay.window, """
        (() => {
            WGL.setup_scene_init('removed-output', null, null);
            const Observable = Object.values(WGL.scene_cache)[0].viewport.constructor;
            const snapshot = new Observable('removed-output', null);
            const wrapper = document.createElement('div');
            const canvas = document.createElement('canvas');
            wrapper.appendChild(canvas);
            document.body.appendChild(wrapper);
            let sizes = 0;
            let initialized = 0;
            WGL.setup_scene_init('removed-output', wrapper, canvas, 4, 4, false, 1, 1,
                {notify: () => sizes++}, null, snapshot, null, 30, true,
                {notify: () => initialized++});
            wrapper.remove();
            snapshot.notify({});
            return [sizes === 1, initialized === 0, !canvas.wglmakie_screen];
        })()
        """
    )
    @test checks == [true, true, true]
end

@testset "Render on demand wakes after updates" begin
    scene = Scene(size = (200, 160), backgroundcolor = :white)
    plot = scatter!(scene, Point2f[(0, 0), (1, 1)]; color = :red)
    try
        display(edisplay, App(scene))
        screen_js = "WGL.find_scene('$(WGLMakie.js_uuid(scene))')?.screen"
        @test Bonito.wait_for(; timeout = 20) do
            run(edisplay.window, "Boolean($screen_js?.frame_count)")
        end == :success
        @test run(edisplay.window, "$screen_js.render_on_demand")
        @test Bonito.wait_for(; timeout = 10) do
            run(edisplay.window, "$screen_js.requires_update === false")
        end == :success
        sleep(0.2)
        frames = run(edisplay.window, "$screen_js.frame_count")
        sleep(0.2)
        @test run(edisplay.window, "$screen_js.frame_count") == frames

        scene.backgroundcolor[] = RGBAf(0, 0, 0, 1)
        @test Bonito.wait_for(; timeout = 10) do
            run(edisplay.window, "$screen_js.frame_count > $frames")
        end == :success
        frames = run(edisplay.window, "$screen_js.frame_count")
        plot.color = :blue
        @test Bonito.wait_for(; timeout = 10) do
            run(edisplay.window, "$screen_js.frame_count > $frames")
        end == :success
    finally
        display(edisplay, App(nothing))
    end
end

@testset "Ancestor viewports clip rendering and picking" begin
    root = Scene(size = (200, 200), backgroundcolor = :white)
    parent = Scene(root, Recti(40, 40, 90, 90))
    child = Scene(parent, Recti(100, 100, 60, 60); camera = campixel!)
    plot = mesh!(child, Rect2f(0, 0, 60, 60); color = :red, shading = NoShading)
    try
        display(edisplay, App(root))
        screen = Makie.getscreen(root, WGLMakie)
        @test Bonito.wait_for(() -> isready(screen.plot_initialized); timeout = 20) == :success
        root_id = WGLMakie.js_uuid(root)
        child_id = WGLMakie.js_uuid(child)
        plot_id = WGLMakie.js_uuid(plot)
        function check(x, y)
            return Bonito.evaljs_value(
                screen.session, js"""
                $(WGLMakie.WGL).then(WGL => {
                    const root = WGL.find_scene($root_id);
                    const child = WGL.find_scene($child_id);
                    const { renderer, px_per_unit } = root.screen;
                    WGL.render_scene(root);
                    const gl = renderer.getContext();
                    const color = new Uint8Array(4);
                    gl.readPixels(Math.round($x * px_per_unit), Math.round($y * px_per_unit),
                        1, 1, gl.RGBA, gl.UNSIGNED_BYTE, color);
                    const picked = WGL.pick_native(child, $x, $y, 1, 1)[0].data[0][0];
                    return [color[0] > 200 && color[1] < 30, picked === $plot_id];
                })
                """
            )
        end
        @test check(115, 115) == [true, true]
        @test check(145, 145) == [false, false]

        parent.viewport[] = Recti(40, 40, 115, 115)
        @test Bonito.wait_for(() -> check(145, 145) == [true, true]; timeout = 10) == :success
        parent.visible[] = false
        @test Bonito.wait_for(() -> check(115, 115) == [false, false]; timeout = 10) == :success
    finally
        display(edisplay, App(nothing))
    end
end

@testset "Scene group picking" begin
    full = Rect2f(0, 0, 100, 100)
    solid!(scene, rect, color) = mesh!(scene, rect; color, shading = NoShading)
    root = Scene(; size = (100, 100), camera = campixel!, clear = true, backgroundcolor = :white)
    behind = solid!(root, full, :green)
    clipped = Scene(root; camera = campixel!, clip = Circle(Point2f(0, 0), 70.0f0))
    inside = solid!(Scene(clipped; camera = campixel!, alpha = 0.5), full, :red)
    rotate_half = Makie.frame_rotation(pi, Point2f(50, 50))
    rotated = Scene(root; camera = campixel!, viewport = Rect2i(0, 0, 20, 20), frame_transform = rotate_half)
    moved = solid!(rotated, full, :blue)
    colorbuffer(root; px_per_unit = 1)
    @test pick(root, Point2f(40, 40))[1] === inside
    @test pick(root, Point2f(60, 60))[1] === behind
    @test pick(root, Point2f(90, 90))[1] === moved
end
