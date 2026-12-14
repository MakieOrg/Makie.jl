using Makie
using Makie: MouseButtonEvent, Mouse, receives_events
using Test

@testset "Tabs event isolation (shared events + receives_events)" begin
    f = Figure()
    t = Tabs(f[1, 1], ["A", "B"])
    Axis(t[1][1, 1])
    Axis(t[2][1, 1])
    s1, s2 = content_scene(t, 1), content_scene(t, 2)

    # Tabs share the figure's Events (no per-tab Events / event forwarding).
    @test events(s1) === events(f.scene)
    @test events(s2) === events(f.scene)

    # Isolation is by visibility: only the active tab is visible, and a hidden
    # scene is inert to the event router (`receives_events` short-circuits on
    # `visible[] == false`). Handlers that guard on `receives_events` or
    # `is_mouse_target` therefore fire only for the active tab.
    t.active[] = 1
    @test s1.visible[] == true
    @test s2.visible[] == false
    @test receives_events(s1) == true
    @test receives_events(s2) == false

    t.active[] = 2
    @test s1.visible[] == false
    @test s2.visible[] == true
    @test receives_events(s1) == false
    @test receives_events(s2) == true
end

@testset "a hidden ancestor makes the subtree inert" begin
    # Routing has to consider the whole ancestor chain, not just a scene's own
    # `visible[]`. A scene created while its parent was visible keeps its own
    # flag, and `unhide!` force-shows a Block's scene — so a subtree can be
    # invisible on screen while every flag inside it still says `true`.
    root = Scene(size = (400, 400))
    container = Scene(root; viewport = Observable(Makie.Recti(0, 0, 400, 400)), visible = true)
    child = Scene(container; viewport = Observable(Makie.Recti(100, 100, 200, 200)))
    root.events.mouseposition[] = (200.0, 200.0)
    @test receives_events(child) == true

    container.visible[] = false
    @test child.visible[] == true                 # own flag untouched
    @test Makie.scene_visible(child) == false     # but hidden through its parent
    @test receives_events(child) == false
    @test is_mouseinside(child)
    @test !is_mouse_target(child)

    container.visible[] = true
    @test receives_events(child) == true

    child.visible[] = false
    container.visible[] = false
    late_child = Scene(container)
    @test !Makie.scene_visible(late_child)
    container.visible[] = true
    @test !child.visible[]
    @test Makie.scene_visible(late_child)

    visible = Observable(false)
    bound_child = Scene(container; visible)
    @test !bound_child.visible[]
    visible[] = true
    @test bound_child.visible[]
end

@testset "Switching tabs cancels a Table scrollbar drag" begin
    fig = Figure(size = (480, 400))
    tabs = Tabs(fig[1, 1], ["Table", "Other"])
    table = Table(tabs[1][1, 1]; data = (n = collect(1:100),), max_visible_rows = 10)
    Makie.update_state_before_display!(fig)
    e = events(fig)
    geometry = table.plot.scrollbar_geometry[]
    thumb = Makie.thumb_rect(geometry)
    e.mouseposition[] = Tuple(thumb.origin .+ thumb.widths ./ 2)
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.press)
    @test table.plot.scrollbar_active[]

    tabs.active[] = 2
    @test !table.plot.scrollbar_active[]
    e.mouseposition[] = (thumb.origin[1] + 1, minimum(geometry.track)[2] - 50)
    @test table.scroll_offset[] == 0
    tabs.active[] = 1
    e.mouseposition[] = (thumb.origin[1] + 1, minimum(geometry.track)[2] - 60)
    @test table.scroll_offset[] == 0
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.release)
end

@testset "an inactive tab's Axis does not consume scroll" begin
    f = Figure(size = (600, 400))
    t = Tabs(f[1, 1], ["A", "B"])
    ax = Axis(t[1][1, 1])
    t[2].scrollable = true
    for i in 1:20
        Label(t[2][i, 1], "row $i")
        Makie.GridLayoutBase.rowsize!(t[2].layout, i, Makie.GridLayoutBase.Fixed(30))
    end
    Makie.update_state_before_display!(f)

    t.active[] = 2
    e = events(f.scene)
    e.mouseposition[] = Tuple(Float64.(minimum(ax.scene.viewport[]) .+ widths(ax.scene.viewport[]) ./ 2))
    @test receives_events(ax.scene) == false

    limits_before = ax.finallimits[]
    scroll_before = t[2].scroll[]
    e.scroll[] = (0.0, -3.0)
    @test ax.finallimits[] == limits_before        # hidden axis does not zoom
    @test t[2].scroll[] != scroll_before           # and does not swallow the event

    t.active[] = 1
    e.scroll[] = (0.0, -3.0)
    @test ax.finallimits[] != limits_before        # visible axis still zooms
