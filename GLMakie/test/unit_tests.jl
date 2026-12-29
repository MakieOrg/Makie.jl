using Makie: getscreen, N0f8, RGBA

function project_sp(scene, point)
    point_px = Makie.project(scene, point)
    offset = Point2f(minimum(viewport(scene)[]))
    return point_px .+ offset
end

is_freed(x::GLMakie.GLAbstraction.TextureBuffer) = x.texture.id == 0 && x.buffer.id == 0
is_freed(x::GLMakie.GPUArray) = x.id == 0

@testset "shader cache" begin
    GLMakie.closeall()
    screen = display(GLMakie.Screen(visible = false), Figure())
    cache = screen.shader_cache
    # Postprocessing shaders
    @test length(cache.shader_cache) == 4
    @test length(cache.template_cache) == 4
    @test length(cache.program_cache) == 3

    # Just Axis adds...
    # f = Figure();
    # a = Axis(f[1, 1])
    # display(screen, f)
    Ns = 18
    Np = 7

    # Shaders for scatter + linesegments + poly etc (axis)
    display(screen, scatter(1:4))
    @test length(cache.shader_cache) == Ns
    @test length(cache.template_cache) == Ns
    @test length(cache.program_cache) == Np + 1

    # No new shaders should be added:
    display(screen, scatter(1:4))
    @test length(cache.shader_cache) == Ns
    @test length(cache.template_cache) == Ns
    @test length(cache.program_cache) == Np + 1

    # Same for linesegments
    display(screen, linesegments(1:4))
    @test length(cache.shader_cache) == Ns
    @test length(cache.template_cache) == Ns
    @test length(cache.program_cache) == Np + 1

    # heatmap hasn't been compiled so one new program should be added
    display(screen, heatmap([1, 2, 2.5, 3], [1, 2, 2.5, 3], rand(4, 4)))
    @test length(cache.shader_cache) == Ns + 2
    @test length(cache.template_cache) == Ns + 2
    @test length(cache.program_cache) == Np + 2

    # For second time no new shaders should be added
    figure, axis, plot = heatmap([1, 2, 2.5, 3], [1, 2, 2.5, 3], rand(4, 4))
    display(screen, figure)
    @test length(cache.shader_cache) == Ns + 2
    @test length(cache.template_cache) == Ns + 2
    @test length(cache.program_cache) == Np + 2

    # Rectangle selection compiles its program only when first used.
    zoom = axis.interactions[:rectanglezoom][2]
    @test !zoom.mesh_initialized
    Makie.initialize_selection_mesh!(zoom, axis)
    @test length(cache.program_cache) == Np + 3
    Makie.initialize_selection_mesh!(zoom, axis)
    @test length(cache.program_cache) == Np + 3
end

# @testset "Changing mesh and surface strokes" begin
#     for plot_mesh in (true, false)
#         scene = Scene(size = (200, 200), camera = campixel!)
#         plot = if plot_mesh
#             mesh!(scene, Rect2f(20, 20, 160, 160); color = :red, shading = NoShading)
#         else
#             surface!(
#                 scene, range(20, 180, length = 3), range(20, 180, length = 3), zeros(3, 3);
#                 color = :red, shading = NoShading, strokeedges = :all
#             )
#         end
#         plain = copy(colorbuffer(scene))
#         plot.strokewidth[] = 8
#         stroked = copy(colorbuffer(scene))
#         @test plain != stroked
#         plot.strokewidth[] = 0
#         @test colorbuffer(scene) == plain
#         plot.strokewidth[] = 8
#         @test colorbuffer(scene) == stroked
#     end
#     GLMakie.closeall()
# end

