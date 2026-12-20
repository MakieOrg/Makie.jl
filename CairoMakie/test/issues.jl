@testset "plotlist no ambiguity (#4038)" begin
    f = plotlist([Makie.SpecApi.Scatter(1:10)])
    Makie.colorbuffer(f; backend = CairoMakie)
    plotlist!([Makie.SpecApi.Scatter(1:10)])
end

@testset "multicolor line clipping (#4313)" begin
    fig, ax, p = contour(rand(20, 20))
    xlims!(ax, 0, 10)
    Makie.colorbuffer(fig; backend = CairoMakie)
end

@testset "scatter with all points clipped (#XXXX)" begin
    fig = Figure()
    ax = Axis3(fig[1, 1])
    # all points outside the clip volume -> unclipped_indices is empty
    scatter!(ax, [0.5, 0.5], [0.5, 0.5], [-10.0, -10.0])
    limits!(ax, 0, 1, 0, 1, 0, 1)
    Makie.colorbuffer(fig; backend = CairoMakie)
    # broadcast_foreach_index returns without error on empty indices
    @test Makie.broadcast_foreach_index((args...) -> error("unreachable"), UInt32[], 1:3, 1:3) === nothing
end

@testset "Float64 normals #5797" begin
    m = normal_mesh(Sphere(Point3f(0), 1.0f0), normaltype = Vec3d)
    f, a, p = mesh(m)
    @assert eltype(p.normals[]) === Vec3d
    colorbuffer(f) # should not error
end

@testset "zero-width dashed lines don't invalidate the Cairo context (#5946)" begin
    # Only all-zero patterns are normalized away. Individual zero-length
    # entries preserve the dash/gap phase and must not be filtered out.
    @test CairoMakie.to_cairo_linestyle([0.0, 3.0, 6.0], 0.0) == Float64[]
    @test CairoMakie.to_cairo_linestyle([0.0, 3.0], 2.0) == [6.0, 0.0]
    @test CairoMakie.to_cairo_linestyle([0.0, 4.0, 4.0, 8.0, 12.0], 2.0) == [8.0, 0.0, 8.0, 8.0]

    redish(px) = Makie.red(px) > 0.8 && Makie.green(px) < 0.3 && Makie.blue(px) < 0.3
    blueish(px) = Makie.blue(px) > 0.8 && Makie.red(px) < 0.3 && Makie.green(px) < 0.3

    function test_axis()
        fig = Figure(size = (200, 150), figure_padding = 0)
        ax = Axis(fig[1, 1])
        hidedecorations!(ax)
        hidespines!(ax)
        return fig, ax
    end

    fig, ax = test_axis()
    lines!(ax, 1:10, 1:10; linewidth = 0, linestyle = :dash)
    lines!(ax, 1:10, 10:-1:1; linewidth = 4, color = :red)
    img = Makie.colorbuffer(fig; backend = CairoMakie)
    @test count(redish, img) > 100

    fig, ax = test_axis()
    xs = collect(1:10)
    band!(ax, xs, xs .- 1, xs .+ 1; cycle = [:linestyle])
    band!(ax, xs, xs .+ 2, xs .+ 4; cycle = [:linestyle])
    lines!(ax, xs, 2 .* xs; linewidth = 4, color = :red)
    img = Makie.colorbuffer(fig; backend = CairoMakie)
    @test count(redish, img) > 100

    fig, ax = test_axis()
    lines!(ax, 1:10, 1:10; linewidth = 4, linestyle = :dash, color = :blue)
    lines!(ax, 1:10, 10:-1:1; linewidth = 4, color = :red)
    img = Makie.colorbuffer(fig; backend = CairoMakie)
    @test count(blueish, img) > 100
    @test count(redish, img) > 100
end

@testset "arrows2d with Cycled colors (#5913)" begin
    points = [Point2f(0, 0), Point2f(0, 0.5)]
    directions = [Vec2f(1, 0.2), Vec2f(0.8, -0.1)]

    fig, ax, p = arrows2d(points, directions, color = Cycled(1))
    cpalette = ax.scene.theme.palette[:color][]
    Makie.colorbuffer(fig; backend = CairoMakie)
    @test p.calculated_shaftcolor[] == cpalette[1]
    @test p.calculated_tipcolor[] == cpalette[1]

    fig, ax, p = arrows2d(
        points, directions,
        color = :black, tailcolor = Cycled(3), shaftcolor = Cycled(1), tipcolor = Cycled(2)
    )
    Makie.colorbuffer(fig; backend = CairoMakie)
    @test p.calculated_tailcolor[] == cpalette[3]
    @test p.calculated_shaftcolor[] == cpalette[1]
    @test p.calculated_tipcolor[] == cpalette[2]
end