end

labels_of(t) = [td.label[] for td in t.tabs]
closable_of(t) = [td.closable[] for td in t.tabs]

@testset "Tabs closable" begin
    f = Figure()
    t = Tabs(f[1, 1], ["A", "B", "C"]; closable = [true, false, true])
    scenes0 = [content_scene(t, i) for i in 1:3]

    # click the center of tab `slot`'s close glyph (the LineSegments plots are
    # the close ×s, in tab order; the separator is a `Lines`, not LineSegments)
    function click_close(slot)
        cps = filter(p -> p isa Makie.LineSegments, t.blockscene.plots)
        seg = cps[slot].positions[]
        cx = sum(p -> p[1], seg) / length(seg)
        cy = sum(p -> p[2], seg) / length(seg)
        e = t.blockscene.events
        e.mouseposition[] = (Float64(cx), Float64(cy))
        e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.press)
        return e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.release)
    end

    click_close(1)   # close "A"
    @test labels_of(t) == ["B", "C"]
    @test closable_of(t) == [false, true]        # per-tab state stays aligned
    # reindex: remaining tabs map to their original content scenes
    @test content_scene(t, 1) === scenes0[2]
    @test content_scene(t, 2) === scenes0[3]
end

@testset "Tabs close icon follows the font after closing the first tab" begin
    alternate_font = Makie.assetpath("fonts", "DejaVuSans.ttf")
    f = Figure(fonts = Attributes(alternate = alternate_font))
    t = Tabs(f[1, 1], ["A", "B"])
    remove_tab!(t, 1)

    icon_height() = let points = only(t.tabs).close_segments[]
        points[1][2] - points[2][2]
    end
    original_height = icon_height()
    t.font = :alternate
    extent = Makie.GlyphExtent(Makie.to_font(alternate_font), 'x')
    @test icon_height() ≈ Makie.height(extent.ink_bounding_box) * t.fontsize[]
    @test !isapprox(icon_height(), original_height)
end

@testset "Tabs setter API" begin
    f = Figure()
    t = Tabs(f[1, 1], ["A", "B"])
    @test length(t) == 2
    @test t.active[] == 1

    sf = add_tab!(t, "C"; activate = true, closable = false)   # closable forwarded to set_tab!
    @test length(t) == 3
    @test labels_of(t) == ["A", "B", "C"]
    @test t.active[] == 3
    @test content_scene(t, 3) === sf.scene
    @test closable_of(t) == [true, true, false]

    set_tab!(t, 3; label = "Z", closable = true)
    @test labels_of(t) == ["A", "B", "Z"]

    set_tab!(t, 1; closable = false)
    @test closable_of(t) == [false, true, true]

    remove_tab!(t, 3)
    @test length(t) == 2
    @test t.active[] == 2                         # clamped down from removed tab

    remove_tab!(t, 1)
    remove_tab!(t, 1)
    @test length(t) == 0
    @test t.active[] == 0                         # no tabs -> no active tab

    add_tab!(t, "back")
    @test t.active[] == 1                         # first tab on empty becomes active
end

@testset "Tabs follow the theme's colors" begin
    colors = Makie.derive_colors(accent = :crimson, background = :black)
    with_theme(colors = colors) do
        t = Tabs(Figure()[1, 1], ["a", "b"])
        @test to_color(t.tabcolor_active[]) == to_color(colors.background)
        @test to_color(t.labelcolor_active[]) == to_color(colors.text)
        @test to_color(t.labelcolor_inactive[]) == to_color(colors.text_muted)
        @test to_color(t.separator_color[]) == to_color(colors.border)
    end
end

