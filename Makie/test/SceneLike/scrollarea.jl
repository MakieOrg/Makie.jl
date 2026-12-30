@testset "refresh_contentsize! is idempotent" begin
    f = Figure()
    sf = ScrollArea(f.scene; bbox = Observable(Rect2f(0, 0, 300, 300)))
    Button(sf[1, 1]; label = "x", width = 80, height = 20)
    Makie.update_state_before_display!(f)

    first = refresh_contentsize!(sf)
    @test refresh_contentsize!(sf) == first
    @test sf.contentsize[] == first
end

@testset "ScrollArea keeps child visibility separate from clipping" begin
    f = Figure(size = (400, 400))
    area = ScrollArea(f.scene; bbox = Observable(Rect2f(25, 100, 160, 110)))
    buttons = [Button(area[i, 1]; label = "Row $i", width = 100, height = 30) for i in 1:8]
    Makie.update_state_before_display!(f)
    @test Makie.scene_visible(first(buttons).blockscene)
    @test last(buttons).blockscene.visible[]
    e = events(f)
    function center(block)
        box = block.layoutobservables.computedbbox[]
        transform = Makie.cumulative_frame_transform(block.blockscene)
        return Tuple(Makie.transform_px(transform, Makie.origin(box) .+ widths(box) ./ 2))
    end
    e.mouseposition[] = center(last(buttons))
    @test !is_mouse_target(last(buttons).blockscene)

    area.visible = false
    @test first(buttons).blockscene.visible[]
    @test !Makie.receives_events(first(buttons).blockscene)
    area.visible = true
    @test Makie.receives_events(first(buttons).blockscene)

    Makie.hide!(first(buttons))
    area.scroll[] = Vec2f(0, area.contentsize[][2])
    @test !first(buttons).blockscene.visible[]
    e.mouseposition[] = center(last(buttons))
    @test is_mouse_target(last(buttons).blockscene)
    area.scroll[] = Vec2f(0, 0)
    @test !first(buttons).blockscene.visible[]
end

@testset "Scrolling moves blocks without a new layout" begin
    f = Figure(size = (400, 400))
    area = ScrollArea(f.scene; bbox = Observable(Rect2f(50, 100, 200, 100)), contentpadding = 0)
    buttons = [Button(area[i, 1]; label = "Row $i", width = 100, height = 50) for i in 1:10]
    rowgap!(area.layout, 0)
    Makie.update_state_before_display!(f)
    boxes = [button.layoutobservables.computedbbox[] for button in buttons]
    area.scroll[] = Vec2f(0, 150.5)
    @test [button.layoutobservables.computedbbox[] for button in buttons] == boxes

    clicked = Int[]
    foreach(i -> on(_ -> push!(clicked, i), buttons[i].clicks), 1:10)
    for y in (195, 105)
        events(f).mouseposition[] = (100, y)
        events(f).mousebutton[] = Makie.MouseButtonEvent(Mouse.left, Mouse.press)
        events(f).mousebutton[] = Makie.MouseButtonEvent(Mouse.left, Mouse.release)
    end
    @test clicked == [4, 5]
end

@testset "Menu lists stay inside a scrolled ScrollArea" begin
    f = Figure(size = (400, 400))
    area = ScrollArea(f.scene; bbox = Observable(Rect2f(50, 100, 200, 200)), contentpadding = 0)
    Box(area[1, 1]; width = 100, height = 300)
    menu = Menu(area[2, 1]; options = 1:4, width = 100, height = 30)
    Box(area[3, 1]; width = 100, height = 300)
    rowgap!(area.layout, 0)
    Makie.update_state_before_display!(f)
    # The menu is at the bottom, then at the top of the visible part.
    area.scroll[] = Vec2f(0, 135)
    menu.is_open = true
    @test bottom(menu.menuscene.viewport[]) == top(menu.layoutobservables.computedbbox[])
    menu.is_open = false
    area.scroll[] = Vec2f(0, 295)
    menu.is_open = true
    @test top(menu.menuscene.viewport[]) == bottom(menu.layoutobservables.computedbbox[])
end

