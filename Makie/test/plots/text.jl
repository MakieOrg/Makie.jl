@testset "texture atlas" begin
    @testset "defaults" for arg in [(1024, 32), (2048, 64)]
        # Makes sure hashing and downloading default texture atlas works:
        atlas = Makie.get_texture_atlas(arg...)
        data = copy(atlas.data)
        len = length(atlas.mapping)
        # Make sure that all default glyphs are already in there
        Makie.render_default_glyphs!(atlas)
        # So no rendering & no change of data should happen in default glyphs are present!
        @test data == atlas.data
        @test length(atlas.mapping) == len

        @test haskey(Makie.TEXTURE_ATLASES, arg) # gets into global texture atlas cache
        @test Makie.TEXTURE_ATLASES[arg] === atlas
    end
end

@testset "Glyph Collections" begin
    using Makie.FreeTypeAbstraction

    # Test whether Makie's padded signed distance field text matches
    # FreeTypeAbstraction characters in terms of boundingbox
    str = "^_lg"
    chars = collect(str)
    font = Makie.defaultfont()

    scene = Scene()
    campixel!(scene)
    p = text!(scene, Point2f(30, 37), text = str, align = (:left, :baseline), fontsize = 20)

    # This doesn't work well because FreeTypeAbstraction doesn't quite scale
    # linearly
    # fta_glyphs = map(char -> renderface(font, char, 64), chars)
    # unit_extents = map(fta_glyphs) do (img, extent)
    #     FontExtent(
    #         extent.vertical_bearing * 20f0 / 64f0,
    #         extent.horizontal_bearing * 20f0 / 64f0,
    #         extent.advance * 20f0 / 64f0,
    #         extent.scale * 20f0 / 64f0
    #     )
    # end
    # origins = let
    #     glyph_scale = p.fontsize[] / 64
    #     cumsum(vcat(
    #         - glyph_scale * fta_glyphs[1][2].horizontal_bearing[1],
    #         [glyph_scale * fta_glyphs[i][2].advance[1] for i in 1:3]
    #     ))
    # end

    # This is just repeating code from Makie
    unit_extents = [FreeTypeAbstraction.get_extent(font, char) for char in chars]
    origins = cumsum(
        20.0f0 * Float32[
            0,
            unit_extents[1].advance[1],
            unit_extents[2].advance[1],
            unit_extents[3].advance[1],
        ]
    )

    @test p.glyphindices[] == FreeTypeAbstraction.glyph_index.(font, chars)
    @test p.font_per_char[] == [font for _ in 1:4]
    @test all(isapprox.(p.glyph_origins[], [Point3f(x, 0, 0) for x in origins], atol = 1.0e-10))
    @test all(s -> s == Vec2f(p.fontsize[]), p.text_scales[])
    @test all(r -> r == Quaternionf(0, 0, 0, 1), p.text_rotation[])
    @test all(c -> c == RGBAf(0, 0, 0, 1), p.text_color[])
    @test all(x -> x == RGBAf(0, 0, 0, 0), p.text_strokecolor[])
    @test all(x -> x == 0, p.text_strokewidth[])

    makie_hi_bb = Makie.height_insensitive_boundingbox.(p.glyph_extents[])
    makie_hi_bb_wa = Makie.height_insensitive_boundingbox_with_advance.(p.glyph_extents[])
    fta_hi_bb = FreeTypeAbstraction.height_insensitive_boundingbox.(unit_extents, Ref(font))
    fta_ha = FreeTypeAbstraction.hadvance.(unit_extents)
    @test makie_hi_bb == fta_hi_bb
    @test fta_ha == [bb.origin[1] + bb.widths[1] for bb in makie_hi_bb_wa]
    atlas = Makie.get_texture_atlas()
    # Test quad data
    positions = p.positions_transformed_f32c[]
    char_offsets = p.marker_offset[]
    quad_offsets = p.quad_offset[]
    uvs = p.sdf_uv[]
    scales = p.quad_scale[]

    # Also doesn't work
    # fta_offsets = map(fta_glyphs) do (img, extent)
    #     (extent.horizontal_bearing .- atlas.glyph_padding) * p.fontsize[] /
    #         atlas.pix_per_glyph
    # end
    # fta_scales = map(fta_glyphs) do (img, extent)
    #     (extent.scale .+ 2 * atlas.glyph_padding) * p.fontsize[] /
    #         atlas.pix_per_glyph
    # end

    fta_quad_offsets = map(chars) do c
        mini = FreeTypeAbstraction.metrics_bb(c, font, 20.0)[1] |> minimum
        Vec2f(mini .- atlas.glyph_padding * 20.0 / atlas.pix_per_glyph)
    end

    fta_scales = map(chars) do c
        mini = FreeTypeAbstraction.metrics_bb(c, font, 20.0)[1] |> widths
        Vec2f(mini .+ 2 * atlas.glyph_padding * 20.0 / atlas.pix_per_glyph)
    end

    @test all(pos -> pos == p.arg1[], positions)
    @test char_offsets == p.glyph_origins[]
    @test quad_offsets == fta_quad_offsets
    @test scales == fta_scales
