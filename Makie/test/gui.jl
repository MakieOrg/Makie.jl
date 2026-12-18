@testset "GUIState creation and management" begin
    # GUI requires gui=true in figure attributes or theme
    f = Figure(; gui = true)
    ax = Axis(f[1, 1])
    pl = scatter!(ax, rand(10), label = "test")

    # Initially no GUI elements (not yet displayed)
    @test isnothing(f.gui_state.hovermenu)

    # Add GUI
    Makie.add_gui!(f, ax, pl)

    # Now has hovermenu
    @test !isnothing(f.gui_state.hovermenu)

    # Adding GUI again should not duplicate
    hovermenu_before = f.gui_state.hovermenu
    Makie.add_gui!(f, ax, pl)
    @test f.gui_state.hovermenu === hovermenu_before

    # Remove GUI
    Makie.remove_gui!(f)
    @test isnothing(f.gui_state.hovermenu)
end

@testset "add_gui! with FigureAxisPlot" begin
    # Test with FigureAxisPlot and figure=(; gui=true)
    fap = scatter(rand(10), rand(10), label = "Points"; figure = (; gui = true))
    result = Makie.add_gui!(fap)

    # Should return same FigureAxisPlot
    @test result === fap
    @test result isa Makie.FigureAxisPlot

    # Figure should have hovermenu
    @test !isnothing(fap.figure.gui_state.hovermenu)
end

@testset "Legend attributes" begin
    # Test that legend gets correct labels from plots
    f, ax, pl = scatter(
        rand(10), label = "My Scatter";
        figure = (; legend = (position = :lt, title = "Test Legend"))
    )
    lines!(ax, rand(10), label = "My Line")
    Makie.add_gui!(f, ax, pl)

    legend = f.gui_state.legend
    @test !isnothing(legend)
    @test legend isa Legend

    # Check title was passed through (stored in entrygroups)
    @test legend.entrygroups[][1][1] == "Test Legend"

    # Check position (overlay at left-top means halign=:left, valign=:top)
    @test legend.halign[] == :left
    @test legend.valign[] == :top

    # Test legend with grid position
    f2, ax2, pl2 = scatter(
        rand(10), label = "Grid Legend";
        figure = (; legend = (position = [1, 2],))
    )
    Makie.add_gui!(f2, ax2, pl2)
    legend2 = f2.gui_state.legend
    @test !isnothing(legend2)
    # Grid position legend should be in layout, not overlay
    # For grid positions, tellwidth defaults to Automatic (which behaves as true)
    @test legend2.tellwidth[] isa Makie.Automatic

    # Test legend with margin (overlay only)
    f3, ax3, pl3 = scatter(
        rand(10), label = "Margin Test";
        figure = (; legend = (position = :rt, margin = (20, 20, 20, 20)))
    )
    Makie.add_gui!(f3, ax3, pl3)
    legend3 = f3.gui_state.legend
    @test !isnothing(legend3)
    @test legend3.margin[] == (20, 20, 20, 20)

    # Test unique and merge options
    f4 = Figure(; legend = (position = :lt, unique = true, merge = true))
    ax4 = Axis(f4[1, 1])
    scatter!(ax4, rand(10), label = "Same")
    scatter!(ax4, rand(10), label = "Same")  # duplicate label
    lines!(ax4, rand(10), label = "Same")    # same label, different plot type
    Makie.add_gui!(f4, ax4, first(ax4.scene.plots))
    legend4 = f4.gui_state.legend
    @test !isnothing(legend4)
    # With unique=true and merge=true, should have fewer entries
end

