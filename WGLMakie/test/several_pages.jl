@testset "Changed plots on a page opened later" begin
    points = [Point2f(40, 40), Point2f(100, 160), Point2f(160, 60)]
    values = [x * y for x in 1:4, y in 1:4]
    box = Rect2f(20, 20, 80, 80)
    plots = [
        # function, arguments, attributes, changes
        (scatter!, (points,), (; markersize = 30), (; arg1 = points[1:2], color = :red)),
        (lines!, (points,), (; linewidth = 10), (; arg1 = points ./ 2, color = :red)),
        (text!, (Point2f(20, 100),), (; text = "abc", fontsize = 40), (; text = "Q", color = :red)),
        (mesh!, (box,), (; shading = NoShading), (; arg1 = Circle(Point2f(100), 60.0f0), color = :red)),
        (surface!, (20:40:140, 20:40:140, 0values), (; color = values, shading = NoShading), (; colormap = :reds)),
        (image!, (20 .. 180, 20 .. 180, values), (;), (; colormap = :reds)),
    ]
    function show_page(scene)
        page, server = open_page()
        display(page, App(scene))
        return page, server
    end
    function close_page((page, server))
        close(page)
        return close(server)
    end

    @testset "$plotfun" for (plotfun, args, attributes, changes) in plots
        scene = Scene(size = (200, 200), camera = campixel!)
        plot = plotfun(scene, args...; attributes...)
        pages = [show_page(scene)]
        try
            before = copy(colorbuffer(scene.current_screens[1]))
            Makie.update!(plot; changes...)
            changed = copy(colorbuffer(scene.current_screens[1]))
            @test changed != before
            push!(pages, show_page(scene))
            @test colorbuffer(scene.current_screens[2]) == changed
            # Both pages get later changes
            Makie.update!(plot; visible = false)
            hidden = [copy(colorbuffer(screen)) for screen in scene.current_screens]
            @test hidden[1] == hidden[2] != changed
        finally
            foreach(close_page, pages)
        end
    end

    @testset "Changes while the page loads" begin
        scene = Scene(size = (200, 200), camera = campixel!)
        plot = scatter!(scene, points; markersize = 30, color = :red)
        pages = [show_page(scene)]
        try
            colorbuffer(scene)
            opening = @async show_page(scene)
            @test Bonito.wait_for(() -> length(scene.current_screens) == 2) == :success
            plot.color = :green
            push!(pages, fetch(opening))
            @test allequal([copy(colorbuffer(screen)) for screen in scene.current_screens])
        finally
            foreach(close_page, pages)
        end
    end
end
