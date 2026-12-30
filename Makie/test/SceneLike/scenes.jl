@testset "Scenes" begin
    scene = Scene()
    @test propertynames(scene) == fieldnames(Scene)
    @testset "getproperty(scene, :$field)" for field in fieldnames(Scene)
        @test getproperty(scene, field) !== missing # well, just don't error
    end
    @test theme(nothing, :nonexistent, default = 1) == 1
    @test theme(scene, :nonexistent, default = 1) == 1

    parent = Scene(subtheme = Theme())
    @test isempty(parent.theme.subtheme)
    child = with_theme(subtheme = Theme(a = 1)) do
        Scene(parent)
    end
    @test haskey(child.theme.subtheme, :a)
    @test isempty(parent.theme.subtheme)
end

@testset "Lighting" begin
    @testset "Shading default" begin
        # Based on number of lights
        lights = Makie.AbstractLight[]
        scene = Scene(lights = lights)
        @test scene.compute.lighting_mode[] == FastShading # Should this be NoShading?

        # shading mode should be constant after the first get_shading_mode() call
        # (Which should happen when the first renderobject is created)
        push!(lights, PointLight(RGBf(0.1, 0.1, 0.1), Point3f(0)))
        @test scene.compute.lighting_mode[] == FastShading

        scene = Scene(lights = lights)
        @test scene.compute.lighting_mode[] == MultiLightShading

        lights = Makie.AbstractLight[]
        push!(lights, AmbientLight(RGBf(0.1, 0.1, 0.1)))
        scene = Scene(lights = lights)
        @test scene.compute.lighting_mode[] == FastShading

        push!(lights, DirectionalLight(RGBf(0.1, 0.1, 0.1), Vec3f(1)))
        scene = Scene(lights = lights)
        @test scene.compute.lighting_mode[] == FastShading

        push!(lights, PointLight(RGBf(0.1, 0.1, 0.1), Point3f(0)))
        scene = Scene(lights = lights)
        @test scene.compute.lighting_mode[] == MultiLightShading

        # Based on light types
        lights = [SpotLight(RGBf(0.1, 0.1, 0.1), Point3f(0), Vec3f(1), Vec2f(0.2, 0.3))]
        scene = Scene(lights = lights)
        @test scene.compute.lighting_mode[] == MultiLightShading

        lights = [EnvironmentLight(1.0, rand(2, 2))]
        scene = Scene(lights = lights)
        @test scene.compute.lighting_mode[] == FastShading # only affects RPRMakie so skipped here

        lights = [PointLight(RGBf(0.1, 0.1, 0.1), Point3f(0))]
        scene = Scene(lights = lights)
        @test scene.compute.lighting_mode[] == MultiLightShading

        lights = [PointLight(RGBf(0.1, 0.1, 0.1), Point3f(0), Vec2f(0.1, 0.2))]
        scene = Scene(lights = lights)
        @test scene.compute.lighting_mode[] == MultiLightShading
    end

    @testset "Helper functions" begin
        f, a, p = scatter(rand(Point3f, 10))
        @test length(get_lights(a)) == 1

        set_ambient_light!(a, RGBf(0, 0, 1))
        @test a.scene.compute[:ambient_color][] == RGBf(0, 0, 01)

        @test get_lights(a)[1].color != RGBf(1, 0, 0)
        set_directional_light!(a, color = RGBf(1, 0, 0))
        @test get_lights(a)[1].color == RGBf(1, 0, 0)

        @test get_lights(a)[1].camera_relative != false
        set_directional_light!(a, camera_relative = false)
        @test get_lights(a)[1].camera_relative == false

        @test get_lights(a)[1].direction != Vec3f(1, 0, 0)
        set_directional_light!(a, direction = Vec3f(1, 0, 0))
        @test get_lights(a)[1].direction == Vec3f(1, 0, 0)

        @test a.scene.compute.shading[] == Makie.automatic
        set_shading_algorithm!(a, MultiLightShading)
        @test a.scene.compute.shading[] == MultiLightShading
        @test_throws ErrorException set_directional_light!(a, color = RGBf(0, 0, 1))

        set_shading_algorithm!(a, FastShading)
        @test a.scene.compute.shading[] == FastShading
        @test set_directional_light!(a, color = RGBf(0, 0, 1)) === nothing

        set_shading_algorithm!(a, Makie.automatic)

        set_lights!(a, [])
        @test length(get_lights(a)) == 0

        @test_throws ErrorException set_directional_light!(a, color = RGBf(0, 0, 1))

        push_light!(a, PointLight(RGBf(1, 0, 0), Point3f(0)))
        @test get_lights(a) == [PointLight(RGBf(1, 0, 0), Point3f(0))]

        push_light!(a, PointLight(RGBf(0, 1, 0), Point3f(0)))
        push_light!(a, PointLight(RGBf(0, 0, 1), Point3f(0)))
        @test get_lights(a) == [PointLight(RGBf(1, 0, 0), Point3f(0)), PointLight(RGBf(0, 1, 0), Point3f(0)), PointLight(RGBf(0, 0, 1), Point3f(0))]

        set_light!(a, 2, DirectionalLight(RGBf(1, 1, 1), Vec3f(1, 0, 0)))
        @test get_lights(a) == [PointLight(RGBf(1, 0, 0), Point3f(0)), DirectionalLight(RGBf(1, 1, 1), Vec3f(1, 0, 0)), PointLight(RGBf(0, 0, 1), Point3f(0))]

        @test_throws ErrorException set_directional_light!(a, color = RGBf(0, 0, 1))
        @test_throws BoundsError set_light!(a, 10, color = RGBf(0, 0, 1))

        set_lights!(a, [PointLight(RGBf(1, 1, 0), Vec3f(1))])
        @test get_lights(a) == [PointLight(RGBf(1, 1, 0), Vec3f(1))]

        @test_throws ErrorException set_directional_light!(a, color = RGBf(0, 0, 1))
    end