@testset "A labeled plot added after display gets a legend" begin
    count_legends(f) = count(x -> x isa Legend, f.content)
    entry_labels(legend) = [entry.label for entry in legend.entrygroups[][1][2]]

    # No plots when the figure is displayed
    f = Figure(; legend = (position = :lt,))
    ax = Axis(f[1, 1])
    Makie.update_state_before_display!(f)
    @test isnothing(f.gui_state.legend)
    # Displaying again doesn't wait twice
    listener = f.gui_state.legend_listener
    Makie.update_state_before_display!(f)
    @test f.gui_state.legend_listener === listener
    scatter!(ax, rand(5); label = "first")
    @test f.gui_state.legend isa Legend
    @test entry_labels(f.gui_state.legend) == ["first"]
    lines!(ax, rand(5); label = "second")
    @test count_legends(f) == 1
    @test entry_labels(f.gui_state.legend) == ["first", "second"]

    # Only unlabeled plots at display: no empty legend takes layout space
    f2, ax2, _ = lines(rand(5); figure = (; legend = (position = (1, 2),)))
    Makie.update_state_before_display!(f2)
    @test isnothing(f2.gui_state.legend)
    @test size(f2.layout) == (1, 1)
    scatter!(ax2, rand(5); label = "late")
    @test f2.gui_state.legend isa Legend
    @test size(f2.layout) == (1, 2)

    # remove_gui! stops waiting
    f3 = Figure(; legend = true)
    ax3 = Axis(f3[1, 1])
    Makie.update_state_before_display!(f3)
    Makie.remove_gui!(f3)
    scatter!(ax3, rand(5); label = "a")
    @test isnothing(f3.gui_state.legend)
    @test count_legends(f3) == 0

    # Deleting the axis removes the waiting listener
    f4 = Figure(; legend = true)
    ax4 = Axis(f4[1, 1])
    Makie.update_state_before_display!(f4)
    onplot = ax4.scene.onplot
    @test length(Makie.Observables.listeners(onplot)) == 1
    delete!(ax4)
    @test isempty(Makie.Observables.listeners(onplot))
end

@testset "Colorbar attributes" begin
    # Test colorbar with label
    f, ax, pl = heatmap(
        rand(10, 10);
        figure = (; colorbar = (position = [1, 2], label = "Heat Values"))
    )
    Makie.add_gui!(f, ax, pl)

    colorbar = f.gui_state.colorbar
    @test !isnothing(colorbar)
    @test colorbar isa Colorbar
    @test colorbar.label[] == "Heat Values"

    # Test colorbar overlay position
    f2, ax2, pl2 = scatter(
        rand(10), color = 1:10;
        figure = (; colorbar = (position = :rt,))
    )
    Makie.add_gui!(f2, ax2, pl2)
    colorbar2 = f2.gui_state.colorbar
    @test !isnothing(colorbar2)
    @test colorbar2.halign[] == :right
    @test colorbar2.valign[] == :top

    # Test colorbar with margin (overlay only)
    f3, ax3, pl3 = scatter(
        rand(10), color = 1:10;
        figure = (; colorbar = (position = :lt, margin = (10, 60, 10, 10)))
    )
    Makie.add_gui!(f3, ax3, pl3)
    colorbar3 = f3.gui_state.colorbar
    @test !isnothing(colorbar3)
    @test colorbar3.margin[] == (10, 60, 10, 10)

    # Test that colorbar inherits colormap from plot
    f4, ax4, pl4 = heatmap(
        rand(10, 10), colormap = :viridis;
        figure = (; colorbar = (position = [1, 2],))
    )
    Makie.add_gui!(f4, ax4, pl4)
    colorbar4 = f4.gui_state.colorbar
    @test !isnothing(colorbar4)
    # Colorbar should have a colormap (derived from plot)
    @test colorbar4.colormap[] == pl4.colormap[]
end

@testset "Hover bar attributes" begin
    # Test hover bar with default style
    f = Figure(; gui = true)
    ax = Axis(f[1, 1])
    pl = scatter!(ax, rand(10))
    Makie.add_gui!(f, ax, pl)

    gui = f.gui_state.hovermenu
    @test !isnothing(gui)
    @test gui isa HoverMenu

    # Test hover bar with custom style (styling params directly in gui=)
    f2 = Figure(;
        gui = (
            box = (color = :red,),
            height = 50,
            width = 300,
        )
    )
    ax2 = Axis(f2[1, 1])
    pl2 = scatter!(ax2, rand(10))
    Makie.add_gui!(f2, ax2, pl2)

    gui2 = f2.gui_state.hovermenu
    @test !isnothing(gui2)
    @test gui2 isa HoverMenu
    # Check that custom style was applied
    @test gui2.height[] == 50
    @test gui2.width[] == 300
    box = only(filter(b -> b isa Box, gui2.blocks))
    @test Makie.to_color(box.color[]) == Makie.to_color(:red)
    Makie.update!(gui2.attributes.box; color = :blue)
    @test Makie.to_color(box.color[]) == Makie.to_color(:blue)
