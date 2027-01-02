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

@testset "BoxShadow" begin
    pixel(img, x, y) = Makie.RGBf(img[size(img, 1) - y + 1, x])
    looks_like(a, b) = isapprox(a, b; atol = 3 / 255)
    gray(x) = Makie.RGBf(x, x, x)

    function shadow_figure()
        f = Figure(size = (200, 200), figure_padding = 50)
        Box(f[1, 1], color = :white, strokevisible = false, alignmode = Outside(-50))
        box = Box(f[1, 1], color = :transparent, strokevisible = false, shadow = BoxShadow(offset = (0, 0), blur = 10, color = :black))
        return f, box
    end

    for px_per_unit in (1, 2)
        img = colorbuffer(first(shadow_figure()); px_per_unit)
        @test size(img) == (200, 200) .* px_per_unit
        at(x, y) = pixel(img, round(Int, px_per_unit * x), round(Int, px_per_unit * y))
        @test at(100, 100) == at(55, 100) == gray(1)
        @test looks_like(at(5, 100), gray(1))
        # one standard deviation from the edge
        @test isapprox(at(45, 100), gray(1 - Makie.normcdf(-1)); atol = 0.04)
    end

    f, box = shadow_figure()
    colorbuffer(f; px_per_unit = 1)
    if Symbol(Makie.current_backend()) !== :CairoMakie
        @test first(pick(f.scene, Point2f(45, 100))) === first(pick(f.scene, Point2f(5, 100)))
    end

    box.shadow = nothing
    @test pixel(colorbuffer(f; px_per_unit = 1), 45, 100) == gray(1)
    box.shadow = BoxShadow(offset = (0, 0), blur = 10, color = :red)
    shadowed = pixel(colorbuffer(f; px_per_unit = 1), 45, 100)
    @test shadowed.r ≈ 1 atol = 0.01
    @test shadowed.g < 0.9
end