@testset "Tabs use custom font collections" begin
    family = "TeX Gyre Heros Makie"
    tabs = Tabs(Figure()[1, 1], ["Custom"]; font = :custom, fonts = Attributes(custom = family))
    label = tabs.tabs[1].plots[2]
    @test all(==(Makie.to_font(family)), label.glyph_fonts[])
    @test tabs.close_glyph_extent[] == Makie.GlyphExtent(Makie.to_font(family), 'x')
end

@testset "Input outside an ancestor viewport" begin
    root = Scene(size = (400, 400))
    parent = Scene(root; viewport = Rect2i(50, 50, 200, 200))
    child = Scene(parent; viewport = Rect2i(200, 200, 100, 100))
    e = events(root)
    e.mouseposition[] = (275.0, 275.0)
    @test is_mouseinside(child; clip = false)
    @test !is_mouseinside(child)
    @test receives_events(child)
    @test !is_mouse_target(child)

    e.mouseposition[] = (225.0, 225.0)
    @test is_mouseinside(child)
    @test is_mouse_target(child)
    @test is_mouse_target(parent)

    # Touching viewport edges leave a zero-width intersection.
    parent.viewport[] = Rect2i(50, 50, 150, 200)
    e.mouseposition[] = (200.0, 225.0)
    @test is_mouseinside(child; clip = false)
    @test !is_mouseinside(child)
    @test !is_mouse_target(child)
end

@testset "Modal blocks pointer input without changing containment" begin
    f = Figure()
    sibling = Scene(f.scene)
    modal = Modal(f; width = 240, height = 180)
    e = events(f)
    e.mouseposition[] = (20.0, 20.0)
    @test receives_events(sibling)
    open!(modal)
    @test is_mouseinside(sibling)
    @test !is_mouse_target(sibling)
    @test is_mouse_target(modal.overlay)
    @test is_mouse_target(f)
    @test !receives_events(sibling)
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.press)
    @test !modal.open[]
    @test receives_events(sibling)
    @test is_mouse_target(sibling)
end

@testset "A Modal covers the button of a Menu below it" begin
    # A click inside the modal, where a menu of the window lies under it, must
    # not reach that menu: it would toggle open behind the modal and swallow
    # the release meant for the modal's own menus.
    f = Figure(size = (600, 400))
    menu = Menu(f[1, 1]; options = ["a", "b"], width = 150)
    modal = Modal(f; width = 400, height = 300)
    Makie.update_state_before_display!(f)
    open!(modal)
    e = events(f)
    bb = menu.layoutobservables.computedbbox[]
    e.mouseposition[] = Tuple(Float64.(bb.origin .+ bb.widths ./ 2))
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.press)
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.release)
    @test modal.open[]
    @test !menu.is_open[]
    # Without the modal the same click opens it.
    close!(modal)
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.press)
    e.mousebutton[] = MouseButtonEvent(Mouse.left, Mouse.release)
    @test menu.is_open[]
end

@testset "A Modal renders above blocks and Menu lists created after it" begin
    f = Figure(size = (600, 400))
    modal = Modal(f; width = 300, height = 200)
    ax = Axis(f[1, 1])
    menu = Menu(f[2, 1]; options = ["a", "b"])
    Makie.update_state_before_display!(f)
    menu.is_open[] = true
    open!(modal)
    # Scenes render in tree order, so the modal has to come last among its siblings
    @test last(f.scene.children) === modal.blockscene
    @test Makie.find_topmost_cover(f.scene, Point2f(300, 200)) === modal.overlay
end

@testset "Blocks render above siblings with a lower zindex" begin
    f = Figure()
    front = Box(f[1, 1]; zindex = 1)
    back = Box(f[1, 1])
    @test front.zindex[] == 1
    @test last(f.scene.children) === front.blockscene
    # A user zindex also overrides the Modal default
    modal = Modal(f; zindex = 0)
    later = Box(f[1, 1])
    order(b) = findfirst(s -> s === b.blockscene, f.scene.children)
    @test order(later) > order(modal)
end

@testset "An open Menu list hides with its block" begin
    f = Figure()
    menu = Menu(f[1, 1]; options = ["a", "b"])
    Makie.update_state_before_display!(f)
    menu.is_open[] = true
    @test menu.menuscene.visible[]
    Makie.hide!(menu)
    @test !menu.menuscene.visible[]
    Makie.unhide!(menu)
    @test menu.menuscene.visible[]
end
