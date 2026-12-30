function try_empty_plot(func, args...; kwargs...)
    scene = Scene()
    func(scene, args...; kwargs...)
    colorbuffer(scene)
    if Symbol(Makie.current_backend()) === :WGLMakie
        sleep(1)
        colorbuffer(Scene())
    end
    return true # if we reach this we succeeded
end

@testset "empty primitives" begin
    @test try_empty_plot(scatter!, Point2f[])
    @test try_empty_plot(text!, Point2f[], text = String[])
    @test try_empty_plot(lines!, Point2f[])
    @test try_empty_plot(linesegments!, Point2f[])

    @test try_empty_plot(mesh!, GeometryBasics.mesh(Point2f[], GLTriangleFace[]))
    @test try_empty_plot(meshscatter!, Point2f[])

    @test try_empty_plot(heatmap!, Matrix{Float32}(undef, 0, 0))
    @test try_empty_plot(image!, Matrix{Float32}(undef, 0, 0))
    @test try_empty_plot(surface!, Matrix{Float32}(undef, 0, 0))

    @test try_empty_plot(volume!, Array{Float32, 3}(undef, 0, 0, 0))
    @test try_empty_plot(voxels!, Array{Float32, 3}(undef, 0, 0, 0))

    # CairoMakie special cases (no harm testing these for every backend. Maybe
    # we should test all recipes anyway?)
    @test try_empty_plot(poly!, Rect2f[])
    @test try_empty_plot(band!, Float32[], Float32[], Float32[])

    # fails building contour, probably acceptable?
    @test_broken try_empty_plot(tricontourf!, Float32[], Float32[], Float32[])
end

