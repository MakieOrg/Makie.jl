@testset "Event routing" begin
    middle(rect) = Tuple(Float64.(minimum(rect) .+ widths(rect) ./ 2))
    box(block) = block.layoutobservables.computedbbox[]
    move_to(f, position) = (events(f).mouseposition[] = Tuple(Float64.(position)))
    button(f, action) = (events(f).mousebutton[] = Makie.MouseButtonEvent(Mouse.left, action))
    wheel(f, step) = (events(f).scroll[] = (0.0, step))
    function click(f, position)
        move_to(f, position)
        button(f, Mouse.press)
        button(f, Mouse.release)
        return
    end
    centered_button(position; kw...) = Button(position; tellwidth = false, tellheight = false, kw...)
    function record_events(ax)
        types = MouseEventTypes.MouseEventType[]
        on(event -> (push!(types, event.type); Consume(false)), ax.mouseeventhandle.obs)
        return types
    end

    @testset "Only the topmost block gets a click" begin
        f = Figure(size = (400, 400))
        ax = Axis(f[1, 1])
        lower = centered_button(f[1, 1]; label = "lower", width = 200, height = 200)
        upper = centered_button(f[1, 1]; label = "upper", width = 50, height = 50)
        Makie.update_state_before_display!(f)
        types = record_events(ax)

        click(f, middle(box(upper)))
        @test (lower.clicks[], upper.clicks[]) == (0, 1)
        click(f, minimum(box(lower)) .+ 5)
        @test (lower.clicks[], upper.clicks[]) == (1, 1)
        @test types == [MouseEventTypes.downoutside, MouseEventTypes.downoutside]
        click(f, minimum(ax.scene.viewport[]) .+ 5)
        @test types[(end - 1):end] == [MouseEventTypes.leftclick, MouseEventTypes.leftup]
    end

    @testset "zindex decides which block is on top" begin
        f = Figure(size = (400, 400))
        raised = centered_button(f[1, 1]; label = "raised", zindex = 1)
        later = centered_button(f[1, 1]; label = "later")
        Makie.update_state_before_display!(f)
        click(f, middle(box(raised)))
        @test (raised.clicks[], later.clicks[]) == (1, 0)
    end

    @testset "A Button covers a Table" begin
        f = Figure(size = (400, 400))
        table = Table(f[1, 1]; data = (n = 1:100,), max_visible_rows = 10)
        cover = centered_button(f[1, 1]; label = "cover")
        Makie.update_state_before_display!(f)
        click(f, middle(box(cover)))
        @test (cover.clicks[], table.i_selected[]) == (1, 0)
        @test table.plot.hovered_row[] == 0
    end

    @testset "A covering block ends the hover below it" begin
        f = Figure(size = (400, 400))
        ax = Axis(f[1, 1])
        cover = centered_button(f[1, 1]; label = "cover")
        Makie.update_state_before_display!(f)
        types = record_events(ax)
        positions = Any[]
        on(position -> (push!(positions, position); Consume(false)), events(f).mouseposition)

        move_to(f, minimum(ax.scene.viewport[]) .+ 5)
        move_to(f, middle(box(cover)))
        move_to(f, minimum(ax.scene.viewport[]) .+ 5)
        @test types == [MouseEventTypes.enter, MouseEventTypes.out, MouseEventTypes.enter]
        @test length(positions) == 3
    end

    @testset "A drag stays with the block that got the press" begin
        f = Figure(size = (400, 400))
        ax = Axis(f[1, 1]; limits = (0, 10, 0, 10))
        cover = centered_button(f[1, 1]; label = "cover")
        Makie.update_state_before_display!(f)
        area = ax.scene.viewport[]
        move_to(f, minimum(area))
        button(f, Mouse.press)
        move_to(f, middle(box(cover)))
        button(f, Mouse.release)
        @test cover.clicks[] == 0
        @test maximum(ax.targetlimits[]) ≈ [5, 5] atol = 0.2
    end

    @testset "Nested ScrollAreas scroll from the inside out" begin
        f = Figure(size = (400, 400))
        outer = ScrollArea(f[1, 1]; scroll_speed = 10)
        inner = ScrollArea(outer[1, 1]; width = 300, height = 200, tellheight = true, contentpadding = 0, scroll_speed = 10)
        Box(inner[1, 1]; width = 100, height = 215)
        Box(outer[2, 1]; width = 100, height = 900)
        Makie.update_state_before_display!(f)
        move_to(f, middle(inner.scene.viewport[]))
        offsets = map([-1.0, -1.0, -1.0, 1.0]) do step
            wheel(f, step)
            return (inner.scroll[][2], outer.scroll[][2])
        end
        @test offsets == [(10, 0), (15, 0), (15, 10), (5, 10)]
    end

    @testset "Listeners of the figure's events run before or after all blocks" begin
        f = Figure(size = (400, 400))
        area = ScrollArea(f[1, 1]; scroll_speed = 10)
        Box(area[1, 1]; width = 100, height = 900)
        Makie.update_state_before_display!(f)
        move_to(f, middle(area.scene.viewport[]))
        offsets = Float32[]
        consume_first = Ref(false)
        on(_ -> (push!(offsets, area.scroll[][2]); Consume(consume_first[])), events(f).scroll; priority = 1)
        after = Ref(0)
        on(_ -> (after[] += 1; Consume(false)), events(f).scroll; priority = -1)

        wheel(f, -1.0)
        @test (area.scroll[][2], after[]) == (10, 0)
        consume_first[] = true
        wheel(f, -1.0)
        @test (area.scroll[][2], after[]) == (10, 0)
        consume_first[] = false
        wheel(f, 1.0)
        wheel(f, 1.0)
        @test (area.scroll[][2], after[]) == (0, 1)
        @test offsets == [0, 10, 10, 0]
    end

    @testset "Deleted blocks get no input" begin
        f = Figure(size = (400, 400))
        lower = centered_button(f[1, 1]; label = "lower")
        upper = centered_button(f[1, 1]; label = "upper")
        Makie.update_state_before_display!(f)
        position = middle(box(upper))
        delete!(upper)
        click(f, position)
        @test (lower.clicks[], upper.clicks[]) == (1, 0)
    end
end