end

@testset "effective_clip" begin
    root = Scene(size = (800, 600))
    child = Scene(root; viewport = Observable(Recti(100, 100, 200, 200)))
    grandchild = Scene(child; viewport = Observable(Recti(150, 150, 400, 400)))

    @test Makie.effective_clip(root) == Recti(0, 0, 800, 600)
    @test Makie.effective_clip(child) == Recti(100, 100, 200, 200)
    # clipped by the parent, not just by its own (larger) viewport
    @test Makie.effective_clip(grandchild) == Recti(150, 150, 150, 150)

    # A viewport with negative widths (as the layout produces on the first frame
    # of a window that hasn't been resized yet) makes `intersect` return the
    # empty-`Rect` sentinel, whose `typemax` origin overflows the
    # `round(Int, px_per_unit * origin)` the backends do.
    tiny = Scene(size = (10, 28))
    degenerate = Scene(tiny; viewport = Observable(Recti(14, 14, 1, -32)))
    clip = Makie.effective_clip(degenerate)
    @test widths(clip) == Vec2i(0, 0)                       # draws nothing
    @test all(abs.(minimum(clip)) .< 2^31)                  # and stays in range
end

@testset "Transformation parent listeners" begin
    nlisteners(t) = length(Observables.listeners(t.model)) + length(Observables.listeners(t.transform_func))
    parent = Scene()
    n = nlisteners(parent.transformation)

    delete!(Scene(parent))
    @test nlisteners(parent.transformation) == n
    # a transformation made by the user is released with the scene or plot holding it
    delete!(Scene(parent; transformation = Transformation(parent)))
    @test nlisteners(parent.transformation) == n
    p = scatter!(parent, rand(Point2f, 3); transformation = Transformation(parent))
    delete!(parent, p)
    @test nlisteners(parent.transformation) == n

    # connecting again replaces the listeners on the previous parent
    t = Transformation()
    connect!(parent.transformation, t)
    connect!(parent.transformation, t)
    @test nlisteners(parent.transformation) == n + 2
    other = Scene()
    connect!(other.transformation, t)
    @test nlisteners(parent.transformation) == n
    translate!(other, 1, 2, 3)
    translate!(parent, 4, 5, 6)
    @test t.parent_model[] == Makie.translationmatrix(Vec3d(1, 2, 3))

    # `empty!` removes the scene from its parent, and with it the listeners on the parent
    child = Scene(parent)
    @test nlisteners(parent.transformation) == n + 2
    empty!(child)
    @test nlisteners(parent.transformation) == n
end

@testset "onplot" begin
    scene = Scene()
    p = scatter!(scene, rand(10))
    @test scene.onplot[] == Set(scene.plots)
    p2 = scatterlines!(scene, rand(10))
    @test scene.onplot[] == Set(scene.plots)
    delete!(scene, p)
    @test scene.onplot[] == Set(scene.plots)
    p3 = lines!(scene, rand(10))
    @test scene.onplot[] == Set(scene.plots)
    buffer = []
    on(x -> push!(buffer, nothing), scene.onplot)
    Makie.free(scene)
    @test length(buffer) == 1
end