end

@testset "old text syntax" begin
    text("text", position = Point2f(0, 0))
    text(["text"], position = [Point2f(0, 0)])
    text(["text", "text"], position = [Point2f(0, 0), Point2f(1, 1)])
    text(collect(zip(["text", "text"], [Point2f(0, 0), Point2f(1, 1)])))
    text(L"text", position = Point2f(0, 0))
    text([L"text"], position = [Point2f(0, 0)])
    text([L"text", L"text"], position = [Point2f(0, 0), Point2f(1, 1)])
    text(collect(zip([L"text", L"text"], [Point2f(0, 0), Point2f(1, 1)])))

    err = ArgumentError("`textsize` has been renamed to `fontsize` in Makie v0.19. Please change all occurrences of `textsize` to `fontsize` or revert back to an earlier version.")
    @test_throws err Label(Figure()[1, 1], "hi", textsize = 30)
    # @test_throws err text(1, 2, text = "hi", textsize = 30)
end

@testset "Text type changes" begin
    scene = Scene()
    for initial_text in ["test", rich("test"), L"test"]
        p = text!(scene, 0, 0, text = initial_text)
        @test begin
            for changed in ["test", rich("test"), L"test"]
                p.text = changed
                p.glyphindices[]
            end
            true
        end

        p = text!(scene, 0, 0, text = [initial_text])
        @test begin
            for changed in ["test", rich("test"), L"test"]
                p.text = [changed]
                p.glyphindices[]
            end
            true
        end
    end
end