@testset "unit tests" begin
    GLMakie.closeall()
    @testset "Window handling" begin
        # Without previous windows/figures everything should be empty/unassigned
        @test isempty(GLMakie.ALL_SCREENS)
        @test isempty(GLMakie.SCREEN_REUSE_POOL)
        @test isempty(GLMakie.SINGLETON_SCREEN)

        # A raw screen should be tracked in GLFW_WINDOWS
        screen = GLMakie.Screen(resolution = (100, 100), visible = false)
        @test isopen(screen)
        @test GLMakie.ALL_SCREENS == Set([screen])
        @test isempty(GLMakie.SCREEN_REUSE_POOL)
        @test isempty(GLMakie.SINGLETON_SCREEN)

        # A displayed figure should create a singleton screen and leave other
        # screens untouched
        fig, ax, splot = scatter(1:4)
        screen2 = display(fig)
        @test screen !== screen2
        @test GLMakie.ALL_SCREENS == Set([screen, screen2])
        @test GLMakie.SINGLETON_SCREEN == [screen2]
        @test isempty(GLMakie.SCREEN_REUSE_POOL)

        # TODO overload getscreen for figure
        @test getscreen(ax.scene) === screen2

        # closing screens should just free it and put it in SCREEN_REUSE_POOL
        close(screen)
        @test !isopen(screen) && isopen(screen2)
        @test GLMakie.ALL_SCREENS == Set([screen, screen2])
        @test GLMakie.SINGLETON_SCREEN == [screen2]
        @test length(GLMakie.SCREEN_REUSE_POOL) == 1

        close(screen2)
        @test !isopen(screen) && !isopen(screen2)
        @test GLMakie.SINGLETON_SCREEN == [screen2]
        @test GLMakie.SCREEN_REUSE_POOL == Set([screen])
        @test GLMakie.ALL_SCREENS == Set([screen, screen2])

        # assure we correctly close screen and remove it from plot
        @test getscreen(ax.scene) === nothing
        @test !events(ax.scene).window_open[]
        # Because of on(scene.events.window_open) in scene, we need to free all scenes first
        # to have 0 listeners
        empty!(fig)
        @test isempty(events(ax.scene).window_open.listeners)

        # Test singleton screen replacement
        fig, ax, p = scatter(1:4)
        screen = display(fig)
        ptr = deepcopy(screen.glscreen.handle)
        @test isopen(screen) && (screen === GLMakie.SINGLETON_SCREEN[1])
        fig2, ax2, p2 = scatter(4:-1:1)
        screen2 = display(fig2)
        @test isopen(screen2) && (screen2 === GLMakie.SINGLETON_SCREEN[])
        @test screen === screen2
        @test screen2.glscreen.handle == ptr
        close(screen2)
    end

    @testset "Pick a plot element or plot elements inside a rectangle" begin
        N = 100000
        fig, ax, splot = scatter(1:N, 1:N)
        limits!(ax, 99990, 100000, 99990, 100000)
        screen = display(GLMakie.Screen(visible = false), fig)
        # we don't really need the color buffer here, but this should be the best way right now to really
        # force a full render to happen
        GLMakie.Makie.colorbuffer(screen)
        # test for pick a single data point (with idx > 65535)
        point_px = project_sp(ax.scene, Point2f(N - 1, N - 1))
        plot, idx = pick(ax.scene, point_px)
        @test idx == N - 1

        # test for pick a rectangle of data points (also with some indices > 65535)
        rect = Rect2f(99990.5, 99990.5, 8, 8)
        origin_px = project_sp(ax.scene, Point(origin(rect)))
        tip_px = project_sp(ax.scene, Point(origin(rect) .+ widths(rect)))
        rect_px = Rect2i(round.(origin_px), round.(tip_px .- origin_px))
        picks = unique(pick(ax.scene, rect_px))

        # objects returned in plot_idx should be either grid lines (i.e. LineSegments) or Scatter points
        # Note: if Axis uses clear instead of a poly we get a nothing pick over a mesh pick
        @test all(pi -> pi[1] isa Union{LineSegments, Scatter, Makie.Mesh, Nothing}, picks)
        # scatter points should have indices equal to those in 99991:99998
        scatter_plot_idx = filter(pi -> pi[1] isa Scatter, picks)
        @test Set(last.(scatter_plot_idx)) == Set(99991:99998)
        GLMakie.destroy!(screen)
    end
end

@testset "empty!(fig)" begin
    GLMakie.closeall()
    fig = Figure()
    ax = Axis(fig[1, 1])
    heatmap!(ax, rand(4, 4))
    lines!(ax, 1:5, rand(5); linewidth = 3)
    text!(ax, [Point2f(2)], text = ["hi"])
    screen = display(GLMakie.Screen(visible = false), fig)
    empty!(fig)
    @test screen in fig.scene.current_screens
    @test length(fig.scene.current_screens) == 1
    @testset "all got freed" begin
        for glscene in screen.render_context.scenes
            for robj in glscene.renderobjects
                for (k, v) in robj.uniforms
                    if v isa GLMakie.GPUArray
                        @test is_freed(v)
                    end
                end
                for inst in values(robj.variants)
                    @test inst.vertexarray.id == 0
                end
            end
        end
    end
    ax = Axis(fig[1, 1])
    heatmap!(ax, rand(4, 4))
    lines!(ax, 1:5, rand(5); linewidth = 3)
    text!(ax, [Point2f(2)], text = ["hi"])
    @testset "no freed object after replotting" begin
        for glscene in screen.render_context.scenes
            for robj in glscene.renderobjects
                for (k, v) in robj.uniforms
                    if v isa GLMakie.GPUArray
                        @test !is_freed(v)
                    end
                end
                for inst in values(robj.variants)
                    @test inst.vertexarray.id != 0
                end
            end
        end
    end
    close(screen)
    @test isempty(screen.render_context)
end

