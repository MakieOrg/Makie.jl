@testset "Mouse input in transformed scenes" begin
    frame = Makie.frame_translation(Vec2f(40, -30)) * Makie.frame_rotation(pi / 2, Point2f(200, 200)) * Makie.frame_scaling(0.5f0, Point2f(200, 200))
    transformed_parent() = Scene(Scene(size = (400, 400), camera = campixel!); camera = campixel!, clip = nothing, frame_transform = frame)
    bbox = Observable(Rect2f(50, 50, 300, 200))
    middle(rect) = minimum(rect) .+ widths(rect) ./ 2
    function move_to(parent, position)
        events(parent).mouseposition[] = Tuple(Makie.transform_px(frame, position))
        return
    end
    button(parent, action) = (events(parent).mousebutton[] = Makie.MouseButtonEvent(Mouse.left, action))
    function click(parent, position)
        move_to(parent, position)
        button(parent, Mouse.press)
        button(parent, Mouse.release)
        return
    end

    @testset "Legend" begin
        parent = transformed_parent()
        plots = [lines!(parent, [0, 1], [0, 1]) for _ in 1:2]
        legend = Legend(parent, plots, ["a", "b"]; bbox)
        labels = filter(x -> x isa Label, [content.content for gl in legend.grid.content for content in gl.content.content])
        click(parent, middle(labels[2].layoutobservables.computedbbox[]))
        @test [plot.visible[] for plot in plots] == [true, false]
    end

    @testset "Table" begin
        parent = transformed_parent()
        table = Table(parent; data = (n = collect(1:100),), max_visible_rows = 5, bbox)
        box = table.plot.bbox[]
        header, rows = table.plot.header.height[], table.plot.row_height_vec[]
        click(parent, Point2f(left(box) + 10, top(box) - header - sum(rows[1:2]) - rows[3] / 2))
        @test table.i_selected[] == 3

        bar = table.plot.scrollbar_geometry[]
        move_to(parent, middle(Makie.thumb_rect(bar)))
        button(parent, Mouse.press)
        move_to(parent, Point2f(middle(bar.track)[1], bottom(bar.track) - 50))
        button(parent, Mouse.release)
        @test table.scroll_offset[] == 95
    end

    @testset "Card" begin
        parent = transformed_parent()
        card = Card(parent; title = "Card", foldable = true, bbox)
        header = card.headerrect[]
        click(parent, minimum(header) .+ Vec2f(10, height(header) / 2))
        @test !card.open[]
    end

    @testset "Tabs" begin
        parent = transformed_parent()
        tabs = Tabs(parent, ["a", "b", "c"]; bbox)
        click(parent, minimum(tabs.tabs[2].rect[]) .+ 3)
        @test tabs.active[] == 2
        move_to(parent, middle(tabs.tabs[3].close_rect[]))
        @test tabs.close_hovered[] == 3
        click(parent, middle(tabs.tabs[3].close_rect[]))
        @test length(tabs.tabs) == 2
    end

    @testset "Menu" begin
        parent = transformed_parent()
        menu = Menu(parent; options = ["a", "b", "c"], bbox = Observable(Rect2f(100, 200, 200, 30)))
        Makie.update_state_before_display!(menu)
        click(parent, middle(menu.layoutobservables.computedbbox[]))
        @test menu.is_open[]
        click(parent, middle(menu.menuscene.viewport[]))
        @test menu.selection[] == "b"
    end

    @testset "Modal" begin
        parent = transformed_parent()
        modal = Modal(parent; title = "Modal")
        Makie.open!(modal)
        click(parent, middle(modal.body_rect[]))
        @test isopen(modal)
        click(parent, middle(modal.close_rect[]))
        @test !isopen(modal)
        Makie.open!(modal)
        events(parent).keyboardbutton[] = Makie.KeyEvent(Keyboard.escape, Keyboard.press)
        @test !isopen(modal)
    end

    @testset "ScrollArea" begin
        parent = transformed_parent()
        area = ScrollArea(parent; bbox, contentpadding = 0)
        Box(area[1, 1]; width = 100, height = 1000)
        viewport = area.scene.viewport[]
        corner = Point2f(right(viewport) - 2, top(viewport) - 5)
        move_to(parent, corner)
        button(parent, Mouse.press)
        move_to(parent, corner .- Vec2f(0, 80))
        button(parent, Mouse.release)
        @test area.scroll[] ≈ Vec2f(0, 400)
    end

    @testset "Axis scroll zoom" begin
        parent = transformed_parent()
        ax = Axis(parent; bbox, limits = (0, 10, 0, 10))
        Makie.update_state_before_display!(ax)
        viewport = ax.scene.viewport[]
        move_to(parent, minimum(viewport) .+ 0.25 .* widths(viewport))
        events(parent).scroll[] = (0.0, 1.0)
        limits = ax.targetlimits[]
        @test widths(limits)[1] < 10
        @test minimum(limits) .+ 0.25 .* widths(limits) ≈ [2.5, 2.5]
    end

    @testset "2D camera" begin
        parent = transformed_parent()
        scene = Scene(parent; viewport = Rect2i(100, 100, 200, 200))
        cam = cam2d!(scene; panbutton = Mouse.left)
        update_cam!(scene, cam, Rect2f(0, 0, 10, 10))
        move_to(parent, Point2f(150, 150))
        events(parent).scroll[] = (0.0, 1.0)
        area = cam.area[]
        @test widths(area)[1] < 10
        @test Vec2f(minimum(area) .+ 0.25 .* widths(area)) ≈ Vec2f(2.5)

        button(parent, Mouse.press)
        move_to(parent, Point2f(170, 150))
        button(parent, Mouse.release)
        @test Vec2f(minimum(cam.area[])) ≈ Vec2f(minimum(area) .- Vec2(0.1 * widths(area)[1], 0))
    end
end
