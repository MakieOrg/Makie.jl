@testset "ablines" begin
    # Test ablines with 0 dim arrays
    f, ax, pl = ablines(fill(0), fill(1))
    reset_limits!(ax)
    points = pl.plots[1][1]
    @test Point2f.(points[]) == [Point2f(0), Point2f(10)]
    limits!(ax, 5, 15, 6, 17)
    @test Point2f.(points[]) == [Point2f(5), Point2f(15)]
end

@testset "arrows" begin
    # Test for:
    # https://github.com/MakieOrg/Makie.jl/issues/3273
    directions = decompose(Point2f, Circle(Point2f(0), 1))
    points = decompose(Point2f, Circle(Point2f(0), 0.5))
    color = range(0, 1, length = length(directions))
    fig, ax, pl = arrows2d(points, directions; color = color)
    cbar = Colorbar(fig[1, 2], pl)
    @test cbar.resolved_colorrange[] == Vec2d(0, 1)
    pl.colorrange = (0.5, 0.6)
    @test cbar.resolved_colorrange[] ≈ Vec2d(0.5, 0.6)
end

@testset "voxels" begin
    data = reshape(collect(range(0.3, 1.8, length = 6 * 5 * 4)), 6, 5, 4)
    f, a, p = voxels(
        data,
        lowclip = RGBf(1, 0, 1), highclip = RGBf(0, 1, 0),
        colormap = [RGBf(0, 0, 0), RGBf(1, 1, 1)], gap = 0.1
    )

    # data conversion pipeline
    @test p.args[][end] === data
    @test p.converted[][1] == (-3.0, 3.0)
    @test p.converted[][2] == (-2.5, 2.5)
    @test p.converted[][3] == (-2.0, 2.0)

    @test p.colorrange[] == Makie.automatic # otherwise no auto _limits
    @test all(p.value_limits[] .≈ (0.3, 1.8)) # controls conversion to voxel ids
    ids = map(data) do val
        trunc(UInt8, clamp(2 + 253 * (val - 0.3) / (1.8 - 0.3), 2, 254))
    end
    @test p.chunk_u8[] == ids

    # colormap
    @test length(p.voxel_colormap[]) == 255
    @test p.voxel_colormap[][1] == RGBAf(1, 0, 1, 1)
    @test p.voxel_colormap[][2] == RGBAf(0, 0, 0, 1)
    @test p.voxel_colormap[][2:(end - 1)] == resample_cmap([RGBAf(0, 0, 0, 1), RGBAf(1, 1, 1, 1)], 253)
    @test p.voxel_colormap[][end - 1] == RGBAf(1, 1, 1, 1)
    @test p.voxel_colormap[][end] == RGBAf(0, 1, 0, 1)

    # voxels-as-meshscatter helpers
    @test Makie.voxel_size(p) ≈ Vec3f(0.9)
    ps = [Point3f(x - 2.5, y - 2.0, z - 1.5) for z in 0:3 for y in 0:4 for x in 0:5]
    @test Makie.voxel_positions(p) ≈ ps
    @test Makie.voxel_colors(p) == p.voxel_colormap[][p.chunk_u8[][:]]

    # raw UInt8 input updates, issue #4912
    data = Observable(zeros(UInt8, 4, 5, 6))
    f, a, p = voxels(data)
    @test p.converted[][1] == Vec2f(-2, 2)
    @test p.converted[][2] == Vec2f(-2.5, 2.5)
    @test p.converted[][3] == Vec2f(-3, 3)
    @test p.converted[][4] == p.args[][end]
    data[] = ones(UInt8, 4, 5, 6)
    @test p.args[][end] == data[]
    @test p.converted[][end] == data[]
end

@testset "barplot errors for three args" begin
    @test_throws ErrorException barplot(1:10, 1:10, 1:10)
end