@testset "empty!(ax)" begin
    GLMakie.closeall()
    fig = Figure()
    ax = Axis(fig[1, 1])
    hmp = heatmap!(ax, rand(4, 4))
    lp = lines!(ax, 1:5, rand(5); linewidth = 3)
    tp = text!(ax, [Point2f(2)], text = ["hi"])
    screen = display(GLMakie.Screen(visible = false), fig)

    @test ax.scene.plots == [hmp, lp, tp]

    robjs = map(x -> x.gl_renderobject[], [hmp, lp, tp.plots[1], tp.plots[2].plots...])

    empty!(ax)

    tex_atlas = GLMakie.get_texture!(screen.glscreen, GLMakie.gl_texture_atlas())
    for robj in robjs
        for (k, v) in robj.uniforms
            if (v isa GLMakie.GPUArray) && (v !== tex_atlas)
                @test is_freed(v)
            end
        end
        for inst in values(robj.variants)
            @test inst.vertexarray.id == 0
        end
    end

    heatmap!(ax, rand(4, 4))
    lines!(ax, 1:5, rand(5); linewidth = 3)
    text!(ax, [Point2f(2)], text = ["hi"])
    @testset "no freed object after replotting" begin
        for glscene in screen.render_context.scenes
            for robj in glscene.renderobjects
                for (k, v) in robj.uniforms
                    if v isa GLMakie.GPUArray
                        @test !is_freed(v)
                    end
                end
                for inst in values(robj.variants)
                    @test inst.vertexarray.id != 0
                end
            end
        end
    end
    close(screen)
    @test isempty(screen.render_context)
end

@testset "closing" begin
    # Closing let to multiple errors/segfaults because of incorrect clean ups:
    # https://github.com/MakieOrg/Makie.jl/issues/2371
    @testset "closing and redisplaying" begin
        GLMakie.closeall()
        fig = Figure()
        ax = Axis(fig[1, 1]) # only happens with axis
        # lines!(ax, 1:5, rand(5); linewidth=5) # but doesn't need a plot
        screen = display(GLMakie.Screen(visible = false), fig)
        GLMakie.closeall()
        display(GLMakie.Screen(visible = false), fig)
        @test true # test for no errors for now
    end

    @testset "closing and redisplaying + resizing" begin
        GLMakie.closeall()
        fig = Figure()
        ax = Axis(fig[1, 1]) # only happens with axis
        screen = display(GLMakie.Screen(visible = false), fig)
        close(screen)
        screen = display(GLMakie.Screen(visible = false), fig)
        resize!(fig, 800, 601)
        @test true # test for no errors for now
        # GLMakie.destroy!(screen)
    end
end

@testset "destroying singleton screen" begin
    screen = display(GLMakie.Screen(visible = false), scatter(1:4))
    GLMakie.destroy!(screen)
    screen = display(GLMakie.Screen(visible = false), scatter(1:4))
    @test isopen(screen) # shouldn't run into double closing a destroyed window
    GLMakie.destroy!(screen)
end

@testset "adding a scene while another screen's context is current" begin
    fig = Figure()
    Label(fig[1, 1], "a")
    screen = display(GLMakie.Screen(visible = false), fig)
    other = display(GLMakie.Screen(visible = false), scatter(1:4))
    colorbuffer(other) # leaves `other`'s context current
    scenes = length(screen.render_context.scenes)
    Label(fig[2, 1], "b") # its scene gets inserted into `screen`
    @test length(screen.render_context.scenes) > scenes
    @test colorbuffer(screen) isa AbstractMatrix
    close(other)
    close(screen)
end

@testset "a scene the screen cannot take leaves scene tree and screen as they were" begin
    fig = Figure()
    first_label = Label(fig[1, 1], "a")
    Label(fig[2, 1], "b")
    screen = display(GLMakie.Screen(visible = false), fig)
    ctx = screen.render_context
    parent = first_label.blockscene # not last in render order: an insertion shifts later scenes
    state() = (
        length(ctx.scenes), sort!(collect(values(ctx.scene_to_gl_scene))),
        length(parent.children), length(Makie.Observables.listeners(parent.visible)),
    )
    before = state()

    graph = Makie.default_render_graph()
    popfirst!(graph.stages) # without its InputStage, no render plan can be built for the scene
    @test_throws "must start with an `InputStage" Scene(parent; render_graph = graph)
    @test state() == before

    Scene(parent)
    @test length(ctx.scenes) == before[1] + 1
    @test colorbuffer(screen) isa AbstractMatrix
    close(screen)
    @test !isopen(screen)
end