@testset "Hiding an ancestor cancels a ScrollArea scrollbar drag" begin
    f = Figure(size = (400, 400))
    parent = Scene(f.scene; camera = campixel!)
    area = ScrollArea(parent; bbox = Observable(Rect2f(25, 100, 160, 110)))
    for i in 1:8
        Button(area[i, 1]; label = "Row $i", width = 100, height = 30)
    end
    viewport = area.scene.viewport[]
    x = maximum(viewport)[1] - area.scrollbar_size[] / 2
    y = maximum(viewport)[2] - 8
    e = events(f)
    e.mouseposition[] = (x, y)
    e.mousebutton[] = Makie.MouseButtonEvent(Mouse.left, Mouse.press)
    e.mouseposition[] = (x, y - 10)
    before_hide = area.scroll[]
    @test before_hide[2] > 0

    parent.visible[] = false
    parent.visible[] = true
    e.mouseposition[] = (x, y - 30)
    @test area.scroll[] == before_hide
    e.mousebutton[] = Makie.MouseButtonEvent(Mouse.left, Mouse.release)
end

@testset "Escape closes a Modal unless it opts out" begin
    f = Figure()
    m = Modal(f; title = "t")
    kept = Modal(f; dismiss_on_escape = false)
    e = events(f)
    escape() = (
        e.keyboardbutton[] = Makie.KeyEvent(Keyboard.escape, Keyboard.press);
        e.keyboardbutton[] = Makie.KeyEvent(Keyboard.escape, Keyboard.release)
    )
    Makie.update_state_before_display!(f)
    escape()                       # nothing open: nothing happens
    @test !isopen(m)
    open!(m)
    escape()
    @test !isopen(m)
    open!(kept)
    escape()
    @test isopen(kept)
end

@testset "Modal closes on its close button and on the backdrop" begin
    f = Figure(size = (600, 400))
    m = Modal(f; title = "t", width = 300, height = 200)
    open!(m)
    Makie.update_state_before_display!(f)
    e = events(f)
    click() = (
        e.mousebutton[] = Makie.MouseButtonEvent(Mouse.left, Mouse.press);
        e.mousebutton[] = Makie.MouseButtonEvent(Mouse.left, Mouse.release)
    )
    center(r) = Tuple(r.origin .+ r.widths ./ 2)

    e.mouseposition[] = center(m.close_rect[])
    @test m.close_color[] == Makie.to_color(m.closecolor_hover[])
    e.mouseposition[] = center(m.body_rect[])
    @test m.close_color[] == Makie.to_color(m.closecolor[])
    click()
    @test isopen(m)
    e.mouseposition[] = (5.0, 5.0)
    click()
    @test !isopen(m)
    m.dismiss_on_backdrop_click = false
    open!(m)
    click()
    @test isopen(m)

    # The close button follows a size change.
    m.width = 400
    Makie.update_state_before_display!(f)
    e.mouseposition[] = center(m.close_rect[])
    click()
    @test !isopen(m)
end

@testset "Modal auto-sizes to content and honours min/max_size" begin
    f = Figure()
    m = Modal(f; min_size = (200, 60), max_size = (200, 200), title = "t")
    open!(m)

    add_rows!(n) = replace_content!(m) do sf
        for i in 1:n
            Button(sf[i, 1]; label = "b$i", width = 100, height = 20)
        end
    end

    add_rows!(2)
    Makie.update_state_before_display!(f)
    small = m.content.layoutobservables.computedbbox[].widths[2]

    add_rows!(5)
    Makie.update_state_before_display!(f)
    mid = m.content.layoutobservables.computedbbox[].widths[2]
    @test mid > small

    # Back to the smaller list: no stale rows, so it shrinks back exactly.
    add_rows!(2)
    Makie.update_state_before_display!(f)
    @test m.content.layoutobservables.computedbbox[].widths[2] ≈ small

    # Well past max_size: body and its content viewport are clamped.
    add_rows!(40)
    Makie.update_state_before_display!(f)
    @test m.content.layoutobservables.computedbbox[].widths[2] <= 200
end

@testset "replace_content! leaves no empty tracks behind" begin
    f = Figure()
    m = Modal(f; title = "t")
    open!(m)

    for n in (6, 2, 9, 1)
        replace_content!(m) do sf
            for i in 1:n
                Button(sf[i, 1]; label = "b$i", width = 60, height = 18)
            end
        end
        Makie.update_state_before_display!(f)
        @test length(contents(m.layout)) == n
        @test size(m.layout) == (n, 1)
    end