@testset "text boundingboxes" begin
    @testset "empty string" begin
        scene = Scene(camera = campixel!)
        p = text!(scene, 30, 50, text = "")
        @test Makie.raw_glyph_boundingboxes(p) == Rect2d[]
        @test Makie.fast_glyph_boundingboxes(p) == Rect3d[]
        @test Makie.glyph_boundingboxes(p) == Rect2d[]
        @test length(Makie.fast_string_boundingboxes(p)) == 1
        @test Makie.fast_string_boundingboxes(p)[1] ≈ Rect3d(Point3d(NaN), Vec3d(0))
        @test Makie.string_boundingboxes(p) == [Rect3d(Point3d(30, 50, 0), Vec3d(0))]
        @test Makie.full_boundingbox(p) == Rect3d(Point3d(30, 50, 0), Vec3d(0))
    end

    @testset "single string" begin
        scene = Scene(camera = campixel!)
        p = text!(scene, 30, 50, text = "val")

        charbbs = [Rect2d(0, -3.0519999265670776, 7.0, 16.309999465942383), Rect2d(0, -3.0519999265670776, 7.783999919891357, 16.309999465942383), Rect2d(0, -3.0519999265670776, 3.1080000400543213, 16.309999465942383)]
        @test all(Makie.raw_glyph_boundingboxes(p) .≈ charbbs)
        charbbs = [Rect3d(0.0, 1.1920928955078125e-7, 0, 7.0, 16.309999465942383, 0), Rect3d(7.0, 1.1920928955078125e-7, 0.0, 7.783999919891357, 16.309999465942383, 0.0), Rect3d(14.784000396728516, 1.1920928955078125e-7, 0.0, 3.1080000400543213, 16.309999465942383, 0.0)]
        @test all(Makie.fast_glyph_boundingboxes(p) .≈ charbbs)
        @test all(Makie.glyph_boundingboxes(p) .≈ [bb + Point3d(30, 50, 0) for bb in charbbs])

        @test all(Makie.fast_string_boundingboxes(p) .≈ [Rect3d(0.0, 1.1920928955078125e-7, 0.0, 17.892000436782837, 16.309999465942383, 0.0)])
        @test all(Makie.string_boundingboxes(p) .≈ [Rect3d(30.0, 50.00000011920929, 0.0, 17.892000436782837, 16.309999465942383, 0.0)])

        @test Makie.full_boundingbox(p) ≈ Rect3d(30.0, 50.00000011920929, 0.0, 17.892000436782837, 16.309999465942383, 0.0)
    end

    @testset "multi string" begin
        scene = Scene(camera = campixel!)
        p = text!(scene, [30, 100, 50], [50, 20, 100], text = ["val", "b", ""])

        charbbs = [Rect2d(0.0, -3.0519999265670776, 7.0, 16.309999465942383), Rect2d(0.0, -3.0519999265670776, 7.783999919891357, 16.309999465942383), Rect2d(0.0, -3.0519999265670776, 3.1080000400543213, 16.309999465942383), Rect2d(0.0, -3.0519999265670776, 7.783999919891357, 16.309999465942383)]
        @test all(Makie.raw_glyph_boundingboxes(p) .≈ charbbs)
        charbbs = [Rect3d(0.0, 1.1920928955078125e-7, 0.0, 7.0, 16.309999465942383, 0.0), Rect3d(7.0, 1.1920928955078125e-7, 0.0, 7.783999919891357, 16.309999465942383, 0.0), Rect3d(14.784000396728516, 1.1920928955078125e-7, 0.0, 3.1080000400543213, 16.309999465942383, 0.0), Rect3d(0.0, 1.1920928955078125e-7, 0.0, 7.783999919891357, 16.309999465942383, 0.0)]
        @test all(Makie.fast_glyph_boundingboxes(p) .≈ charbbs)
        charbbs = [charbbs[1] + Point3d(30, 50, 0), charbbs[2] + Point3d(30, 50, 0), charbbs[3] + Point3d(30, 50, 0), charbbs[4] + Point3d(100, 20, 0)]
        @test all(Makie.glyph_boundingboxes(p) .≈ charbbs)

        stringbbs = [Rect3d(0.0, 1.1920928955078125e-7, 0.0, 17.892000436782837, 16.309999465942383, 0.0), Rect3d(0.0, 1.1920928955078125e-7, 0.0, 7.783999919891357, 16.309999465942383, 0.0), Rect3d(NaN, NaN, NaN, 0.0, 0.0, 0.0)]
        @test all(Makie.fast_string_boundingboxes(p) .≈ stringbbs)
        stringbbs = [Rect3d(30.0, 50.00000011920929, 0.0, 17.892000436782837, 16.309999465942383, 0.0), Rect3d(100.0, 20.00000011920929, 0.0, 7.783999919891357, 16.309999465942383, 0.0), Rect3d(50.0, 100.0, 0.0, 0.0, 0.0, 0.0)]
        @test all(Makie.string_boundingboxes(p) .≈ stringbbs)

        @test Makie.full_boundingbox(p) ≈ Rect3d(30.0, 20.00000011920929, 0.0, 77.78399991989136, 79.99999988079071, 0.0)
    end
