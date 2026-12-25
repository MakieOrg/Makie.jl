@testset "Strokes of displayed plots: $plotfun" for plotfun in (mesh!, surface!)
    function stroke_scene(; strokewidth, color = :orange)
        scene = Scene(size = (200, 200), camera = campixel!)
        args = plotfun === mesh! ? (Rect2f(20, 20, 120, 120),) : (20:40:140, 20:40:140, zeros(4, 4))
        plot = plotfun(scene, args...; color = to_color(color), strokewidth, shading = NoShading)
        # Covers a part of `plot`, because it was added later
        mesh!(scene, Rect2f(80, 80, 100, 100); color = :blue, shading = NoShading)
        return scene, plot
    end
    function picture(scene)
        display(edisplay, App(scene))
        return colorbuffer(scene)
    end
    plain, stroked, green = map(((0, :orange), (8, :orange), (8, :green))) do (strokewidth, color)
        return picture(first(stroke_scene(; strokewidth, color)))
    end
    @test allunique((plain, stroked, green))

    scene, plot = stroke_scene(strokewidth = 0)
    @test picture(scene) == plain
    for (strokewidth, expected) in ((8, stroked), (0, plain), (8, stroked))
        plot.strokewidth = strokewidth
        @test colorbuffer(scene) == expected
    end
    plot.color = to_color(:green)
    @test colorbuffer(scene) == green

    scene, plot = stroke_scene(strokewidth = 0)
    pages = open_page(), open_page()
    try
        foreach(((page, server),) -> display(page, App(scene)), pages)
        @test length(scene.current_screens) == 2
        @test all(screen -> colorbuffer(screen) == plain, scene.current_screens)
        plot.strokewidth = 8
        @test all(screen -> colorbuffer(screen) == stroked, scene.current_screens)
        # Another page can still be opened
        page, server = open_page()
        pages = (pages..., (page, server))
        display(page, App(scene))
        @test colorbuffer(last(scene.current_screens)) == stroked
    finally
        for (page, server) in pages
            close(page)
            close(server)
        end
    end
end