@testset "stresstest multi displays" begin
    GLMakie.closeall()
    set_theme!()
    screens = map(1:10) do i
        fig = Figure(size = (500, 500))
        rng = Random.MersenneTwister(0)
        ax, pl = image(fig[1, 1], 0 .. 1, 0 .. 1, rand(rng, 1000, 1000))
        scatter!(ax, rand(rng, Point2f, 1000), color = :red)
        lines!(ax, rand(rng, Point2f, 1000), transparency = true)

        ax3d, pl = mesh(fig[1, 2], Sphere(Point3f(0), 1))
        meshscatter!(ax3d, rand(rng, Point3f, 100), color = :red)

        heatmap(fig[2, 1], rand(rng, 100, 100))
        surface(fig[2, 2], 0 .. 1, 0 .. 1, rand(rng, 1000, 1000) ./ 2)

        display(GLMakie.Screen(visible = false, scalefactor = 1), fig)
    end

    images = map(Makie.colorbuffer, screens)
    @test all(x -> x ≈ first(images), images)

    @test Base.summarysize(screens) / 10^6 > 60 # TODO: greater? What's the point of that?
    foreach(close, screens)

    for screen in screens
        @test !isopen(screen)

        @test isempty(screen.cache2plot)
        @test isempty(screen.render_context)

        @test isempty(screen.window_open.listeners)
        @test isempty(screen.render_tick.listeners)
        @test isempty(screen.px_per_unit.listeners)
        @test isempty(screen.scalefactor.listeners)

        @test screen.scene === nothing
        @test screen.rendertask === nothing
        @test (Base.summarysize(screen) / 10^6) < 1.45
    end
    # All should go to pool after close
    @test all(x -> x in GLMakie.SCREEN_REUSE_POOL, screens)

    GLMakie.closeall()
    # now every screen should be gone
    @test isempty(GLMakie.SCREEN_REUSE_POOL)
end

@testset "HiDPI displays" begin
    import FileIO: @format_str, File, load
    set_theme!()
    GLMakie.closeall()

    W, H = 400, 400
    N = 51
    x = collect(range(0.0, 2π, length = N))
    y = sin.(x)
    fig, ax, pl = scatter(x, y, figure = (; size = (W, H)))
    hidedecorations!(ax)

    # On OSX, the native window size has an underlying scale factor that we need to account
    # for when interpreting native window sizes with respect to the desired figure size
    # and desired scaling factor.
    function scaled(screen::GLMakie.Screen, dims::Tuple{Vararg{Int}})
        sf = screen.scalefactor[] / (Sys.isapple() ? GLMakie.scale_factor(screen.glscreen) : 1)
        return round.(Int, dims .* sf)
    end

    screen = display(GLMakie.Screen(visible = true, scalefactor = 2), fig)
    @test screen.scalefactor[] === 2.0f0
    @test screen.px_per_unit[] === 2.0f0  # inherited from scale factor
    @test size(screen.framebuffer_manager) == (2W, 2H)
    @test GLMakie.window_size(screen.glscreen) == scaled(screen, (W, H))

    # check that picking works through the resized GL buffers
    GLMakie.Makie.colorbuffer(screen)  # force render
    # - point pick
    point_px = project_sp(ax.scene, Point2f(x[end ÷ 2], y[end ÷ 2]))
    elem, idx = pick(ax.scene, point_px)
    @test elem === pl
    @test idx == length(x) ÷ 2
    # - area pick
    bottom_px = project_sp(ax.scene, Point2f(π, -1))
    right_px = project_sp(ax.scene, Point2f(2π, 0))
    quadrant = Rect2i(round.(bottom_px)..., round.(right_px - bottom_px)...)
    picks = pick(ax.scene, quadrant)
    points = Set(Int(p[2]) for p in picks if p[1] isa Scatter)
    @test points == Set(((N + 1) ÷ 2):N)
    # - pick sorted
    xy_px = project_sp(ax.scene, Point2f(x[1], y[1]))
    picks = GLMakie.Makie.pick_sorted(ax.scene, screen, xy_px, 50)
    points = [i for (p, i) in picks if p == pl]
    @test points == [1, 2, 3]

    # render at lower resolution
    close(screen)
    screen = display(GLMakie.Screen(visible = false, scalefactor = 2, px_per_unit = 1), fig)
    @test screen.scalefactor[] === 2.0f0
    @test screen.px_per_unit[] === 1.0f0
    @test size(screen.framebuffer_manager) == (W, H)

    # decrease the scale factor after-the-fact
    screen.scalefactor[] = 1
    GLMakie.Makie.colorbuffer(screen)
    @test GLMakie.window_size(screen.glscreen) == scaled(screen, (W, H))

    # save images of different resolutions
    mktemp() do path, io
        close(io)
        file = File{format"PNG"}(path)

        # save at current size
        @test screen.px_per_unit[] == 1
        save(file, fig; px_per_unit = 1)
        img = load(file)
        @test size(img) == (W, H)
        # save with a different resolution
        save(file, fig, px_per_unit = 2)
        img = load(file)
        @test size(img) == (2W, 2H)
        # writing to file should not effect the visible figure
        @test_broken screen.px_per_unit[] == 1
        # Make sure switching back resizes the screen correctly!
        save(file, fig; px_per_unit = 1)
        img = load(file)
        @test size(img) == (W, H)
    end

    # make sure there isn't a race between changing the scale factor and window_area updater
    # see https://github.com/MakieOrg/Makie.jl/pull/2544#issuecomment-1416861800
    close(screen)
    screen = display(GLMakie.Screen(visible = false, scalefactor = 2, framerate = 60), fig)
    @test GLMakie.window_size(screen.glscreen) == scaled(screen, (W, H))
    on(screen.scalefactor) do sf
        sleep(0.5)
    end
    screen.scalefactor[] = 1
    @test GLMakie.window_size(screen.glscreen) == scaled(screen, (W, H))

    if Sys.islinux()
        # Test that GLMakie is correctly getting the default scale factor from X11 in a
        # HiDPI environment.

        checkcmd = `which xrdb` & `which xsettingsd`
        checkcmd = pipeline(ignorestatus(checkcmd), stdout = devnull, stderr = devnull)
        hasxrdb = success(run(checkcmd))

        # Only continue if running within an Xvfb environment where the setting is
        # empty by default. Overriding during a user's session could be problematic
        # (i.e. if running interactively rather than in CI).
        inxvfb = hasxrdb ? isempty(readchomp(`xrdb -query`)) : false

        if hasxrdb && inxvfb
            # GLFW looks for Xft.dpi resource setting. Spawn a temporary xsettingsd daemon
            # to be the X resource manager
            xsettingsd = run(pipeline(`xsettingsd -c /dev/null`), wait = false)
            try
                # Then set the DPI to 192, i.e. 2 times the default of 96dpi
                run(pipeline(`echo "Xft.dpi: 192"`, `xrdb -merge`))

                # Print out the automatically-determined scale factor from the GLScreen
                jlscript = raw"""
                using GLMakie
                fig, ax, pl = scatter(1:2, 3:4)
                screen = display(GLMakie.Screen(visible = false), fig)
                print(Int(screen.scalefactor[]))
                """
                cmd = ```
                $(Base.julia_cmd())
                --project=$(Base.active_project())
                --eval $jlscript
                ```
                scalefactor = readchomp(cmd)
                @test scalefactor == "2"
            finally
                # cleanup: kill the daemon before continuing with more tests
                kill(xsettingsd)
            end
        else
            @test_broken hasxrdb && inxvfb
        end
    else
        @test_broken Sys.islinux()
    end

    GLMakie.closeall()
