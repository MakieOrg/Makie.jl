using Makie: apply_tooltip_format, default_tooltip_formatter

@testset "DataInspector" begin
    @testset "formatted label data" begin
        format(x) = apply_tooltip_format(default_tooltip_formatter, x)

        @test format(Vec(pi, pi)) == "(3.142, 3.142)"
        @test format(Vec(pi, pi, pi)) == "(3.142, 3.142, 3.142)"

        @test format(pi) == "3.142"
        @test format(:red) == ":red"
        @test format(Makie.colorant"red") == "RGB(1.000, 0, 0)"

        @test format(("img", 5, 7, RGBAf(0.6, 0.77777, 0.5, 0.3))) == "img\n5.000\n7.000\nRGBA(0.600, 0.778, 0.500, 0.300)"
    end

    @testset "parents" begin
        fig, ax, plot = scatter(1:3)
        inspector = DataInspector(fig)
        @test inspector.parent === fig.scene
        @test DataInspector(ax).parent === ax.scene
    end

    @testset "image pixel lookup with reversed bounds" begin
        img = [1 2 3; 4 5 6]
        function picked_index(p, ax, data_pos)
            px = Makie.project(ax.scene, data_pos) .+ minimum(viewport(ax.scene)[])
            events(ax.scene).mouseposition[] = Tuple(px)
            return Makie.IndexedAccessor(p, 0).index
        end

        for (xs, ys, pixel_1_3_center) in [
                ((0.5, 3.5), (0.5, 2.5), Point2f(3, 1)),
                ((3.5, 0.5), (2.5, 0.5), Point2f(1, 2)),
            ]
            f, ax, p = image(xs, ys, img; interpolate = false)
            Makie.update_state_before_display!(f)
            @test picked_index(p, ax, pixel_1_3_center) == CartesianIndex(1, 3)
            @test Makie.pixel_indicator_bbox(p, 1, 3) ≈ Rect2d(pixel_1_3_center .- 0.5, (1, 1))
        end
    end

    # TODO: add more tests for DataInspector pipeline, e.g. pick_element.
    # (This is already indirectly tested via refimages)
end