end

@testset "Rich Text equality" begin
    for (a, b, c) in [
            (rich("A", rich("B", color = :gray)), rich("A", rich("B", color = :gray)), rich("A", rich("B", color = :green))),
            (
                rich("Chemists use notations like ", left_subsup("92", "238"), "U or PO", subsup("4", "3−")),
                rich("Chemists use notations like ", left_subsup("92", "238"), "U or PO", subsup("4", "3−")),
                rich("Chemists use notations like ", "U or PO", subsup("4", "3−")),
            ),
            (
                rich(
                    "H", subscript("2"), "O is the formula for ",
                    rich("water", color = :cornflowerblue, font = :italic)
                ),
                rich(
                    "H", subscript("2"), "O is the formula for ",
                    rich("water", color = :cornflowerblue, font = :italic)
                ),
                rich(
                    "H", subscript("2"), "O is the formula for ",
                    rich("water", color = :cornflowerblue, font = :bold)
                ),

            ),
        ]
        @test a == b
        @test a != c
        @test hash(a) == hash(b)
        @test hash(b) != hash(c)
        @test length(unique([a, b, c])) == 2
    end
end

@testset "align validation" begin
    @test_throws "Text align must be a two-element tuple, got :center" text(1, 2, align = :center)
    @test_throws "Vertical text align must be a Real or :top, :bottom, :center, :baseline. Got :centr" text(1, 2, align = (1, :centr))
    @test_throws "Horizontal text align must be a Real or :left, :right, :center. Got :centr" text(1, 2, align = (:centr, 1))
    @test_throws "Text align must be a two-element tuple, got :center" text(1:2, 3:4, text = ["A", "B"], align = [:center, :center])
    @test_throws "Vertical text align must be a Real or :top, :bottom, :center, :baseline. Got :centr" text(1:2, 3:4, text = ["A", "B"], align = [(:center, :centr), (:center, :center)])

    @test text(1, 2, align = (:center, :baseline)) isa Makie.FigureAxisPlot
    @test text(1, 2, align = Vec2f(0, 0)) isa Makie.FigureAxisPlot
    @test text(1:2, 3:4, text = ["A", "B"], align = [Vec2f(0, 0), Vec2f(1, 1)]) isa Makie.FigureAxisPlot
end

@testset "glyph layout updates" begin
    label(str, x) = [(str, Point2f(x)), ("a", Point2f(x))]

    @testset "skipped if only positions change" begin
        @testset "$(typeof(str))" for str in ("abc", L"x^2", rich("a", superscript("b")))
            obs = Observable{Any}(label(str, 0))
            p = text!(Scene(), obs)
            updates = Ref(0)
            map!(_ -> updates[] += 1, p, :input_text, :updates)
            @test p.updates[] == 1

            obs[] = label(deepcopy(str), 1)
            @test p.updates[] == 1
            @test p.positions[] == [Point(1, 1), Point(1, 1)]

            obs[] = label("abcd", 1)
            @test p.updates[] == 2
            @test length(p.glyphindices[]) == 5
        end
    end

    @testset "equal strings of different types" begin
        obs = Observable{Any}(label("\$x^2\$", 0))
        p = text!(Scene(), obs)
        @test length(p.glyphindices[]) == 6
        obs[] = label(L"x^2", 1)
        @test length(p.glyphindices[]) == 3
    end

    @testset "mutated text" begin
        strings = ["abc"]
        p = text!(Scene(), [Point2f(0)], text = strings)
        @test length(p.glyphindices[]) == 3
        strings[1] = "abcdef"
        p.text = strings
        @test length(p.glyphindices[]) == 6

        str = rich("abc", color = :red)
        p = text!(Scene(), Point2f(0), text = str)
        @test all(==(RGBAf(1, 0, 0, 1)), p.text_color[])
        str.attributes[:color] = :blue
        p.text = str
        @test all(==(RGBAf(0, 0, 1, 1)), p.text_color[])
    end
end