end

@testset "html video size annotation" begin
    width = 600
    height = 800
    f = Figure(; size = (width, height))

    vio = Makie.VideoStream(f; format = "mp4", px_per_unit = 2.0, backend = GLMakie)

    @test size(vio.screen) == size(f.scene) .* 2

    Makie.recordframe!(vio)

    html = repr(MIME"text/html"(), vio)
    @test occursin("width=\"$width\"", html)
    @test occursin("height=\"$height\"", html)
end

@testset "image size changes" begin
    s = Scene()
    im = image!(s, 0 .. 10, 0 .. 10, zeros(RGBf, 10, 20))
    display(GLMakie.Screen(visible = false), s)
    im[3][] = zeros(RGBf, 20, 10) # same length, different size
    im[3][] = zeros(RGBf, 15, 5) # smaller size
    im[3][] = zeros(RGBf, 25, 15) # larger size
    GLMakie.closeall()
end

@testset "Verify camera uniforms after delete" begin
    f = Figure(size = (200, 200))
    screen = display(f, visible = false)
    ax = Axis(f[1, 1])
    lines!(ax, sin.(0.0:0.1:2pi))
    text!(ax, 10.0, 0.0, text = "sine wave")
    empty!(ax)
    ids = [robj.id for glscene in screen.render_context.scenes for robj in glscene.renderobjects]

    lobj = lines!(ax, sin.(0.0:0.1:2pi))
    tex = text!(ax, 10.0, 0.0, text = "sine wave")
    resize!(f, 800, 800)

    robj = lobj[:gl_renderobject][]
    cam = ax.scene.camera

    @test robj.uniforms[:resolution] == screen.px_per_unit[] * cam.resolution[]
    @test robj.uniforms[:projectionview] == cam.projectionview[]
end