# https://github.com/MakieOrg/Makie.jl/issues/3551
@testset "scalar color for scatterlines" begin
    colorrange = (1, 5)
    colormap = :Blues
    f, ax, sl = scatterlines(1:10, 1:10, color = 3, colormap = colormap, colorrange = colorrange)
    l = sl.plots[1]::Lines
    sc = sl.plots[2]::Scatter
    @test l.color[] == 3
    @test l.colorrange[] == Vec2f(colorrange)
    @test l.colormap[] == colormap
    @test sc.color[] == 3
    @test sc.colorrange[] == Vec2f(colorrange)
    @test sc.colormap[] == colormap
    sl.markercolor = 4
    sl.markercolormap = :jet
    sl.markercolorrange = (2, 7)
    @test l.color[] == 3
    @test l.colorrange[] == Vec2f(colorrange)
    @test l.colormap[] == colormap
    @test sc.color[] == 4
    @test sc.colorrange[] == Vec2f(2, 7)
    @test sc.colormap[] == :jet
end

@testset "numeric colors for errorbars and rangebars" begin
    colorrange = (1, 2)
    errorbar_args = ([0, 1], [0, 0], [1, 1])

    for plotfun in (errorbars, rangebars)
        f, ax, p = plotfun(
            errorbar_args...; color = 1, colorrange = colorrange, colormap = :viridis,
            lowclip = :red, highclip = :blue, nan_color = :green, whiskerwidth = 1
        )
        @test p.whiskercolors[] isa Real
        @test p.whiskercolors[] == 1
        @test p.plots[1].color[] == 1
        @test p.plots[1].colorrange[] == Vec2f(colorrange)
        @test p.plots[1].colormap[] == :viridis
        @test p.plots[1].lowclip[] == Makie.to_color(:red)
        @test p.plots[1].highclip[] == Makie.to_color(:blue)
        @test p.plots[1].nan_color[] == Makie.to_color(:green)
        @test p.plots[2].color[] == 1
        @test p.plots[2].colorrange[] == Vec2f(colorrange)
        @test p.plots[2].colormap[] == :viridis
        @test p.plots[2].lowclip[] == Makie.to_color(:red)
        @test p.plots[2].highclip[] == Makie.to_color(:blue)
        @test p.plots[2].nan_color[] == Makie.to_color(:green)

        f, ax, p = plotfun(errorbar_args...; color = [1, 2], colorrange = colorrange, whiskerwidth = 1)
        @test p.whiskercolors[] isa AbstractVector{<:Real}
        @test p.whiskercolors[] == [1, 1, 2, 2]
        @test p.plots[1].color[] == [1, 2]
        @test p.plots[1].colorrange[] == Vec2f(colorrange)
        @test p.plots[2].color[] == [1, 1, 2, 2]
        @test p.plots[2].colorrange[] == Vec2f(colorrange)
    end

    colors = [RGBf(1, 0, 0), RGBf(0, 0, 1)]
    f, ax, p = errorbars(errorbar_args...; color = colors, whiskerwidth = 1)
    @test p.whiskercolors[] isa Vector{RGBf}
    @test p.whiskercolors[] == repeat(colors, inner = 2)
end

@testset "adaptive colorrange one end" begin
    colorrange = (30, Makie.automatic)
    f, ax, sl = heatmap(reshape(1:100, 10, 10), colorrange = colorrange)
    @test sl.scaled_colorrange[] == Vec2f(30, 100)
    f, ax, sl = heatmap(reshape(1:100, 10, 10), colorrange = (Makie.automatic, 30))
    @test sl.scaled_colorrange[] == Vec2f(1, 30)
    f, ax, sl = heatmap(reshape(1:100, 10, 10), colorrange = (Makie.automatic, Makie.automatic))
    @test sl.scaled_colorrange[] == Vec2f(1, 100)
    f, ax, sl = heatmap(reshape(1:100, 10, 10), colorrange = (Makie.automatic, -10))
    cb = @test_logs (:error, r"Colorbar failed to generated ordered colorrange.")  Colorbar(f[1, 2], sl)
    # TODO: Is this the expected result? The automatic minimum of the colorrange
    # not using the minimum of the data but the maximum of the colorrange, which
    # happens to be lower?
    @test_broken cb.resolved_colorrange[] == Vec2f(-10, -10)
    f, ax, sl = heatmap(reshape(1:100, 10, 10), colorrange = (110, Makie.automatic))
    cb = @test_logs (:error, r"Colorbar failed to generated ordered colorrange.")  Colorbar(f[1, 2], sl)
    @test cb.resolved_colorrange[] == Vec2f(110, 110)