end

@testset "replace_content! deletes blocks inside nested grids" begin
    f = Figure()
    m = Modal(f; title = "t")
    open!(m)

    # A nested GridLayout is ordinary content. `delete_layoutable!` only
    # detaches the grid, so without a recursive delete its blocks keep their
    # scenes and every rebuild stacks another copy on top of the last.
    build!(labels) = replace_content!(m) do sf
        Label(sf[1, 1], "header")
        inner = GridLayout(sf[2, 1])
        for (i, l) in enumerate(labels)
            Checkbox(inner[1, 2i - 1]; checked = false)
            Label(inner[1, 2i], l)
        end
    end

    # Each block owns a scene under the content scene; an orphaned block keeps
    # its scene and goes on rendering, so this counts what is actually drawn.
    nblocks() = length(m.container.blockscene.children)

    build!(["a", "b"])
    Makie.update_state_before_display!(f)
    first_count = nblocks()
    @test first_count == 5          # header + 2 * (checkbox + label)

    build!(["a", "b"])
    Makie.update_state_before_display!(f)
    @test nblocks() == first_count  # rebuilt, not accumulated

    build!(["x"])
    Makie.update_state_before_display!(f)
    @test nblocks() == 3
end

@testset "Menu label is drawn inside its box within a Modal" begin
    # Block content is laid out in window-absolute coordinates. The Menu's
    # label used `space = :pixel`, which a Modal's offset content scene then
    # shifted out of the menu box (and off the modal), leaving it blank.
    f = Figure(size = (500, 300))
    modal = Modal(f; title = "t")
    menu = Ref{Menu}()
    replace_content!(modal) do sf
        menu[] = Menu(sf.layout[1, 1]; options = ["x", "y", "z"], default = 2, width = 120)
    end
    open!(modal)
    Makie.update_state_before_display!(f)
    label = only(p for p in menu[].blockscene.plots[2].plots if p isa Makie.Text)
    @test only(label.text[]) == "y"
    bb = Makie.boundingbox(label, :pixel)   # relative to the scene's viewport
    offset = minimum(menu[].blockscene.viewport[])
    lo = offset .+ Vec2f(minimum(bb)[1], minimum(bb)[2])
    hi = offset .+ Vec2f(maximum(bb)[1], maximum(bb)[2])
    box = menu[].layoutobservables.computedbbox[]
    @test all(minimum(box) .<= lo) && all(hi .<= maximum(box))
    # sized to the label, not stretched by the editable text's caret
    @test height(box) < 40
end

@testset "Sliders in a ScrollArea follow the pointer" begin
    f = Figure(size = (400, 400))
    area = ScrollArea(f.scene; bbox = Observable(Rect2f(60, 100, 300, 110)))
    slider = Slider(area[1, 1]; range = 0:100, width = 200)
    interval = IntervalSlider(area[2, 1]; range = 0:100, startvalues = (20, 80), width = 200)
    Makie.update_state_before_display!(f)
    e = events(f)
    # The window position at `fraction` of the block's track
    function at(block, fraction)
        box = block.layoutobservables.computedbbox[]
        radius = widths(box)[2] / 2
        return Tuple(minimum(box) .+ Vec2f(radius + fraction * (widths(box)[1] - 2radius), radius))
    end

    e.mouseposition[] = at(slider, 0.5)
    e.mousebutton[] = Makie.MouseButtonEvent(Mouse.left, Mouse.press)
    @test slider.value[] == 50
    e.mouseposition[] = at(slider, 0.75)
    @test slider.value[] == 75
    e.mousebutton[] = Makie.MouseButtonEvent(Mouse.left, Mouse.release)

    # The second move reports `over`, which selects the lower end of the interval.
    e.mouseposition[] = at(interval, 0.19)
    e.mouseposition[] = at(interval, 0.2)
    e.mousebutton[] = Makie.MouseButtonEvent(Mouse.left, Mouse.press)
    e.mouseposition[] = at(interval, 0.4)
    @test interval.interval[] == (40, 80)
    e.mousebutton[] = Makie.MouseButtonEvent(Mouse.left, Mouse.release)
    @test interval.interval[] == (40, 80)
end