end

@testset "Figure constructor with GUI options" begin
    # Test Figure(; gui=true) - options should be empty dict (HoverMenu block handles defaults)
    f = Figure(; gui = true)
    @test !isnothing(f.gui_state.hovermenu_options)
    @test f.gui_state.hovermenu_options == Dict{Symbol, Any}()

    ax = Axis(f[1, 1])
    pl = scatter!(ax, rand(10), label = "test")
    Makie.add_gui!(f, ax, pl)
    @test !isnothing(f.gui_state.hovermenu)

    # Test Figure(; gui=true, legend=(...))
    f2 = Figure(; gui = true, legend = (position = :lt, title = "My Title"))
    @test !isnothing(f2.gui_state.legend_options)
    @test f2.gui_state.legend_options[:position] == :lt
    @test f2.gui_state.legend_options[:title] == "My Title"

    ax2 = Axis(f2[1, 1])
    pl2 = scatter!(ax2, rand(10), label = "test")
    Makie.add_gui!(f2, ax2, pl2)
    @test !isnothing(f2.gui_state.legend)
    @test f2.gui_state.legend.entrygroups[][1][1] == "My Title"

    # Test Figure(; gui=false) - should not add GUI
    f3 = Figure(; gui = false)
    @test isnothing(f3.gui_state.hovermenu_options)
    ax3 = Axis(f3[1, 1])
    pl3 = scatter!(ax3, rand(10), label = "test")
    Makie.add_gui!(f3, ax3, pl3)
    @test isnothing(f3.gui_state.hovermenu)
end

@testset "figure keyword in plot calls" begin
    # Test figure=(; gui=true, legend=(...))
    f, ax, pl = scatter(
        rand(10), rand(10), label = "Test";
        figure = (; gui = true, legend = (position = :lt,))
    )
    Makie.add_gui!(f, ax, pl)
    @test !isnothing(f.gui_state.hovermenu)
    @test !isnothing(f.gui_state.legend)

    # Test figure=(; gui=true, colorbar=false)
    f2, ax2, pl2 = scatter(
        rand(10), rand(10), color = 1:10;
        figure = (; gui = true, colorbar = false)
    )
    Makie.add_gui!(f2, ax2, pl2)
    @test isnothing(f2.gui_state.colorbar)

    # Test figure=(; legend=true) without gui - legend should still be created
    f3, ax3, pl3 = scatter(
        rand(10), label = "test";
        figure = (; legend = true)
    )
    Makie.add_gui!(f3, ax3, pl3)
    @test !isnothing(f3.gui_state.legend)
    @test isnothing(f3.gui_state.hovermenu)  # gui not enabled
end

@testset "GUI theming with Figure theme" begin
    # Test that Figure theme options are picked up
    fap1 = with_theme(Figure = (; gui = true)) do
        scatter(rand(10), label = "test")
    end
    @test !isnothing(fap1.figure.gui_state.hovermenu_options)

    # Add GUI and verify it works
    Makie.add_gui!(fap1)
    @test !isnothing(fap1.figure.gui_state.hovermenu)

    # Test Figure theme with legend options including attributes
    fap2 = with_theme(Figure = (; legend = (position = :lt, title = "Theme Title"))) do
        scatter(rand(10), label = "test")
    end
    Makie.add_gui!(fap2)
    @test !isnothing(fap2.figure.gui_state.legend)
    @test fap2.figure.gui_state.legend.entrygroups[][1][1] == "Theme Title"

    # Test figure attrs override Figure theme
    fap3 = with_theme(Figure = (; gui = true, legend = (position = :lt, title = "Theme"))) do
        # Figure attribute overrides theme
        scatter(rand(10), label = "test"; figure = (; legend = false))
    end
    Makie.add_gui!(fap3)
    @test isnothing(fap3.figure.gui_state.legend)  # legend disabled by figure attr
    @test !isnothing(fap3.figure.gui_state.hovermenu)  # hovermenu from theme

    # Test that GUI is NOT added when theme has gui=false (default)
    fap4 = with_theme(Figure = (; gui = false)) do
        scatter(rand(10), label = "test")
    end
    Makie.add_gui!(fap4)
    @test isnothing(fap4.figure.gui_state.hovermenu)

    # Test colorbar options from theme
    fap5 = with_theme(Figure = (; colorbar = (position = [1, 2], label = "Theme CB"))) do
        heatmap(rand(10, 10))
    end
    Makie.add_gui!(fap5)
    @test !isnothing(fap5.figure.gui_state.colorbar)
    @test fap5.figure.gui_state.colorbar.label[] == "Theme CB"