end

@recipe MaybeDict (data,) begin
    arg = nothing
end
function Makie.plot!(p::MaybeDict)
    return scatter!(p, p[:data])
end
@testset "Pass dict to recipe" begin
    @test_nowarn maybedict(rand(3); arg = Dict(1 => "a", 2 => "b")) # conversion error
end

@testset "heatmap transformation" begin
    # See #5385
    f, a, p = heatmap(
        1.0e6 .. 1.0e6 + 1, 1.0e6 .. 1.0e6 + 1, rand(10, 10),
        axis = (xscale = log10, yscale = log10)
    )
    Makie.add_computation!(p.attributes, a.scene, Val(:heatmap_transform))
    @test !any(isnan, p.x_transformed_f32c[])
    @test !any(isnan, p.y_transformed_f32c[])
end

@testset "Scatter" begin
    @testset "marker updates" begin
        img = fill(RGBf(1, 0, 0), 4, 4)
        f, a, p = scatter(rand(Point2f, 10), marker = img)
        Makie.all_marker_computations!(p.attributes)
        @test p.image[] == img
        img = fill(RGBf(0, 1, 0), 2, 2)
        p.marker = img
        @test p.image[] == img

        imgs = [fill(RGBf(1, 0, 0), 4, 4), fill(RGBf(1, 0, 0), 4, 4)]
        f, a, p = scatter(rand(Point2f, 2), marker = imgs)
        Makie.all_marker_computations!(p.attributes)
        @test p.image[] == imgs
        img = [fill(RGBf(0, 1, 0), 2, 2), fill(RGBf(0, 1, 0), 2, 2)]
        p.marker = imgs
        @test p.image[] == imgs

        # Should be consistent since we always add a-z to the texture atlas?
        f, a, p = scatter(rand(Point2f, 2), marker = 'a')
        Makie.all_marker_computations!(p.attributes)
        @test p.sdf_uv[] == Vec4f(0.02758789, 0.8718262, 0.05444336, 0.90063477)
        p.marker = 'b'
        @test p.sdf_uv[] == Vec4f(0.02758789, 0.90112305, 0.053955078, 0.935791)
    end
end

@testset "annotation" begin
    @testset "updates" begin
        ps = rand(Point2f, 20)
        f, a, p = annotation(ps, text = ["long overlapping label" for _ in 1:20], maxiter = 0)
        offsets = copy(p.offsets[])
        p.__advance_optimization = 1
        @test p.offsets[] != offsets

        f, a, p = annotation(Point2f.(1:10), text = string.(1:10))
        update!(p, arg1 = Point2f.(1:20), text = string.(1:20))
        boundingbox(p.plots[1]) # shouldn't error
        @test length(p.plots[2].plots) == 20

        update!(p, arg1 = Point2f.(1:5), text = string.(1:5))
        boundingbox(p.plots[1]) # shouldn't error
        @test length(p.plots[2].plots) == 5

        f, a, p = annotation(fill(Vec2f(10), 10), Point2f.(1:10), text = string.(1:10))
        update!(p, arg1 = fill(Vec2f(10), 20), arg2 = Point2f.(1:20), text = string.(1:20))
        boundingbox(p.plots[1]) # shouldn't error
        @test length(p.plots[2].plots) == 20

        update!(p, arg1 = fill(Vec2f(10), 5), arg2 = Point2f.(1:5), text = string.(1:5))
        boundingbox(p.plots[1]) # shouldn't error
        @test length(p.plots[2].plots) == 5
    end

    @testset "empty string at viewport center (no StackOverflow)" begin
        # Empty strings produce zero-size bounding boxes. When such a label
        # sits at the viewport center, the initial bias in
        # calculate_best_offsets! used to call normalize(zero_vector) which
        # produced NaN offsets. Combined with NaN != NaN defeating the
        # ComputePipeline convergence check, this caused infinite recursion.
        fig, ax, plt = scatter([1.0, 2.0, 3.0], [1.0, 2.0, 3.0])
        # This must not throw a StackOverflowError
        p = annotation!(ax, [1.0, 2.0, 3.0], [1.0, 2.0, 3.0], text = ["A", "", "C"])
        @test !any(x -> any(isnan, x), p.offsets[])
    end

    @testset "explicit LabelRepel algorithm" begin
        f, a, p = annotation(Point2f.(1:5), text = string.(1:5), algorithm = Makie.LabelRepel())
        @test length(p.offsets[]) == 5
        @test !any(o -> any(isnan, o), p.offsets[])
    end