@testset "Deleting plots disconnects them from the scene graph" begin
    # Plots, including the children of recipes, register edges on scene nodes
    # like the camera matrices. Deleting a plot needs to remove all of them.
    n_dependents(scene) = sum(values(scene.compute.outputs)) do node
        return Makie.ComputePipeline.hasparent(node) ? length(node.parent.dependents) : 0
    end
    scene = Scene()
    n_empty = n_dependents(scene)
    scatter!(scene, rand(10))
    n_scatter = n_dependents(scene)
    p2 = scatterlines!(scene, rand(10))
    p3 = barplot!(scene, 1:3, rand(3))
    delete!(scene, p2)
    delete!(scene, p3)
    @test n_dependents(scene) == n_scatter
    scatterlines!(scene, rand(10))
    empty!(scene)
    @test n_dependents(scene) == n_empty
end

@testset "Broken figures can be cleaned up" begin
    function broken_figure()
        f = Figure()
        ax = Axis(f[1, 1])
        linkaxes!(ax, Axis(f[1, 2]))
        scatter!(ax, 1:3)
        # not a valid text, so neither the label nor the layout can be computed
        @test_throws ResolveException ax.xlabel = 1 => 2
        return f, ax
    end

    f, ax = broken_figure()
    delete!(ax)
    @test length(f.content) == 1
    Makie.update_state_before_display!(f)

    f, ax = broken_figure()
    empty!(f)
    @test isempty(f.content)
    @test isempty(f.scene.children)

    f, ax = broken_figure()
    Makie.free(f.scene) # called by the finalizer
    @test isempty(f.scene.children)
end

@testset "Dropped scenes are garbage collected" begin
    dropped() = (scene = Scene(); p = scatter!(scene, rand(Point2f, 10)); (WeakRef(scene), WeakRef(p)))
    scene, plot = Base.invokelatest(dropped)    # not inlined: nothing of it stays rooted in this frame
    GC.gc(true); GC.gc(true)
    @test scene.value === nothing
    @test plot.value === nothing
end

@testset "Scene frame transforms and clips" begin
    root = Scene(size = (400, 400))
    pane = Scene(root; viewport = Rect2i(100, 100, 200, 200), frame_transform = Makie.frame_translation(Vec2f(50, 0)))
    child = Scene(pane; viewport = Rect2i(100, 100, 100, 100))
    unclipped = Scene(pane; viewport = Rect2i(100, 100, 100, 100), clip = nothing)
    circle = Scene(root; viewport = Rect2i(0, 0, 100, 100), clip = Circle(Point2f(50, 50), 40.0f0))
    polygon = Scene(root; viewport = Rect2i(0, 0, 100, 100), clip = Point2f[(0, 0), (80, 0), (0, 80)])

    @testset "effective_clip" begin
        @test Makie.effective_clip(pane) == Rect2i(149, 99, 202, 202)
        @test Makie.effective_clip(child) == Rect2i(149, 99, 102, 102)
        @test Makie.effective_clip(unclipped) == Makie.effective_clip(pane)
        @test Makie.effective_clip(circle) == Rect2i(9, 9, 82, 82)
    end

    @testset "needs_group" begin
        @test !Makie.needs_group(root)
        @test !Makie.needs_group(unclipped)
        @test Makie.needs_group(pane)
        @test Makie.needs_group(circle)
        @test Makie.needs_group(Scene(root; alpha = 0.5))
        @test !Makie.needs_group(Scene(root; clip = Rect2f(10, 10, 20, 20)))
        @test Makie.needs_group(Scene(root; clip = Rect2f(10.5, 10, 20, 20)))
    end

    @testset "mouse" begin
        events(root).mouseposition[] = (160.0, 110.0)
        @test Makie.mouseposition_px(child) ≈ Point2f(10, 10)
        @test is_mouseinside(child)
        events(root).mouseposition[] = (110.0, 110.0)
        @test !is_mouseinside(child)
        events(root).mouseposition[] = (300.0, 250.0)
        @test is_mouseinside(unclipped)
        @test !is_mouseinside(unclipped; clip = false)
        events(root).mouseposition[] = (120.0, 150.0)
        @test !is_mouseinside(unclipped)

        events(root).mouseposition[] = (50.0, 50.0)
        @test is_mouseinside(circle)
        @test !is_mouseinside(polygon)
        events(root).mouseposition[] = (15.0, 15.0)
        @test !is_mouseinside(circle)
        @test is_mouseinside(polygon)
    end

    @testset "attributes follow observables" begin
        alpha = Observable(0.25)
        scene = Scene(root; alpha)
        alpha[] = 0.75
        @test scene.alpha[] === 0.75f0
    end
end