end

@testset "GUI with various plot types" begin
    # Lines with legend - verify labels are correct
    f1, ax1, pl1 = lines(rand(10), label = "My Line"; figure = (; legend = true))
    Makie.add_gui!(f1, ax1, pl1)
    @test !isnothing(f1.gui_state.legend)

    # Heatmap with colorbar (grid position) - verify colormap inheritance
    f2, ax2, pl2 = heatmap(
        rand(10, 10), colormap = :heat;
        figure = (; colorbar = (position = [1, 2],))
    )
    Makie.add_gui!(f2, ax2, pl2)
    @test !isnothing(f2.gui_state.colorbar)
    # Colorbar should have a colormap (derived from plot)
    @test f2.gui_state.colorbar.colormap[] == pl2.colormap[]

    # Series with legend - multiple labels
    f3, ax3, pl3 = series(
        rand(5, 10), labels = ["a", "b", "c", "d", "e"];
        figure = (; legend = true)
    )
    Makie.add_gui!(f3, ax3, pl3)
    @test !isnothing(f3.gui_state.legend)

    # Scatter with both legend and colorbar
    f4, ax4, pl4 = scatter(
        rand(10), color = 1:10, label = "Colored Points";
        figure = (; legend = (position = :lt,), colorbar = (position = :rt,))
    )
    Makie.add_gui!(f4, ax4, pl4)
    @test !isnothing(f4.gui_state.legend)
    @test !isnothing(f4.gui_state.colorbar)
    @test f4.gui_state.legend.halign[] == :left
    @test f4.gui_state.colorbar.halign[] == :right
end

@testset "remove_gui! cleans up state" begin
    f, ax, pl = scatter(
        rand(10), color = 1:10, label = "test";
        figure = (; gui = true, legend = true, colorbar = true)
    )
    Makie.add_gui!(f, ax, pl)

    @test !isnothing(f.gui_state.hovermenu)
    @test !isnothing(f.gui_state.legend)
    @test !isnothing(f.gui_state.colorbar)

    Makie.remove_gui!(f)
    @test isnothing(f.gui_state.hovermenu)
    @test isnothing(f.gui_state.legend)
    @test isnothing(f.gui_state.colorbar)

    # Calling remove on figure without GUI should not error
    f2 = Figure()
    @test isnothing(Makie.remove_gui!(f2))
end

@testset "Legend and Colorbar position options" begin
    # Test all overlay positions for legend
    for pos in [:lt, :rt, :lb, :rb, :lc, :rc, :ct, :cb]
        f, ax, pl = scatter(rand(10), label = "test"; figure = (; legend = (position = pos,)))
        Makie.add_gui!(f, ax, pl)
        legend = f.gui_state.legend
        @test !isnothing(legend)
        # Verify halign/valign based on position
        halign, valign = Makie.legend_position_to_aligns(pos)
        @test legend.halign[] == halign
        @test legend.valign[] == valign
    end

    # Test grid position (Vector)
    f2, ax2, pl2 = scatter(rand(10), color = 1:10; figure = (; colorbar = (position = [1, 2],)))
    Makie.add_gui!(f2, ax2, pl2)
    @test !isnothing(f2.gui_state.colorbar)

    # Test colorbar overlay positions
    for pos in [:lt, :rt, :lb, :rb]
        f, ax, pl = scatter(rand(10), color = 1:10; figure = (; colorbar = (position = pos,)))
        Makie.add_gui!(f, ax, pl)
        colorbar = f.gui_state.colorbar
        @test !isnothing(colorbar)
        halign, valign = Makie.legend_position_to_aligns(pos)
        @test colorbar.halign[] == halign
        @test colorbar.valign[] == valign
    end
end