end

@testset "Resampler" begin
    # mainly just checking that image paths to the same plot! function as
    # heatmap when given a Resampler. The visualization should then be the same
    # and is tested in refimages
    f, a, p = image(Resampler([1 2; 3 4]))
    @test p isa Makie.ImageShader
    @test p.plots[1] isa Image
    @test p.plots[2] isa Image
    @test p.plots[1].visible[] === p.background_visible[]
    p.background_visible = false
    @test p.plots[1].visible[] === false

    f, a, p = image(0 .. 1, 0 .. 1, Resampler([1 2; 3 4]))
    @test p isa Makie.ImageShader
    @test p.plots[1] isa Image
    @test p.plots[2] isa Image

    m = [1 2 3; 4 5 6]
    f, a, p = image(Resampler(m; lowres_background = false))
    @test p.x[] == Makie.EndPoints{Float32}(0.5, 3.5)
    @test p.y[] == Makie.EndPoints{Float32}(0.5, 2.5)
    @test p.plots[1].image[] == [1 4; 3 6]

    p.transpose = false
    @test p.x[] == Makie.EndPoints{Float32}(0.5, 2.5)
    @test p.y[] == Makie.EndPoints{Float32}(0.5, 3.5)
    @test p.plots[1].image[] == [1 3; 4 6]

    f, a, p = heatmap((0, 1), 0 .. 1, Resampler([1 2; 3 4]))
    @test p isa Makie.HeatmapShader
    @test p.plots[1] isa Image
    @test p.plots[2] isa Image
    @test p.plots[1].visible[] === p.background_visible[]
    p.background_visible = false
    @test p.plots[1].visible[] === false
end

@testset "LayerAlpha" begin
    @test_throws "must be between 0 and 1" LayerAlpha(1.5)

    layers(plot) = [layer.alpha for layer in Makie.alpha_layers(plot)]
    computed_layers(plot) = (Makie.add_computation!(plot, Val(:alpha_layers)); [layer.alpha for layer in plot.alpha_layers[]])

    scene = Scene()
    faded = scatterlines!(scene, 1:3; alpha = LayerAlpha(0.5))
    @test faded.alpha[] == 1
    for child in faded.plots
        @test child.alpha[] == 1
        @test layers(child) == computed_layers(child) == [0.5]
    end
    @test [Makie.total_alpha!(child)[] for child in faded.plots] == [0.5, 0.5]

    faded.alpha = LayerAlpha(0.25)
    @test Makie.total_alpha!(faded.plots[1])[] == 0.25
    @test layers(faded.plots[1]) == computed_layers(faded.plots[1]) == [0.25]
    faded.alpha = 0.75
    @test layers(faded.plots[1]) == computed_layers(faded.plots[1]) == Float32[]
    @test faded.plots[1].alpha[] == 0.75
    @test Makie.total_alpha!(faded.plots[1])[] == 0.75

    alpha = Observable{Any}(0.5)
    observed = lines!(scene, 1:3; alpha)
    @test computed_layers(observed) == Float32[]
    alpha[] = LayerAlpha(0.5)
    @test computed_layers(observed) == [0.5]

    list = plotlist!(scene, [Makie.PlotSpec(:Lines, 1:3; alpha = LayerAlpha(0.5))])
    @test computed_layers(list.plots[1]) == [0.5]

    drawn = []
    items = [(:a, []), (:b, [1, 2]), (:c, [1]), (:d, []), (:e, [1, 2]), (:f, [3])]
    layers_of(item) = [Makie.AlphaLayer(id, id / 10) for id in item[2]]
    Makie.draw_in_layers(item -> push!(drawn, item[1]), items, layers_of) do draw_layer, alpha
        push!(drawn, alpha)
        draw_layer()
        push!(drawn, :end)
    end
    @test drawn == [:a, :d, 0.1f0, :c, 0.2f0, :b, :e, :end, :end, 0.3f0, :f, :end]
end