@testset "Empty vertex indices" begin
    # #4782 fixed some segfaults with rendering on mac related to out-of-bounds
    # vertex indices. One issue was that an empty set of indices would still
    # upload one random index to the GPU (per comment this is necessary on some
    # systems) and still issue a draw call (which should be discarded by the
    # Graphics API due to the drawn primitive).
    scene = Scene()
    p = lines!(scene, Point2f[])
    screen = display(scene, visible = false)
    robj = p.gl_renderobject[]
    indexbuffer = robj.indices
    @test isempty(indexbuffer)
    @test length(indexbuffer) == 0 # skip condition for draw call

    real_bytesize = let GL = GLMakie.GLAbstraction.ModernGL
        GLMakie.GLAbstraction.bind(indexbuffer)
        value = Ref{GL.GLint}(0)
        GL.glGetBufferParameteriv(indexbuffer.buffertype, GL.GL_BUFFER_SIZE, value)
        value[]
    end
    @test real_bytesize[] == sizeof(eltype(indexbuffer))
end

@testset "small float passthrough" begin
    scene = Scene()
    p1 = volume!(scene, fill(N0f8(0.5), 4, 4, 4)::Array{N0f8, 3})
    p2 = volume!(scene, fill(Float16(0.5), 4, 4, 4))
    p3 = volume!(scene, fill(RGBA{N0f8}(0.5, 0.5, 0.5, 0.5), 4, 4, 4), algorithm = :absorptionrgba)
    p4 = volume!(scene, fill(RGBA{Float16}(0.5, 0.5, 0.5, 0.5), 4, 4, 4), algorithm = :absorptionrgba)
    # p5 = mesh!(scene, Rect2f(0,0,1,1), color = rand(RGBA{N0f8}, 4, 4))
    # p6 = scatter!(scene, 1:4, color = rand(N0f8, 4))
    screen = display(scene, visible = false)

    @test eltype(p1.gl_renderobject[][:volumedata]) === N0f8
    @test eltype(p2.gl_renderobject[][:volumedata]) === Float16
    @test eltype(p3.gl_renderobject[][:volumedata]) === RGBA{N0f8}
    @test eltype(p4.gl_renderobject[][:volumedata]) === RGBA{Float16}
    # @test eltype(p5.gl_renderobject[][:image]) === RGBA{N0f8}
    # @test eltype(p6.gl_renderobject[].vertexarray.buffers["intensity"]) === N0f8
end

struct RasterizedMarker end

Makie.to_spritemarker(m::RasterizedMarker) = m

function Makie.rasterize_marker_for_gpu(::RasterizedMarker, markersize, px_per_unit)
    n = max(2, round(Int, first(Makie.to_2d_scale(markersize)) * px_per_unit))
    return fill(RGBAf(1, 0, 0, 1), n, n)
end

@testset "markers rasterize at the screen's px_per_unit" begin
    s = Scene(camera = campixel!, size = (100, 100))
    p = scatter!(s, Point2f(50, 50), marker = RasterizedMarker(), markersize = 20)
    screen = display(GLMakie.Screen(visible = false, px_per_unit = 2), s)
    @test size(p.image[]) == (40, 40)

    screen.px_per_unit[] = 4
    @test size(p.image[]) == (80, 80)

    GLMakie.closeall()
    screen = display(GLMakie.Screen(visible = false, px_per_unit = 1), s)
    @test size(p.image[]) == (20, 20)

    GLMakie.closeall()
end

@testset "events after `empty!(scene)`" begin
    scene = Scene()
    screen = display(scene, visible = false)
    N = length(screen.render_tick.listeners)
    @assert N > 0 "It doesn't make sense to confirm backend render_tick event don't get deleted when there are none"
    empty!(scene)
    @test length(screen.render_tick.listeners) == N
end

@testset "scroll event coalescing" begin
    scroll = Observable((0.0, 0.0))
    received = Tuple{Float64, Float64}[]
    on(x -> push!(received, x), scroll)
    updater = GLMakie.ScrollUpdater(scroll, true, (0.0, 0.0))

    # integer offsets keep the macOS trackpad scaling factor at 1.0, so the sums below
    # hold on every platform
    updater(nothing, 1.0, 2.0)
    updater(nothing, 3.0, -5.0)
    @test received == []

    updater(Makie.RegularRenderTick)
    @test received == [(4.0, -3.0)]

    updater(Makie.RegularRenderTick)
    @test received == [(4.0, -3.0)]

    updater(nothing, 0.0, 7.0)
    updater(Makie.RegularRenderTick)
    @test received == [(4.0, -3.0), (0.0, 7.0)]
end