@testset "No labeled plots or colormap" begin
    # Legend with no labeled plots should return nothing
    f1 = Figure(; legend = true)
    ax1 = Axis(f1[1, 1])
    scatter!(ax1, rand(10))  # no label
    Makie.add_gui!(f1, ax1, first(ax1.scene.plots))
    @test isnothing(f1.gui_state.legend)
    scatter!(ax1, 1:3; label = "Added later")
    Makie.update_state_before_display!(f1)
    @test f1.gui_state.legend isa Legend

    # Colorbar with no colormap should return nothing
    f2 = Figure(; colorbar = true)
    ax2 = Axis(f2[1, 1])
    pl2 = lines!(ax2, rand(10))  # no colormap
    Makie.add_gui!(f2, ax2, pl2)
    @test isnothing(f2.gui_state.colorbar)
end

Makie.@recipe ColorbarFailureFixture (positions,) begin
    fail_extraction = false
end

function Makie.plot!(p::ColorbarFailureFixture)
    lines!(p, p.positions)
    scatter!(p, p.positions)
    return p
end

function Makie.extract_colormap(p::ColorbarFailureFixture)
    p.fail_extraction[] && error("Unexpected colormap extraction failure")
    return invoke(Makie.extract_colormap, Tuple{Makie.AbstractPlot}, p)
end

@testset "Auto colorbar only skips missing colormaps" begin
    f, ax, p = colorbarfailurefixture(1:4)
    @test_throws Makie.MissingColormapError Makie.extract_colormap(p)
    @test isnothing(Makie.create_gui_colorbar!(f, ax, p))

    p.fail_extraction = true
    @test_throws "Unexpected colormap extraction failure" Makie.create_gui_colorbar!(f, ax, p)
end

@testset "ParamForm values" begin
    f = Figure()
    p = ParamForm(
        f[1, 1], (
            gain = (0.5, Between(0.0, 1.0)),
            mode = ("fast", OneOf(["fast", "slow"])),
            enabled = (false, nothing),
            count = (2, x -> x > 0),
        ),
        (field, pos) -> field === :count ? Button(pos; label = "Reset") : nothing,
    )
    @test p.values[] == (gain = 0.5, mode = "fast", enabled = false, count = 2)
    @test p.accessories[:count] isa Button
    set_close_to!(p.widgets[:gain], 0.25)
    p.widgets[:mode].i_selected = 2
    p.widgets[:enabled].active = true
    box = p.widgets[:count]
    box.stored_string = "invalid"
    @test p.values[] == (gain = 0.25, mode = "slow", enabled = true, count = 2)
    box.stored_string = "4"
    @test p.values[].count == 4
    @test ParamForm(f[2, 1], (;)).values[] == (;)
end

@testset "Emptying a ParamForm" begin
    fig = Figure()
    form = ParamForm(
        fig[1, 1], (mode = ("fast", OneOf(["fast", "slow"])), enabled = (true, nothing)),
        (_, pos) -> Button(pos; label = "Reset"); title = "Settings",
    )
    menu = form.widgets[:mode]
    toggle = form.widgets[:enabled]
    accessory = form.accessories[:mode]
    values = form.values
    observed = NamedTuple[]
    on(form, values) do value
        push!(observed, value)
    end
    @test values[] == (mode = "fast", enabled = true)

    @test empty!(form) === form
    @test content(fig[1, 1]) === form
    @test only(contents(form.layout)).text[] == "Settings"
    @test isempty(form.widgets) && isempty(form.accessories)
    @test menu.parent === toggle.parent === accessory.parent === nothing
    @test isempty(form.labelcolor.parent.dependents)
    @test length(form.titlecolor.parent.dependents) == 1
    @test !haskey(form.attributes, :mode) && !haskey(form.attributes, :mode__raw)
    @test !haskey(form.attributes, :enabled) && !haskey(form.attributes, :enabled__raw)
    @test form.values === values
    @test values[] == (;)
    @test observed == [(;)]

    menu.selection[] = "slow"
    toggle.active = false
    empty!(form)
    @test values[] == (;)
    @test observed == [(;)]
end