@testset "Scene groups" begin
    pixel(img, x, y) = Makie.RGBf(img[size(img, 1) - y + 1, x])
    render(scene) = colorbuffer(scene; px_per_unit = 1)
    looks_like(a, b) = isapprox(a, b; atol = 3 / 255)
    white_root() = Scene(; size = (100, 100), camera = campixel!, clear = true, backgroundcolor = :white)
    full = Rect2f(0, 0, 100, 100)
    solid!(scene, rect, color; kw...) = mesh!(scene, rect; color, shading = NoShading, kw...)

    @testset "alpha" begin
        root = white_root()
        group = Scene(root; camera = campixel!, alpha = 0.5)
        solid!(group, full, :black)
        solid!(group, Rect2f(0, 0, 50, 100), :red)
        nested = Scene(group; camera = campixel!, alpha = 0.5)
        solid!(nested, Rect2f(0, 0, 100, 50), Makie.RGBf(0, 0, 1))
        img = render(root)
        @test looks_like(pixel(img, 25, 75), Makie.RGBf(1, 0.5, 0.5))
        @test looks_like(pixel(img, 75, 75), Makie.RGBf(0.5, 0.5, 0.5))
        @test looks_like(pixel(img, 75, 25), Makie.RGBf(0.5, 0.5, 0.75))

        group.alpha[] = 1
        nested.alpha[] = 1
        @test looks_like(pixel(render(root), 75, 25), Makie.RGBf(0, 0, 1))
    end

    @testset "clip shapes" begin
        triangle = Point2f[(0, 0), (100, 0), (0, 100)]
        lower_left = Makie.AnnularSector(Point2f(100, 100), (0, 130), (pi, 3pi / 2))
        for clip in (triangle, Circle(Point2f(0, 0), 70.0f0), Rect2f(0, 0, 60.5, 60.5), lower_left)
            root = white_root()
            solid!(root, full, :green)
            clipped = Scene(root; camera = campixel!, clear = true, backgroundcolor = :black, clip)
            solid!(Scene(clipped; camera = campixel!), full, :red)
            outside_px = clip === lower_left ? (3, 3) : (90, 90)
            img = render(root)
            @test pixel(img, 40, 40) == Makie.RGBf(1, 0, 0)
            @test pixel(img, outside_px...) == Makie.RGBf(Makie.to_color(:green))
        end
    end

    @testset "clip edges don't show hidden layers" begin
        root = white_root()
        clipped = Scene(root; camera = campixel!, clip = Rect2f(0, 0, 50.5, 100))
        solid!(clipped, full, :black)
        solid!(clipped, full, :red)
        @test looks_like(pixel(render(root), 51, 50), Makie.RGBf(1, 0.5, 0.5))
    end

    @testset "repeated rendering" begin
        root = white_root()
        text!(Scene(root; camera = campixel!, clip = Circle(Point2f(50, 50), 45.0f0)), 50, 50, text = "a")
        faded = Scene(root; camera = campixel!, alpha = 0.5)
        solid!(faded, Rect2f(5, 5, 8, 8), :black)
        text!(Scene(root; camera = campixel!, clip = Circle(Point2f(50, 50), 45.0f0)), 50, 50, text = "b")
        for _ in 1:3
            @test looks_like(pixel(render(root), 8, 8), Makie.RGBf(0.5, 0.5, 0.5))
        end
    end

    @testset "frame transforms" begin
        root = white_root()
        rotate_quarter = Makie.frame_rotation(pi / 2, Point2f(50, 50))
        rotated = Scene(root; camera = campixel!, viewport = Rect2i(50, 50, 50, 50), frame_transform = rotate_quarter)
        solid!(rotated, full, :red)
        img = render(root)
        @test pixel(img, 25, 75) == Makie.RGBf(1, 0, 0)
        @test pixel(img, 75, 75) == Makie.RGBf(1, 1, 1)

        rotated.frame_transform[] = Makie.frame_translation(Vec2f(-50, -50))
        img = render(root)
        @test pixel(img, 25, 25) == Makie.RGBf(1, 0, 0)
        @test pixel(img, 25, 75) == Makie.RGBf(1, 1, 1)
    end

    @testset "stroke widths follow frame transforms" begin
        stretch = Makie.frame_scaling(Vec2f(1, 3), Point2f(50, 50))
        root = white_root()
        stretched = Scene(root; camera = campixel!, frame_transform = stretch)
        lines!(stretched, [0, 100], [50, 50], color = :red, linewidth = 10)
        img = render(root)
        @test pixel(img, 50, 62) == Makie.RGBf(1, 0, 0)
        @test pixel(img, 50, 68) == Makie.RGBf(1, 1, 1)

        for marker in (Circle, Rect, :circle)
            root = white_root()
            stretched = Scene(root; camera = campixel!, frame_transform = stretch)
            scatter!(stretched, 50, 50; marker, markersize = 20, color = :blue, strokecolor = :red, strokewidth = 10)
            @test pixel(render(root), 50, 50 + 3 * 12) == Makie.RGBf(1, 0, 0)
        end
    end

    @testset "lines outside of the untransformed viewport" begin
        root = white_root()
        moved = Scene(
            root; camera = campixel!, viewport = Rect2i(0, 0, 50, 100), clip = nothing,
            frame_transform = Makie.frame_translation(Vec2f(-50, 0))
        )
        lines!(moved, [0, 200], [50.5, 50.5], color = :red, linewidth = 11)
        @test pixel(render(root), 25, 50) == Makie.RGBf(1, 0, 0)
        @test pixel(render(root), 95, 50) == Makie.RGBf(1, 0, 0)
    end

    @testset "unclipped scenes" begin
        root = white_root()
        scene = Scene(root; camera = campixel!, viewport = Rect2i(40, 40, 20, 20), clear = true, backgroundcolor = :blue, clip = nothing)
        solid!(scene, Rect2f(30, 0, 20, 20), :red)
        img = render(root)
        @test pixel(img, 50, 50) == Makie.RGBf(0, 0, 1)
        @test pixel(img, 80, 50) == Makie.RGBf(1, 0, 0)
        @test pixel(img, 10, 50) == Makie.RGBf(0, 0, 1)
    end

    @testset "unclipped background" begin
        root = white_root()
        pane = Scene(root; camera = campixel!, viewport = Rect2i(0, 0, 50, 100))
        rotation = Makie.frame_rotation(pi / 4, Point2f(50, 50))
        Scene(pane; viewport = Rect2i(20, 20, 5, 5), clear = true, backgroundcolor = :blue, clip = nothing, frame_transform = rotation)
        img = render(root)
        @test all(==(Makie.RGBf(0, 0, 1)), [pixel(img, x, y) for x in (1, 25, 50), y in (1, 50, 100)])
        @test pixel(img, 51, 50) == Makie.RGBf(1, 1, 1)
    end

    @testset "smooth polygon clip edges" begin
        root = white_root()
        triangle = Point2f[(0, 0), (100, 0), (0, 100)]
        Scene(root; clear = true, backgroundcolor = :black, clip = triangle)
        @test isapprox(pixel(render(root), 50, 51), Makie.RGBf(0.5, 0.5, 0.5); atol = 0.1)
    end

    @testset "PolarAxis surroundings" begin
        f = Figure(size = (200, 200), figure_padding = 0)
        ax = PolarAxis(f[1, 1], backgroundcolor = :black)
        hidedecorations!(ax)
        corner = minimum(ax.scene.viewport[]) .+ 3
        @test pixel(render(f.scene), corner...) == Makie.RGBf(0, 0, 0)
        ax.clipcolor = :red
        @test pixel(render(f.scene), corner...) == Makie.RGBf(1, 0, 0)
    end

    @testset "LayerAlpha" begin
        overlapping(scene; kw...) = scatter!(scene, fill(Point2f(30, 50), 2); color = :black, marker = Rect, markersize = 40, kw...)

        @testset "overlapping markers" begin
            root = white_root()
            plot = overlapping(root, alpha = 0.5)
            @test looks_like(pixel(render(root), 30, 50), Makie.RGBf(0.25, 0.25, 0.25))
            plot.alpha = LayerAlpha(0.5)
            @test looks_like(pixel(render(root), 30, 50), Makie.RGBf(0.5, 0.5, 0.5))
            plot.alpha = LayerAlpha(0.25)
            @test looks_like(pixel(render(root), 30, 50), Makie.RGBf(0.75, 0.75, 0.75))
            plot.alpha = 1.0
            @test looks_like(pixel(render(root), 30, 50), Makie.RGBf(0, 0, 0))
        end

        @testset "recipes" begin
            root = white_root()
            points = Point2f[(10, 50), (90, 50)]
            scatterlines!(root, points; color = :black, markercolor = :red, marker = Rect, markersize = 20, linewidth = 10, alpha = LayerAlpha(0.5))
            img = render(root)
            @test looks_like(pixel(img, 12, 50), Makie.RGBf(1, 0.5, 0.5))
            @test looks_like(pixel(img, 50, 50), Makie.RGBf(0.5, 0.5, 0.5))
        end

        @testset "surrounding plots and nesting" begin
            root = white_root()
            solid!(root, full, :blue)
            list = plotlist!(
                root, [
                    Makie.PlotSpec(:Mesh, Rect2f(0, 0, 60, 100); color = :black, shading = NoShading),
                    Makie.PlotSpec(:Mesh, Rect2f(0, 0, 30, 100); color = :white, shading = NoShading, alpha = LayerAlpha(0.5)),
                ]
            )
            solid!(root, Rect2f(0, 0, 100, 20), :green; alpha = LayerAlpha(0.5))
            solid!(root, Rect2f(0, 0, 100, 10), :red)
            img = render(root)
            @test looks_like(pixel(img, 15, 50), Makie.RGBf(0.5, 0.5, 0.5))
            @test looks_like(pixel(img, 45, 50), Makie.RGBf(0, 0, 0))
            @test looks_like(pixel(img, 80, 50), Makie.RGBf(0, 0, 1))
            @test looks_like(pixel(img, 80, 15), Makie.RGBf(0, 0.25, 0.5))
            @test looks_like(pixel(img, 80, 5), Makie.RGBf(1, 0, 0))
        end

        @testset "in clipped and faded scenes" begin
            root = white_root()
            scene = Scene(root; camera = campixel!, alpha = 0.5, clip = Rect2f(0, 0, 60.5, 100), viewport = Rect2i(10, 0, 90, 100))
            overlapping(scene, alpha = LayerAlpha(0.5))
            solid!(scene, Rect2f(0, 0, 100, 10), :black)
            img = render(root)
            @test looks_like(pixel(img, 40, 50), Makie.RGBf(0.75, 0.75, 0.75))
            @test looks_like(pixel(img, 40, 5), Makie.RGBf(0.5, 0.5, 0.5))
            @test looks_like(pixel(img, 80, 5), Makie.RGBf(1, 1, 1))
        end

        @testset "3D" begin
            root = Scene(; size = (100, 100), camera = cam3d!, clear = true, backgroundcolor = :white)
            mesh!(root, Sphere(Point3f(0), 1.0f0); color = :black, shading = NoShading, alpha = LayerAlpha(0.5), transparency = true)
            mesh!(root, Rect3f(Point3f(-3, -3, -3), Vec3f(6, 6, 0.01)); color = :red, shading = NoShading)
            update_cam!(root, Vec3f(0, 0, 8), Vec3f(0), Vec3f(0, 1, 0))
            @test looks_like(pixel(render(root), 50, 50), Makie.RGBf(0.5, 0, 0))
        end
    end
end