@testset "Rendering a non-clearing root scene" begin
    root = Scene(; size = (40, 40), backgroundcolor = :transparent, camera = campixel!)
    scatter!(root, Point2f[(10, 20)]; markersize = 10, color = :red)
    @test colorbuffer(root; px_per_unit = 1)[20, 10] == RGBf(1, 0, 0)

    Scene(root; viewport = Rect2i(20, 0, 20, 40), clear = true, backgroundcolor = :blue)
    img = colorbuffer(root; px_per_unit = 1)
    @test img[20, 10] == RGBf(1, 0, 0)
    @test img[20, 30] == RGBf(0, 0, 1)

    screen = Makie.getscreen(root, GLMakie)
    render_plan = screen.render_context.render_plan
    clear_stage = findfirst(stage -> stage isa GLMakie.ScreenClearStage, render_plan.stages)
    @test size(GLMakie.stage_output(screen, clear_stage)) == (40, 40)
    proxy_stage = findfirst(stage -> stage isa GLMakie.SceneProxyStage, render_plan.stages)
    @test GLMakie.stage_output(screen, proxy_stage)[20, 30] == RGBf(0, 0, 1)

    manager = screen.framebuffer_manager
    color_idx = only(last(pair) for pair in render_plan.parent.stages[clear_stage].outputs if first(pair) == :color)
    first_fb = GLMakie.generate_framebuffer(manager, [:first_color => color_idx])
    second_fb = GLMakie.generate_framebuffer(manager, [:second_color => color_idx])
    @test first_fb !== second_fb
    @test haskey(second_fb, :second_color)
end

@testset "Per-scene depth with postprocessing" begin
    for (ssao, oit) in ((false, false), (false, true), (true, true))
        root = Scene(; size = (80, 80), camera = campixel!, clear = true, backgroundcolor = :white, ssao, oit)
        behind = scatter!(root, Point3f[(40, 40, 25), (24, 24, 25)]; color = :red, markersize = 12)
        overlay = Scene(root; camera = campixel!, viewport = Rect2i(20, 20, 40, 40), backgroundcolor = :white)
        front = scatter!(overlay, Point3f[(20, 20, -25)]; color = (:blue, 0.5), transparency = true, markersize = 12)
        if ssao
            mesh!(overlay, Rect2f(29, 29, 9, 9); ssao = true, color = :green)
        end

        img = colorbuffer(root; px_per_unit = 1)
        screen = Makie.getscreen(root, GLMakie)
        @test isapprox(RGBf(img[40, 40]), RGBf(0.5, 0, 0.5); atol = 4 / 255)
        @test pick(root, Point2f(40, 40))[1] === front
        @test pick(root, Point2f(24, 24))[1] === behind
        if ssao
            @test Makie.green(img[26, 53]) > 0.25
        end

        graph = overlay.render_graph
        if oit
            graph[Symbol("OIT Render")][:transparency_weight_scale] = 500
        end
        if ssao
            graph[:SSAO1][:bias] = 0.05
            graph[:SSAO1][:radius] = 1
            graph[:SSAO2][:blur] = 3
        end
        overlay.clear[] = true
        img = colorbuffer(root; px_per_unit = 1)
        @test isapprox(RGBf(img[40, 40]), RGBf(0.5, 0.5, 1); atol = 4 / 255)
        @test pick(root, Point2f(24, 24)) == (nothing, 0)

        context = screen.render_context
        glscene = context.scenes[context.scene_to_gl_scene[objectid(overlay)]]
        if oit
            robj = only(robj for robj in glscene.renderobjects if screen.cache2plot[robj.id] === front)
            @test robj[:oit_scale] === 500.0f0
        end
        if ssao
            stages = glscene.render_plan.stages
            ssao1 = only(stage for stage in stages if stage isa GLMakie.RenderPass{:SSAO1})
            ssao2 = only(stage for stage in stages if stage isa GLMakie.RenderPass{:SSAO2})
            @test ssao1.robj[:bias] === 0.05f0
            @test ssao1.robj[:radius] === 1.0f0
            @test ssao2.robj[:blur_range] === Int32(3)
        end
    end
end