@testset "Spinner follows ticks and releases its listener" begin
    f = Figure()
    spinner = Spinner(f[1, 1]; frames = ["a", "b"], frame_interval = 0.1)
    tick = events(f).tick
    text = only(spinner.blockscene.plots)
    @test only(text.text[]) == ""
    spinner.running = true
    @test startswith(only(text.text[]), "a")
    tick[] = Makie.Tick(Makie.RegularRenderTick, 1, 0.15, 0.15)
    @test startswith(only(text.text[]), "b")
    spinner.running = false
    @test only(text.text[]) == ""
    n = length(tick.listeners)
    delete!(spinner)
    @test length(tick.listeners) == n - 1
end

@testset "Table input" begin
    f = Figure()
    clicked = NamedTuple[]
    cells = NamedTuple[]
    rightclicks = NamedTuple[]
    sorts = NamedTuple[]
    t = Table(
        f[1, 1]; data = (n = [3, 1, 2, 4],), row_heights = [20, 40],
        max_visible_rows = 2, cell = (color = :red,),
    )
    on(click -> push!(clicked, click), t, t.row_click)
    on(click -> push!(cells, click), t, t.cell_click)
    on(click -> push!(rightclicks, click), t, t.cell_rightclick)
    on(sort -> push!(sorts, sort), t, t.sort_change)
    Makie.update_state_before_display!(f)
    p = only(t.blockscene.plots)
    @test p.rect_colors[][2] == Makie.to_color(:red)
    Makie.update!(t.attributes.cell; color = :blue)
    @test p.rect_colors[][2] == Makie.to_color(:blue)
    Makie.update!(t.attributes.cell; color = fill(:red, 1, 1), textcolor = fill(:green, 1, 1))
    @test p.rect_colors[][2:3] == [Makie.to_color(:red), Makie.to_color(p.cell.color_even[])]
    @test p.text_colors[][2:3] == Makie.to_color.([:green, :black])
    bbox = p.bbox[]
    x = minimum(bbox)[1] + 4
    y = maximum(bbox)[2]
    e = events(f)

    e.mouseposition[] = (x, y - 4)
    e.mousebutton[] = Makie.MouseButtonEvent(Mouse.left, Mouse.press)
    @test t.sort_column[] == 1
    @test sorts == [(column = 1, direction = :ascending)]

    # Moving with the button held must not generate another click.
    e.mouseposition[] = (x, y - p.header.height[] - 55)
    @test isempty(clicked)
    e.mousebutton[] = Makie.MouseButtonEvent(Mouse.left, Mouse.release)
    e.mousebutton[] = Makie.MouseButtonEvent(Mouse.left, Mouse.press)
    @test clicked == [(row = 3, data = (n = 2,))]
    @test cells == [(row = 3, column = 1, value = 2)]
    @test t.selection[] == (n = 2,)

    e.mousebutton[] = Makie.MouseButtonEvent(Mouse.left, Mouse.release)
    e.mousebutton[] = Makie.MouseButtonEvent(Mouse.right, Mouse.press)
    @test rightclicks == [(row = 3, column = 1, value = 2)]
    @test clicked == [(row = 3, data = (n = 2,))]
    t.sort_direction[] = :descending
    @test sorts == [(column = 1, direction = :ascending)]

    delete!(t)
    @test all(isempty ∘ Makie.Observables.listeners, (t.row_click, t.cell_click, t.cell_rightclick, t.sort_change))
end

@testset "Table scrollbar, wheel steps and scroll_to!" begin
    f = Figure(size = (400, 400))
    t = Table(f[1, 1]; data = (n = collect(1:100),), max_visible_rows = 10)
    Makie.update_state_before_display!(f)
    p = t.plot
    @test p.scrollbar_shown[]
    e = events(f)
    g = p.scrollbar_geometry[]
    r = Makie.thumb_rect(g)

    # Dragging the thumb past the track's end shows the last rows.
    e.mouseposition[] = Tuple(r.origin .+ r.widths ./ 2)
    e.mousebutton[] = Makie.MouseButtonEvent(Mouse.left, Mouse.press)
    @test p.scrollbar_active[]
    e.mouseposition[] = (r.origin[1] + 1, minimum(g.track)[2] - 50)
    e.mousebutton[] = Makie.MouseButtonEvent(Mouse.left, Mouse.release)
    @test t.scroll_offset[] == 90

    # A click on the track above the thumb pages up, and selects no row.
    e.mouseposition[] = (r.origin[1] + 1, maximum(g.track)[2] - 2)
    e.mousebutton[] = Makie.MouseButtonEvent(Mouse.left, Mouse.press)
    e.mousebutton[] = Makie.MouseButtonEvent(Mouse.left, Mouse.release)
    @test t.scroll_offset[] == 80
    @test t.i_selected[] == 0

    # Touchpad steps add up: ten tenths make one wheel step of three rows.
    e.mouseposition[] = (minimum(p.bbox[])[1] + 10, maximum(p.bbox[])[2] - 60)
    for _ in 1:10
        e.scroll[] = (0.0, 0.1)
    end
    @test t.scroll_offset[] == 77

    scroll_to!(t, 5)
    @test t.scroll_offset[] == 4
    scroll_to!(t, 30)
    @test t.scroll_offset[] == 20
    scroll_to!(t, 25)              # already visible
    @test t.scroll_offset[] == 20

    # Fewer rows: the offset follows, and once they all fit the bar goes.
    t.data = (n = collect(1:12),)
    @test t.scroll_offset[] == 2
    t.data = (n = collect(1:5),)
    @test t.scroll_offset[] == 0
    @test !p.scrollbar_shown[]
end

@testset "Table rows fill their cell with max_visible_rows = automatic" begin
    f = Figure(size = (400, 400))
    t = Table(
        f[1, 1]; data = (n = collect(1:100),), max_visible_rows = Makie.automatic,
        tellheight = false, cell = (; height = 22), header = (; height = 28)
    )
    Makie.update_state_before_display!(f)
    fitting() = floor(Int, (height(t.layoutobservables.suggestedbbox[]) - 28) / 22)
    @test t.plot.visible_rows[] == fitting() > 10
    resize!(f, 400, 200)
    Makie.update_state_before_display!(f)
    @test t.plot.visible_rows[] == fitting() < 10
end

@testset "Table double clicks follow the tick clock" begin
    f = Figure()
    clicks, doubles = Int[], Int[]
    t = Table(f[1, 1]; data = (n = [1, 2, 3],))
    on(click -> push!(clicks, click.row), t, t.row_click)
    on(click -> push!(doubles, click.row), t, t.row_doubleclick)
    Makie.update_state_before_display!(f)
    p = only(t.blockscene.plots)
    bbox = p.bbox[]
    e = events(f)
    e.mouseposition[] = (minimum(bbox)[1] + 4, maximum(bbox)[2] - p.header.height[] - 4)
    click_at(time) = begin
        e.tick[] = Makie.Tick(Makie.RegularRenderTick, 0, time, 0.0)
        e.mousebutton[] = Makie.MouseButtonEvent(Mouse.left, Mouse.press)
        e.mousebutton[] = Makie.MouseButtonEvent(Mouse.left, Mouse.release)
    end
    click_at(1.0)
    click_at(1.5)   # half a second later: another click
    @test clicks == [1, 1]
    @test isempty(doubles)
    click_at(1.6)   # a tenth of a second later: a double click
    @test clicks == [1, 1]
    @test doubles == [1]
    @test t.row_doubleclick[] == (row = 1, data = (n = 1,))
end

@testset "Table column order, names and fit widths" begin
    f = Figure()
    t = Table(
        f[1, 1]; data = (zz = ["a", "a much longer text"], a = [1, 22], m = [3, 4]),
        column_names = ["Z", "A", "M"], column_widths = :fit
    )
    Makie.update_state_before_display!(f)
    p = t.plot
    @test p.text_strings[][1:6] == ["Z", "A", "M", "a", "1", "3"]
    @test Makie.get_row_data(p, 2) == (zz = "a much longer text", a = 22, m = 4)

    # A column is as wide as its widest text plus the cell padding.
    pad = p.cell.padding[]
    longest = Makie.string_boundingboxes(p.plots[2])[7]
    @test p.col_widths[][1] ≈ widths(longest)[1] + pad[1] + pad[2]
    wide = p.col_widths[][1]
    t.data = (zz = ["a", "b"], a = [1, 22], m = [3, 4])
    @test p.col_widths[][1] < wide
end