@testset "Scene groups" begin
    pixel(img, x, y) = RGBf(img[size(img, 1) - y + 1, x])
    render(scene) = colorbuffer(scene; px_per_unit = 1)
    looks_like(a, b) = isapprox(a, b; atol = 3 / 255)
    proxy(scene) = only(
        stage for stage in Makie.getscreen(scene, GLMakie).render_context.render_plan.stages
            if stage isa GLMakie.SceneProxyStage
    )
    white_root() = Scene(; size = (100, 100), camera = campixel!, clear = true, backgroundcolor = :white)
    full = Rect2f(0, 0, 100, 100)
    solid!(scene, rect, color; kw...) = mesh!(scene, rect; color, shading = NoShading, kw...)

    @testset "scenes without groups allocate nothing" begin
        root = white_root()
        solid!(Scene(root; camera = campixel!, viewport = Rect2i(20, 20, 50, 50)), full, :red)
        render(root)
        @test isempty(proxy(root).compositor.backdrops)
    end

    @testset "alpha" begin
        root = white_root()
        group = Scene(root; camera = campixel!, alpha = 0.5)
        solid!(group, full, :black)
        front = solid!(group, Rect2f(0, 0, 50, 100), :red)
        nested = Scene(group; camera = campixel!, alpha = 0.5)
        solid!(nested, Rect2f(0, 0, 100, 50), RGBf(0, 0, 1))
        img = render(root)
        @test looks_like(pixel(img, 25, 75), RGBf(1, 0.5, 0.5))
        @test looks_like(pixel(img, 75, 75), RGBf(0.5, 0.5, 0.5))
        @test looks_like(pixel(img, 75, 25), RGBf(0.5, 0.5, 0.75))
        @test pick(root, Point2f(25, 75))[1] === front
        @test length(proxy(root).compositor.backdrops) == 2

        group.alpha[] = 1
        nested.alpha[] = 1
        @test looks_like(pixel(render(root), 75, 25), RGBf(0, 0, 1))
    end

    @testset "alpha with OIT" begin
        root = white_root()
        group = Scene(root; camera = campixel!, alpha = 0.5, oit = true)
        solid!(group, full, (:black, 0.5); transparency = true)
        @test looks_like(pixel(render(root), 50, 50), RGBf(0.75, 0.75, 0.75))
    end

    @testset "clip shapes" begin
        triangle = Point2f[(0, 0), (100, 0), (0, 100)]
        lower_left = Makie.AnnularSector(Point2f(100, 100), (0, 130), (pi, 3pi / 2))
        for clip in (triangle, Circle(Point2f(0, 0), 70.0f0), Rect2f(0, 0, 60.5, 60.5), lower_left)
            root = white_root()
            behind = solid!(root, full, :green)
            clipped = Scene(root; camera = campixel!, clear = true, backgroundcolor = :black, clip)
            inside = solid!(Scene(clipped; camera = campixel!), full, :red)
            outside_px = clip === lower_left ? (3, 3) : (90, 90)
            img = render(root)
            @test pixel(img, 40, 40) == RGBf(1, 0, 0)
            @test pixel(img, outside_px...) == RGBf(Makie.to_color(:green))
            @test pick(root, Point2f(40, 40))[1] === inside
            @test pick(root, Point2f(outside_px))[1] === behind
        end
    end

    @testset "clip edges don't show hidden layers" begin
        root = white_root()
        clipped = Scene(root; camera = campixel!, clip = Rect2f(0, 0, 50.5, 100))
        solid!(clipped, full, :black)
        solid!(clipped, full, :red)
        @test looks_like(pixel(render(root), 51, 50), RGBf(1, 0.5, 0.5))
    end

    @testset "frame transforms" begin
        root = white_root()
        rotate_quarter = Makie.frame_rotation(pi / 2, Point2f(50, 50))
        rotated = Scene(root; camera = campixel!, viewport = Rect2i(50, 50, 50, 50), frame_transform = rotate_quarter)
        plot = solid!(rotated, full, :red)
        img = render(root)
        @test pixel(img, 25, 75) == RGBf(1, 0, 0)
        @test pixel(img, 75, 75) == RGBf(1, 1, 1)
        @test pick(root, Point2f(25, 75))[1] === plot

        rotated.frame_transform[] = Makie.frame_translation(Vec2f(-50, -50))
        img = render(root)
        @test pixel(img, 25, 25) == RGBf(1, 0, 0)
        @test pixel(img, 25, 75) == RGBf(1, 1, 1)
    end

    @testset "unclipped scenes" begin
        root = white_root()
        scene = Scene(root; camera = campixel!, viewport = Rect2i(40, 40, 20, 20), clear = true, backgroundcolor = :blue, clip = nothing)
        solid!(scene, Rect2f(30, 0, 20, 20), :red)
        img = render(root)
        @test pixel(img, 50, 50) == RGBf(0, 0, 1)
        @test pixel(img, 80, 50) == RGBf(1, 0, 0)
        @test pixel(img, 10, 50) == RGBf(1, 1, 1)
    end

    @testset "PolarAxis surroundings" begin
        f = Figure(size = (200, 200), figure_padding = 0)
        ax = PolarAxis(f[1, 1], backgroundcolor = :black)
        hidedecorations!(ax)
        corner = minimum(ax.scene.viewport[]) .+ 3
        @test pixel(render(f.scene), corner...) == RGBf(0, 0, 0)
        ax.clipcolor = :red
        @test pixel(render(f.scene), corner...) == RGBf(1, 0, 0)
    end

    @testset "resizing" begin
        root = white_root()
        solid!(Scene(root; camera = campixel!, alpha = 0.5), Rect2f(0, 0, 300, 300), :black)
        render(root)
        resize!(root, 200, 200)
        @test looks_like(pixel(render(root), 150, 150), RGBf(0.5, 0.5, 0.5))
    end
end
