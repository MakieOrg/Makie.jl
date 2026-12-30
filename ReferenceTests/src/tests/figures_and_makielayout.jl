@reference_test "Figure and Subplots" begin
    fig, _ = scatter(RNG.randn(100, 2), color = :red)
    scatter(fig[1, 2], RNG.randn(100, 2), color = :blue)
    scatter(fig[2, 1:2], RNG.randn(100, 2), color = :green)
    scatter(fig[1:2, 3][1:2, 1], RNG.randn(100, 2), color = :black)
    scatter(fig[1:2, 3][3, 1], RNG.randn(100, 2), color = :gray)
    fig
end

@reference_test "Figure with Blocks" begin
    fig = Figure(size = (900, 900))
    ax, sc = scatter(fig[1, 1][1, 1], RNG.randn(100, 2), axis = (; title = "Random Dots", xlabel = "Time"))
    sc2 = scatter!(ax, RNG.randn(100, 2) .+ 2, color = :red)
    ll = fig[1, 1][1, 2] = Legend(fig, [sc, sc2], ["Scatter", "Other"])
    lines(fig[2, 1:2][1, 3][1, 1], 0 .. 3, sin ∘ exp, axis = (; title = "Exponential Sine"))
    heatmap(fig[2, 1:2][1, 1], RNG.randn(30, 30))
    heatmap(fig[2, 1:2][1, 2], RNG.randn(30, 30), colormap = :grays)
    lines!(fig[2, 1:2][1, 2], cumsum(RNG.rand(30)), color = :red, linewidth = 10)
    surface(fig[1, 2], collect(1.0:40), collect(1.0:40), (x, y) -> 10 * cos(x) * sin(y))
    fig[2, 1:2][2, :] = Colorbar(
        fig, vertical = false,
        height = 20, ticklabelalign = (:center, :top), flipaxis = false
    )
    fig[3, :] = Menu(fig, options = ["A", "B", "C"])
    lt = fig[0, :] = Label(fig, "Figure Demo")
    fig[5, :] = Textbox(fig)
    fig
end

@reference_test "Figure with boxes" begin
    fig = Figure(size = (900, 900))
    Box(fig[1, 1], color = :red, strokewidth = 3, linestyle = :solid, strokecolor = :black)
    Box(fig[1, 2], color = (:red, 0.5), strokewidth = 3, linestyle = :dash, strokecolor = :red)
    Box(fig[1, 3], color = :white, strokewidth = 3, linestyle = :dot, strokecolor = (:black, 0.5))
    Box(fig[2, 1], color = :red, strokewidth = 3, linestyle = :solid, strokecolor = :black, cornerradius = 0)
    Box(fig[2, 2], color = (:red, 0.5), strokewidth = 3, linestyle = :dash, strokecolor = :red, cornerradius = 20)
    Box(fig[2, 3], color = :white, strokewidth = 3, linestyle = :dot, strokecolor = (:black, 0.5), cornerradius = (0, 10, 20, 30))
    fig
end

@reference_test "menus" begin
    fig = Figure()
    funcs = [sqrt, x -> x^2, sin, cos]
    options = zip(["Square Root", "Square", "Sine", "Cosine"], funcs)

    menu1 = Menu(fig, options = ["viridis", "heat", "blues"], default = 1)
    menu2 = Menu(fig, options = options, default = "Square")
    menu3 = Menu(fig, options = options, default = nothing)
    menu4 = Menu(fig, options = options, default = nothing)

    fig[1, 1] = grid!(
        [
            Label(fig, "A", width = nothing) Label(fig, "C", width = nothing);
            menu1                            menu3;
            Box(fig, visible = false) Box(fig, visible = false);
            Label(fig, "B", width = nothing) Label(fig, "D", width = nothing);
            menu2                            menu4;
        ]
    )

    menu1.is_open = true
    menu4.is_open = true

    fig
end

@reference_test "table" begin
    fig = Figure(size = (600, 400))

    data = (
        name = ["Alice", "Bob", "Charlie", "Diana", "Eve"],
        age = [28, 35, 42, 31, 25],
        city = ["New York", "Los Angeles", "Chicago", "Houston", "Phoenix"],
    )

    t = Table(
        fig[1, 1];
        data = data,
        header = (color = RGBf(0.2, 0.4, 0.6), textcolor = :white),
        cell = (
            color_even = RGBf(0.95, 0.95, 1.0), color_odd = RGBf(0.9, 0.9, 0.95),
            color_selected = RGBf(0.7, 0.85, 1.0),
        ),
        i_selected = 3
    )

    fig
end

@reference_test "Modal with hover menu" begin
    fig = Figure(size = (480, 320); gui = true)
    Table(fig[1, 1]; data = (label = ["a", "b"],), header = (color = :blue,))
    modal = Modal(fig; title = "Settings", width = 260, height = 160)
    ParamForm(modal[1, 1], (level = (0.5, Between(0.0, 1.0)),))
    Makie.add_gui!(fig)
    events(fig).mouseposition[] = (20.0, 300.0)
    open!(modal)
    fig
end

@reference_test "Menu search" begin
    fig = Figure(size = (200, 300))

    fruits = [
        "Apple", "Apricot", "Banana", "Blackberry", "Blueberry",
        "Cherry", "Cranberry", "Date", "Elderberry", "Fig",
        "Grape", "Grapefruit", "Honeydew", "Kiwi", "Lemon",
        "Lime", "Mango", "Nectarine", "Orange", "Papaya",
    ]

    sm = Menu(
        fig[1, 1], options = fruits, searchable = true,
        search_placeholder = "type to filter...", prompt = "Searchable menu..."
    )

    Box(fig[2, 1], color = :tomato, strokevisible = false)
    fig

    st = Makie.Stepper(fig)

    click(events(fig), (100, 270))
    Makie.step!(st) # check default open

    events(fig).unicode_input[] = 'g'
    Makie.step!(st) # check search

    click(events(fig), (100, 200))
    Makie.step!(st) # check selection

    click(events(fig), (100, 270))
    Makie.step!(st) # check search reset
    click(events(fig), (100, 200))
    Makie.step!(st) # check selection without search

    st
end

@reference_test "Label with text wrapping" begin
    lorem_ipsum = "Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor incididunt ut labore et dolore magna aliqua. Ut enim ad minim veniam, quis nostrud exercitation ullamco laboris nisi ut aliquip ex ea commodo consequat. Duis aute irure dolor in reprehenderit in voluptate velit esse cillum dolore eu fugiat nulla pariatur. Excepteur sint occaecat cupidatat non proident, sunt in culpa qui officia deserunt mollit anim id est laborum."
    fig = Figure(size = (1000, 660))
    m!(fig, lbl) = mesh!(fig.scene, lbl.layoutobservables.computedbbox, color = (:red, 0.5), shading = NoShading)
    lbl1 = Label(fig[1, 1:2], "HEADER "^10, fontsize = 40, word_wrap = true)
    m!(fig, lbl1)

    lbl2 = Label(fig[2, 1], lorem_ipsum, word_wrap = true, justification = :left)
    m!(fig, lbl2)
    lbl3 = Label(fig[2, 2], "Smaller label\n <$('-'^12) pad $('-'^12)>")
    m!(fig, lbl3)

    lbl4 = Label(fig[3, 1], "test", word_wrap = true)
    m!(fig, lbl4)
    lbl5 = Label(fig[3, 2], lorem_ipsum, word_wrap = true)
    m!(fig, lbl5)
    fig
end

@reference_test "Axis titles and subtitles" begin
    f = Figure()

    Axis(
        f[1, 1],
        title = "First Title",
        subtitle = "This is a longer subtitle"
    )
    Axis(
        f[1, 2],
        title = "Second Title",
        subtitle = "This is a longer subtitle",
        titlealign = :left,
        subtitlecolor = :gray50,
        titlegap = 10,
        titlesize = 20,
        subtitlesize = 15,
    )
    Axis(
        f[2, 1],
        title = "Third Title",
        titlecolor = :gray50,
        titlefont = "TeX Gyre Heros Bold Italic Makie",
        titlealign = :right,
        titlesize = 25,
    )
    Axis(
        f[2, 2],
        title = "Fourth Title\nWith Line Break",
        subtitle = "This is an even longer subtitle,\nthat also has a line break.",
        titlealign = :left,
        subtitlegap = 2,
        titlegap = 5,
        subtitlefont = "TeX Gyre Heros Italic Makie",
        subtitlelineheight = 0.9,
        titlelineheight = 0.9,
    )

    f
end

# https://github.com/MakieOrg/Makie.jl/issues/3579
@reference_test "Axis ticksmirrored" begin
    f = Figure(size = (400, 200))
    Axis(f[1, 1][1, 1], yticksmirrored = true, yticksize = 10, ytickwidth = 4, spinewidth = 5)
    Colorbar(f[1, 1][1, 2])
    Axis(f[1, 2][1, 1], xticksmirrored = true, xticksize = 10, xtickwidth = 4, spinewidth = 5)
    Colorbar(f[1, 2][0, 1], vertical = false)
    f
end

@reference_test "Legend draw order" begin
    with_theme(Lines = (linewidth = 10,)) do
        f = Figure()
        ax = Axis(f[1, 1], backgroundcolor = :gray80)
        for i in 1:3
            lines!(ax, (1:10) .* i, label = "$i")
        end
        # To verify that RGB values differ across entries
        axislegend(ax, position = :lt, patchcolor = :red, patchsize = (100, 100), backgroundcolor = :gray50)
        Legend(f[1, 2], ax, patchcolor = :gray80, patchsize = (100, 100), backgroundcolor = :gray50)
        f
    end
end

@reference_test "Legend with scalar colors" begin
    f = Figure()
    ax = Axis(f[1, 1])
    for i in 1:3
        lines!(ax, (1:3) .+ i, color = i, colorrange = (0, 4), colormap = :Blues, label = "Line $i", linewidth = 3)
    end
    for i in 1:3
        scatter!(ax, (1:3) .+ i .+ 3, color = i, colorrange = (0, 4), colormap = :plasma, label = "Scatter $i", markersize = 15)
    end
    for i in 1:3
        barplot!(ax, (1:3) .+ i .+ 8, fillto = (1:3) .+ i .+ 7.5, color = i, colorrange = (0, 4), colormap = :tab10, label = "Barplot $i")
    end
    for i in 1:3
        poly!(ax, [Rect2f((j, i .+ 12 + j), (0.5, 0.5)) for j in 1:3], color = i, colorrange = (0, 4), colormap = :heat, label = "Poly $i")
    end
    Legend(f[1, 2], ax)
    f
end

@reference_test "Legend with scalar colors and alpha" begin
    f = Figure()
    ax = Axis(f[1, 1])
    for i in 1:3
        lines!(ax, (1:3) .+ i, color = i, colorrange = (0, 4), colormap = :Blues, label = "Line $i", linewidth = 3, alpha = 0.5)
    end
    for i in 1:3
        scatter!(ax, (1:3) .+ i .+ 3, color = i, colorrange = (0, 4), colormap = :plasma, label = "Scatter $i", markersize = 15, alpha = 0.5)
    end
    for i in 1:3
        barplot!(ax, (1:3) .+ i .+ 8, fillto = (1:3) .+ i .+ 7.5, color = i, colorrange = (0, 4), colormap = :tab10, label = "Barplot $i", alpha = 0.5)
    end
    for i in 1:3
        poly!(ax, [Rect2f((j, i .+ 12 + j), (0.5, 0.5)) for j in 1:3], color = i, colorrange = (0, 4), colormap = :heat, label = "Poly $i", alpha = 0.5)
    end
    Legend(f[1, 2], ax)
    f
end

@reference_test "Legend overrides" begin
    f = Figure()
    ax = Axis(f[1, 1])

    li = lines!(
        1:10,
        linecap = :round,
        label = "Line" => (; linewidth = 8, color = :gray60, linestyle = :dot),
    )
    sc = scatter!(
        1:10,
        2:11,
        color = [1, 2, 3, 1, 2, 3, 1, 2, 3, 1],
        colorrange = (1, 3),
        marker = :utriangle,
        markersize = 20,
        label = [
            label => (; markersize = 30, color = i) for (i, label) in enumerate(["blue", "green", "yellow"])
        ]
    )
    Legend(f[1, 2], ax, patchsize = (60, 30))
    Legend(
        f[1, 3],
        [
            sc => (; markersize = 30, alpha = 0.3),
            [li => (; color = :red, alpha = 0.3, linewidth = 8), sc => (; color = :cyan)],
            [li, sc] => Dict(:color => :cyan, :linecap => :butt),
        ],
        ["Scatter", "Line and Scatter", "Another"],
        patchsize = (60, 30)
    )
    f
end

@reference_test "Legend with arrows2d" begin
    f = Figure(size = (500, 300))
    ax = Axis(f[1, 1])
    arrows2d!(ax, [Point2f(0, 0)], [Vec2f(1, 1)], label = "default")
    arrows2d!(ax, [Point2f(0, -1)], [Vec2f(1, 1)], color = :blue, tipcolor = :red, label = "tipcolor")
    arrows2d!(ax, [Point2f(0, -2)], [Vec2f(1, 1)], color = 0.7, colorrange = (0, 1), taillength = 6, label = "colormap + tail")
    arrows2d!(ax, [Point2f(0, -3)], [Vec2f(1, 1)], color = :orange, alpha = 0.5, shaftwidth = 6, label = "alpha")
    arrows2d!(ax, [Point2f(0, -4)], [Vec2f(1, 1)], color = :blue, label = "override" => (; color = :red, strokecolor = :red))
    p1 = arrows2d!(ax, [Point2f(0, -5)], [Vec2f(1, 1)], color = :purple, label = "tip enabled")
    p2 = arrows2d!(ax, [Point2f(0, -6)], [Vec2f(1, 1)], color = :purple, tiplength = 0, label = "tip disabled")
    diamond = Point2f[(0, 0), (0.5, -0.5), (1, 0), (0.5, 0.5)]
    arrows2d!(ax, [Point2f(0, -7)], [Vec2f(1, 1)], color = :black, tip = diamond, tiplength = 12, label = "custom tip")
    leg = Legend(f[1, 2], ax)
    Legend(f[1, 3], ax, patchsize = (40, 20))
    f

    st = Stepper(f)
    Makie.step!(st)

    # Disabling and enabling components after creating the Legend should update it
    p1.tiplength = 0
    p1.label = "tip disabled"
    p1.color = :green

    p2.tiplength = 8
    p2.shaftwidth = 5
    p2.tipwidth = 5
    p2.label = "tip enabled"

    Makie.step!(st)

    st
end

@reference_test "Legend Image-, Mesh- and MeshScatterElements" begin
    f = Figure(size = (400, 400))
    a, p = heatmap(f[1, 1:2], RNG.rand(10, 10), label = "Heatmap" => (colormap = :RdBu,))
    image!(10.5 .. 20.5, 0.5 .. 10.5, RNG.rand(10, 10), label = "Image" => (colormap = :viridis,))
    axislegend(a)

    a, p = meshscatter(f[2, 1], [RNG.rand(Point3f) + Vec3f(0, 0, 1) for i in 1:10], label = "MeshScatter" => (color = :orange,))
    mesh!(Rect3f(0, 0, 0, 1, 1, 1), label = "Mesh" => (color = :lightblue,))
    surface!(-1 .. 2, -1 .. 2, RNG.rand(10, 10), label = "Surface" => (colormap = :magma,))
    Legend(f[2, 2], a, tellwidth = false)
    f

    st = Makie.Stepper(f)
    e = events(f)
    Makie.step!(st)

    # verify that all elements can be turned invisible
    click(e, 340, 360)
    click(e, 340, 335)
    click(e, 300, 125)
    click(e, 300, 100)
    click(e, 300, 75)
    sleep(0.5) # wait for animations to finish
    Makie.step!(st)

    st
end

@reference_test "Legend visibility toggles" begin
    f = Figure(size = (500, 500))

    ax = Axis(f[1, 1])
    lb = lines!(ax, 0:4, 0:4, linewidth = 10, color = :blue, label = "lines 1")
    lo = lines!(ax, 0:4, -4:0, linewidth = 10, color = :orange, label = "lines 2")
    sb = stem!(ax, range(0, 4, length = 10), fill(3, 10), color = :blue, label = "stem 1")
    so = stem!(ax, range(0.25, 3.75, length = 9), fill(2, 9), color = :orange, label = "stem 2")
    x = LinRange(0, 4, 100)
    slb = band!(ax, x, cos.(x) .- 1, cos.(x) .- 2, color = :blue, label = "band 1")
    slo = band!(ax, x, sin.(x) .- 1, sin.(x) .- 2, color = :orange, label = "band 2")

    ax2 = Axis(f[2, 1])
    x = 1:2:20
    y = 5 * (0.5 .+ sin.(x) .^ 2)
    bb = barplot!(ax2, x, y; strokewidth = 1, color = :blue, label = "barplot 1")
    bo = barplot!(ax2, x, -y; strokewidth = 1, color = :orange, label = "barplot 2")

    l1 = Legend(f[1, 2], ax)
    l2 = Legend(
        f[2, 2],
        [
            [lb, sb, slb, bb] => PolyElement(color = :blue),
            PolyElement(plots = [lo, so, slo, bo], color = :orange),
        ],
        ["blue", "orange"], "Colors"
    )
    f

    st = Makie.Stepper(f)
    e = events(f)

    click(e, 450, 440)  # turn blue line off, blue off + dashed
    Makie.step!(st)

    click(e, 450, 330)  # turn orange band off, two dashed
    Makie.step!(st)

    click(e, 450, 400, Mouse.right) # invert
    Makie.step!(st)

    click(e, 450, 380)
    click(e, 450, 420)  # re-enable all orange, blue scatter + band off, blue dashed, all orange free
    Makie.step!(st)

    click(e, 450, 120)  # turn off orange in second (should turn off all orange)
    Makie.step!(st)

    click(e, 450, 120, Mouse.middle)  # full reset (all on)
    Makie.step!(st)

    click(e, 450, 120, Mouse.middle)  # swap (all off)
    Makie.step!(st)

    click(e, 450, 140)  # turn on (all) blue
    Makie.step!(st)

    click(e, 450, 110, Mouse.right)  # swap (all orange)
    Makie.step!(st)

    click(e, 450, 120, Mouse.middle)  # full reset (tests that last element doesn't overwrite previous states)
    Makie.step!(st)

    st
end

@reference_test "Legend update" begin
    fig = Figure()
    ax = Axis(fig[1, 1])
    l = lines!(ax, [0, 1], [1, 1]; color = :blue)
    s = scatter!(ax, [0], [0]; color = :red)
    p = poly!(ax, [(0, 0), (0, 1), (0.5, 0.7)])
    make_legend(pos) = Legend(pos, [[l, s, p], [p, l, s]], [["line", "scatter", "poly"], ["LINE", "SCATTER", "POLY"]], ["Group1", "Group2"])
    make_legend(fig[1, 2])
    legend = make_legend(fig[1, 3])
    reverse!(legend.entrygroups[])
    for (title, group) in legend.entrygroups[]
        popfirst!(group)
    end
    notify(legend.entrygroups)
    fig
end

@reference_test "LaTeXStrings in Axis3 plots" begin
    xs = LinRange(-10, 10, 100)
    ys = LinRange(0, 15, 100)
    zs = [cos(x) * sin(y) for x in xs, y in ys]


    fig = Figure()
    ax = Axis3(fig[1, 1]; xtickformat = xs -> [L"%$x" for x in xs])
    # check that switching to latex later also works
    ax.ytickformat = xs -> [L"%$x" for x in xs]

    surface!(ax, xs, ys, zs)
    fig
end

@reference_test "PolarAxis decorations" begin
    # may fail in WGLMakie due to missing dashes
    # tests: some decorations, theta_as_x, title, scatter, lines
    f = Figure(size = (800, 800), backgroundcolor = :gray)
    ax1 = PolarAxis(f[1, 1], title = "No spine", spinevisible = false, theta_as_x = false)
    scatterlines!(ax1, range(0, 1, length = 100), range(0, 10pi, length = 100), color = 1:100)

    ax2 = PolarAxis(f[1, 2], title = "Modified spine")
    ax2.spinecolor[] = :red
    ax2.spinestyle[] = :dash
    ax2.spinewidth[] = 5
    rlims!(ax2, 0, 1.5)
    scatterlines!(ax2, range(0, 10pi, length = 100), range(0, 1, length = 100), color = 1:100)

    # may fail in CairoMakie due to different text stroke handling
    # and in WGLMakie due to missing stroke
    # tests: decorations
    ax = PolarAxis(
        f[2, 1],
        backgroundcolor = :black,
        rminorgridvisible = true, rminorgridcolor = :red,
        rminorgridwidth = 1.0, rminorgridstyle = :dash,
        thetaminorgridvisible = true, thetaminorgridcolor = :blue,
        thetaminorgridwidth = 1.0, thetaminorgridstyle = :dash,
        rgridwidth = 2, rgridcolor = :red,
        thetagridwidth = 2, thetagridcolor = :blue,
        rticklabelsize = 18, rticklabelcolor = :red, rtickangle = pi / 6,
        rticklabelstrokewidth = 1, rticklabelstrokecolor = :white,
        thetaticklabelsize = 18, thetaticklabelcolor = :blue,
        thetaticklabelstrokewidth = 1, thetaticklabelstrokecolor = :white,
        thetaticks = ([0, π / 2, π, 3π / 2], ["A", "B", "C", rich("D", color = :orange)]), # https://github.com/MakieOrg/Makie.jl/issues/3583
        rticks = ([0.0, 2.5, 5.0, 7.5, 10.0], ["0.0", "2.5", "5.0", "7.5", rich("10.0", color = :orange)])
    )

    # tests: surface, grid layering, hidedecorations!() effect on spacing
    ax = PolarAxis(f[2, 2], gridz = 1, backgroundcolor = :lightblue)
    hidedecorations!(ax)
    ax.rgridvisible[] = true
    ax.thetagridvisible[] = true
    zs = [r * cos(phi) for phi in range(0, 4pi, length = 100), r in range(1, 2, length = 100)]
    p = surface!(ax, 0 .. 2pi, 0 .. 10, zeros(size(zs)), color = zs, shading = NoShading, colormap = :coolwarm, colorrange = (-2, 2))
    rlims!(ax, 0, 11) # verify that r = 10 doesn't end up at r > 10
    f
end

@reference_test "PolarAxis ticks" begin
    f = Figure(size = (600, 600))
    as = []
    for (i, mirror) in enumerate([false, true])
        for (j, dir) in enumerate([1, -1])
            Label(f[i, j][1, 1], "mirror = $mirror, dir = $dir", tellwidth = false)
            a = PolarAxis(
                f[i, j][2, 1],
                # thetaticks = Makie.LinearTicks(4),
                thetaticks = Makie.MultiplesTicks(4, pi / 180, "°"),
                rticksvisible = true, rticksize = 12, rtickwidth = 4, rtickcolor = :red,
                thetaticksvisible = true, thetaticksize = 12, thetatickwidth = 4, thetatickcolor = :blue,
                rminorgridvisible = true, thetaminorgridvisible = true,
                rminorticksvisible = true, rminorticksize = 8, rminortickwidth = 3, rminortickcolor = :orange,
                thetaminorticksvisible = true, thetaminorticksize = 8, thetaminortickwidth = 3, thetaminortickcolor = :cyan,
                rticksmirrored = mirror, thetaticksmirrored = mirror,
                rticklabelrotation = :aligned,
                direction = dir
            )
            phi = pi / 8 + i * pi / 2 + (j - 1) * pi
            thetalims!(a, phi, phi + pi / 4)
            rlims!(a, 0.5, 0.9)
            push!(as, a)
        end
    end

    st = Makie.Stepper(f)
    Makie.step!(st)

    for a in as
        a.rtickalign[] = 0.5
        a.thetatickalign[] = 0.5
        a.rminortickalign[] = 1
        a.thetaminortickalign[] = 1
    end

    Makie.step!(st)

    st
end

@reference_test "PolarAxis limits" begin
    f = Figure(size = (800, 600))
    for (i, theta_0) in enumerate((0, -pi / 6, pi / 2))
        for (j, thetalims) in enumerate(((0, 2pi), (-pi / 2, pi / 2), (0, pi / 12)))
            po = PolarAxis(f[i, j], theta_0 = theta_0, thetalimits = thetalims, rlimits = (1 + 2(j - 1), 7))
            po.scene.backgroundcolor[] = RGBAf(1, 0.5, 0.5, 1)
            lines!(po, range(0, 20pi, length = 201), range(0, 10, length = 201), color = :white, linewidth = 5)

            b = Box(f[i, j], color = (:blue, 0.2))
            translate!(b.blockscene, 0, 0, 9999)
        end
    end
    colgap!(f.layout, 5)
    rowgap!(f.layout, 5)
    f
end

@reference_test "PolarAxis radial shift and clip" begin
    phis = range(pi / 4, 9pi / 4, length = 201)
    rs = 1.0 ./ sin.(range(pi / 4, 3pi / 4, length = 51)[1:(end - 1)])
    rs = vcat(rs, rs, rs, rs, rs[1])

    fig = Figure(size = (900, 300))
    ax1 = PolarAxis(fig[1, 1], clip_r = false, radius_at_origin = -2)   # red square, black, blue bulging
    ax2 = PolarAxis(fig[1, 2], clip_r = false, radius_at_origin = 0)    # red flower, black square, blue bulging
    ax3 = PolarAxis(fig[1, 3], clip_r = false, radius_at_origin = 0.5)  # red large flower, black star, blue square
    for ax in (ax1, ax2, ax3)
        lines!(ax, phis, rs .- 2, color = :red, linewidth = 4)
        lines!(ax, phis, rs, color = :black, linewidth = 4)
        lines!(ax, phis, rs .+ 0.5, color = :blue, linewidth = 4)
    end
    fig
end

@reference_test "Axis3 axis reversal" begin
    f = Figure(size = (1000, 1000))
    revstr(dir, rev) = rev ? "$dir rev" : ""
    for (i, (x, y, z)) in enumerate(Iterators.product(fill((false, true), 3)...))
        Axis3(f[fldmod1(i, 3)...], title = "$(revstr("x", x)) $(revstr("y", y)) $(revstr("z", z))", xreversed = x, yreversed = y, zreversed = z)
        surface!(0:0.5:10, 0:0.5:10, (x, y) -> (sin(x) + 0.5x) * (cos(y) + 0.5y))
    end
    f
end

@reference_test "Axis3 fullbox" begin
    f = Figure(size = (400, 400))
    a = Axis3(f[1, 1], front_spines = true, xspinewidth = 5, yspinewidth = 5, zspinewidth = 5)
    mesh!(a, Sphere(Point3f(-0.2, 0.2, 0), 1.0f0), color = :darkgray, transparency = false)
    mesh!(a, Sphere(Point3f(0.2, -0.2, 0), 1.0f0), color = :darkgray, transparency = true)

    for ((x, y), viskey, colkey) in zip([(1, 2), (2, 1), (2, 2)], [:x, :y, :z], [:y, :z, :x])
        kwargs = Dict(
            Symbol(viskey, :spinesvisible) => false,
            Symbol(colkey, :spinecolor_1) => :red,
            Symbol(colkey, :spinecolor_2) => :green,
            Symbol(colkey, :spinecolor_3) => :blue,
            Symbol(colkey, :spinecolor_4) => :orange,
        )
        a = Axis3(
            f[x, y], title = "$viskey hidden, $colkey colored", front_spines = true,
            xspinewidth = 5, yspinewidth = 5, zspinewidth = 5; kwargs...
        )

        mesh!(a, Sphere(Point3f(-0.2, 0.2, 0), 1.0f0), color = :darkgray, transparency = false)
        mesh!(a, Sphere(Point3f(0.2, -0.2, 0), 1.0f0), color = :darkgray, transparency = true)
    end
    f
end

@reference_test "Axis3 viewmodes, xreversed, aspect, perspectiveness" begin
    fig = Figure(size = (800, 1200))

    protrusions = (40, 30, 20, 10)
    perspectiveness = Observable(0.0)
    cat = GeometryBasics.expand_faceviews(load(Makie.assetpath("cat.obj")))
    cs = 1:length(Makie.coordinates(cat))

    for (bx, by, viewmode) in [(1, 1, :fit), (1, 2, :fitzoom), (2, 1, :free), (2, 2, :stretch)]
        gl = GridLayout(fig[by, bx])
        Label(gl[0, 1:2], "viewmode = :$viewmode")
        for (x, rev) in enumerate((true, false))
            for (y, aspect) in enumerate((:data, :equal, (1.2, 0.8, 1.0)))
                ax = Axis3(
                    gl[y, x], viewmode = viewmode, xreversed = rev, aspect = aspect,
                    protrusions = protrusions, perspectiveness = perspectiveness
                )
                mesh!(ax, cat, color = cs)

                # for debug purposes
                # layout area
                fullarea = lift(ax.layoutobservables.computedbbox, ax.layoutobservables.protrusions) do bbox, prot
                    mini = minimum(bbox) - Vec2(prot.left, prot.bottom)
                    maxi = maximum(bbox) + Vec2(prot.right, prot.top)
                    return Rect2f(mini, maxi - mini)
                end
                p = poly!(
                    fig.scene, fullarea, color = RGBf(1, 0.8, 0.6), strokecolor = :red,
                    strokewidth = 1.5, zorder_shift = -20_000
                )
                translate!(p, 0, 0, -10_000)
                # axis area = layout area - protrusions
                p = poly!(
                    fig.scene, ax.layoutobservables.computedbbox, color = RGBf(0.8, 0.9, 1),
                    strokecolor = :blue, strokewidth = 1.5, linestyle = :dash, zorder_shift = -20_000
                )
                translate!(p, 0, 0, -10_000)
            end
        end
    end

    fig

    st = Stepper(fig)
    Makie.step!(st)

    perspectiveness[] = 1.0
    Makie.step!(st)
end

@reference_test "Axis3 clipping" begin
    # Data from Brillouin.jl
    basis = Vec3f[[-6.2831855, 6.2831855, 6.2831855], [6.2831855, -6.2831855, 6.2831855], [6.2831855, 6.2831855, -6.2831855]]
    fs = [[6, 3, 4, 14, 13, 5], [15, 13, 14, 17, 18, 16], [17, 14, 4, 11], [17, 11, 12, 24, 23, 18], [3, 1, 2, 12, 11, 4], [1, 3, 6, 10], [24, 12, 2, 22], [5, 13, 15, 8], [19, 20, 7, 8, 15, 16], [16, 18, 23, 19], [10, 6, 5, 8, 7, 9], [24, 22, 21, 20, 19, 23], [1, 10, 9, 21, 22, 2], [20, 21, 9, 7]]
    verts = Vec3i[[1, -1, -2], [2, 1, -1], [1, -2, -1], [2, -1, 1], [-2, -3, -1], [-1, -3, -2], [-3, -1, -2], [-3, -2, -1], [-2, -1, -3], [-1, -2, -3], [3, 1, 2], [3, 2, 1], [-1, -2, 1], [1, -1, 2], [-2, -1, 1], [-1, 1, 2], [2, 1, 3], [1, 2, 3], [-1, 2, 1], [-2, 1, -1], [-1, 1, -2], [1, 2, -1], [1, 3, 2], [2, 3, 1]]
    ps = map(((a, b, c),) -> Point3f(basis[1] * a + basis[2] * b + basis[3] * c), verts)
    ls = Point3f[]
    for f in fs
        append!(ls, ps[f])
        push!(ls, ps[f[1]], Point3f(NaN))
    end
    _fs = decompose(GLTriangleFace, [NgonFace(f...) for f in fs])
    m = GeometryBasics.mesh(Point3f.(ps), _fs, normal = face_normals(ps, _fs))

    # Should create closed square and hexagonal cells
    f = Figure(size = (600, 300))
    a = Axis3(
        f[1, 1], aspect = :data,
        xautolimitmargin = (0, 0), yautolimitmargin = (0, 0), zautolimitmargin = (0, 0)
    )
    lines!(a, ls, linewidth = 3, transparency = true)
    mesh!(a, m, color = (:orange, 0.2), transparency = true)
    scatter!(a, ps, markersize = 30, transparency = true)

    a = Axis3(
        f[1, 2], aspect = :data, clip = false,
        xautolimitmargin = (0, 0), yautolimitmargin = (0, 0), zautolimitmargin = (0, 0)
    )
    lines!(a, ls, linewidth = 3, transparency = true)
    mesh!(a, m, color = (:orange, 0.2), transparency = true)
    meshscatter!(a, ps, markersize = 0.15, transparency = false, transform_marker = false)
    f
end

@reference_test "collapsed Axis3" begin
    # See #5759
    fig = Figure()
    ax = Axis3(fig[1, 1], aspect = :data, limits = (0, 1, 0, 1, 5, 5))
    scatter!(ax, [0.2, 0.8], [0.2, 0.8], [5.0, 5.0], color = [1, 2], markersize = 20)
    scatter!(ax, [0.2, 0.8], [0.8, 0.2], [4.9, 5.1], color = :red, markersize = 20)
    fig
end

@reference_test "Colorbar for recipes" begin
    fig, ax, pl = barplot(1:3; color = 1:3, colormap = Makie.Categorical(:viridis), figure = (; size = (800, 800)))
    Colorbar(fig[1, 2], pl; size = 100)
    x = LinRange(-1, 1, 20)
    y = LinRange(-1, 1, 20)
    z = LinRange(-1, 1, 20)
    values = [sin(x[i]) * cos(y[j]) * sin(z[k]) for i in 1:20, j in 1:20, k in 1:20]

    # TO not make this fail in CairoMakie, we dont actually plot the volume
    _f, ax, cp = contour(-1 .. 1, -1 .. 1, -1 .. 1, values; levels = 10, colormap = :viridis)
    Colorbar(fig[2, 1], cp; size = 300)

    _f, ax, vs = volumeslices(x, y, z, values, colormap = :bluesreds)
    Colorbar(fig[2, 2], vs)

    # horizontal colorbars
    Colorbar(
        fig[1, 3][2, 1]; colorrange = (0, 10), colormap = :viridis,
        vertical = false
    )
    Colorbar(
        fig[1, 3][3, 1]; colorrange = (0, 5), size = 25,
        colormap = cgrad(:Spectral, 5; categorical = true), vertical = false
    )
    Colorbar(
        fig[1, 3][4, 1]; colorrange = (-1, 1), colormap = :heat, vertical = false, flipaxis = false,
        highclip = :cyan, lowclip = :red
    )
    xs = LinRange(0, 20, 50)
    ys = LinRange(0, 15, 50)
    zs = [cos(x) * sin(y) for x in xs, y in ys]
    ax, hm = contourf(
        fig[2, 3][1, 1], xs, ys, zs;
        colormap = :Spectral, levels = [-1, -0.5, -0.25, 0, 0.25, 0.5, 1]
    )
    Colorbar(fig[2, 3][1, 2], hm; ticks = -1:0.25:1)

    signed_sqrt(x) = sign(x) * sqrt(abs(x))
    signed_square(x) = sign(x) * x * x
    Makie.inverse_transform(::typeof(signed_sqrt)) = signed_square
    ax, hm = contourf(
        fig[3, :][1, 1], xs, ys, zs;
        colormap = :Spectral, colorscale = signed_sqrt, levels = [0, 0.25, 0.5, 1]
    )
    cb = Colorbar(fig[3, :][1, 2], hm; width = 200)

    fig
end

@reference_test "Colorbar mapping to contourf" begin
    l = [1, 2, 5, 10, 20, 50]
    x = 0:0.1:51
    y = 0:0.1:51
    z = [y for x in x, y in y]
    fig = Figure(size = (400, 600))
    ax, plt = contourf(fig[1, 1], x, y, z; levels = l)
    cb = Colorbar(fig[1, 2], plt; tellheight = false)

    arr = [0 0 NaN; 1 1 NaN; 3 3 NaN]
    a, hm = heatmap(fig[2, 1], arr; colormap = Makie.Categorical(:Paired_8), colorrange = (1, 3), lowclip = :black)
    Colorbar(fig[2, 2], hm)
    fig
end

@reference_test "datashader" begin
    airports = Point2f.(eachrow(readdlm(assetpath("airportlocations.csv"))))
    # Don't use the full dataset, since WGLMakie seems to time out if it's too big
    fewer = airports[RNG.rand(1:length(airports), 1000)]
    fig, ax, ds = datashader(fewer; async = false)
    Colorbar(fig[1, 2], ds; width = 100)
    hidedecorations!(ax)
    hidespines!(ax)

    normaldist = RNG.randn(Point2f, 100000)
    ds1 = normaldist .+ (Point2f(-1, 0),)
    ds2 = normaldist .+ (Point2f(1, 0),)
    ax, pl = datashader(fig[2, :], Dict("a" => ds1, "b" => ds2); async = false)
    hidedecorations!(ax)
    axislegend(ax)
    fig
end

@reference_test "Axis limits with translation, scaling and transform_func" begin
    f = Figure()
    a = Axis(f[1, 1], xscale = log10, yscale = log10)
    ps = Point2f.([0.1, 0.1, 1000, 1000], [1, 100, 1, 100])
    hl = linesegments!(a, ps[[1, 3, 2, 4]], color = :red)
    vl = linesegments!(a, ps, color = :blue)
    # translation happens before scale! here because scale! acts on scene and
    # translate! acts on the plot (these are combined by matmult)
    scale!(a.scene, 0.5, 2, 1.0)
    translate!(hl, 0, 1, 0)
    translate!(vl, 1, 0, 0)
    f
end

@reference_test "Latex labels after the fact" begin
    f = Figure(fontsize = 50)
    ax = Axis(f[1, 1])
    ax.xticks = ([3, 6, 9], [L"x", L"y", L"z"])
    ax.yticks = ([3, 6, 9], [L"x", L"y", L"z"])
    f
end

@reference_test "Rich text" begin
    f = Figure(fontsize = 30, size = (800, 600))
    ax = Axis(
        f[1, 1],
        limits = (1, 100, 0.001, 1),
        xscale = log10,
        yscale = log2,
        title = rich("A ", rich("title", color = :red, font = :bold_italic)),
        xlabel = "X" * subscript("label", fontsize = 25),
        ylabel = "Y" * superscript("label"),
    )
    gl = GridLayout(f[1, 2], tellheight = false)
    Label(gl[1, 1], rich("Hi", rich("Hi", offset = (0.2, 0.2), color = :blue)))
    Label(gl[2, 1], "X" * superscript("super") * subscript("sub"))
    Label(gl[3, 1], rich(left_subsup("92", "238"), "U"))
    Label(gl[4, 1], rich("SO", subsup("4", "2−")))
    Label(gl[5, 1], rich("x", subsup("f", "g")))
    f
end

@reference_test "Checkbox" begin
    f = Figure(size = (300, 200))
    Makie.Checkbox(f[1, 1])
    Makie.Checkbox(f[1, 2], checked = true)
    Makie.Checkbox(f[1, 3], checked = true, checkmark = Circle, roundness = 1, checkmarksize = 0.6)
    Makie.Checkbox(f[1, 4], checked = true, checkmark = Circle, roundness = 1, checkmarksize = 0.6, size = 20)
    Makie.Checkbox(f[1, 5], checkboxstrokewidth = 3)
    Makie.Checkbox(f[2, 1], checkboxstrokecolor_unchecked = :red)
    Makie.Checkbox(f[2, 2], checked = true, checkboxstrokecolor_checked = :cyan)
    Makie.Checkbox(f[2, 3], checked = true, checkmarkcolor_checked = :black)
    Makie.Checkbox(f[2, 4], checked = false, checkboxcolor_unchecked = :yellow)
    Makie.Checkbox(f[2, 5], checked = true, checkboxcolor_checked = :orange)
    f
end

@reference_test "Textbox" begin
    f = Figure()
    e = events(f)

    tb1 = Makie.Textbox(f[1, 1])
    Makie.set!(tb1, "1234567890qwertyuiop")
    Makie.focus!(tb1)
    click(e, 297, 221)
    Makie.defocus!(tb1)
    @test tb1.stored_string[] == "1234567890qwertyuiop"

    tb2 = Makie.Textbox(f[2, 1], width = 100)
    Makie.set!(tb2, "1234567890qwertyuiop")
    tb2.editor.cursors[] = [Makie.EditCursor(20)]
    Makie.focus!(tb2)
    send(e, Keyboard.backspace)
    Makie.defocus!(tb2)
    @test tb2.stored_string[] == "1234567890qwertyuiop"
    # should defocus!() or clicking away really not commit the change?
    # send(e, Keyboard.enter)
    # @test tb2.stored_string[] == "1234567890qwertyuio"

    tb3 = Makie.Textbox(f[3, 1], width = 100)
    Makie.set!(tb3, "1234567890qwertyuiop")
    tb3.editor.cursors[] = [Makie.EditCursor(20)]
    Makie.focus!(tb3)
    click(e, 259, 173) # between 7 and 8
    send(e, Keyboard.left)
    send(e, Keyboard.left)
    Makie.defocus!(tb3)
    @test tb3.stored_string[] == "1234567890qwertyuiop"
    # send(e, Keyboard.enter)
    # @test tb3.stored_string[] == "1234567890qwertyuiop"

    tb4 = Makie.Textbox(f[4, 1], width = 100)
    Makie.set!(tb4, "1234567890qwertyuiop")
    tb4.editor.cursors[] = [Makie.EditCursor(20)]
    tb4.editor.cursors[] = [Makie.EditCursor(10)]
    Makie.focus!(tb4)
    for _ in 1:8
        send(e, Keyboard.backspace)
    end
    Makie.defocus!(tb4)
    @test tb4.stored_string[] == "1234567890qwertyuiop"
    # send(e, Keyboard.enter)
    # @test tb4.stored_string[] == "12qwertyuiop"

    f
end

@reference_test "Button - Slider - Toggle - Textbox" begin
    f = Figure(size = (500, 250))
    Makie.Button(f[1, 1:2])
    Makie.Button(
        f[2, 1:2], buttoncolor = :orange, cornerradius = 20,
        strokecolor = :red, strokewidth = 2,  # TODO: allocate space for this
        fontsize = 16, labelcolor = :blue
    )

    IntervalSlider(f[1, 3])
    sl = IntervalSlider(
        f[2, 3], range = 0:100, linewidth = 20,
        color_inactive = :orange, color_active_dimmed = :lightgreen
    )
    Makie.set_close_to!(sl, 30, 70)

    Toggle(f[3, 1])
    t = Toggle(f[4, 1], framecolor_inactive = :lightblue, rimfraction = 0.6)
    t.orientation = 3pi / 4
    Toggle(f[3, 2], active = true, orientation = :horizontal)
    Toggle(
        f[4, 2], active = true, framecolor_inactive = :lightblue,
        framecolor_active = :yellow, rimfraction = 0.6, orientation = :vertical
    )

    Makie.Slider(f[3, 3])
    sl = Makie.Slider(
        f[4, 3], range = 0:100, linewidth = 20, color_inactive = :cyan,
        color_active_dimmed = :lightgreen
    )
    Makie.set_close_to!(sl, 30)

    Makie.Slider(f[3, 4])
    sl = Makie.Slider(f[4, 4], range = (0:100)u"m")
    Makie.set_close_to!(sl, 30.5u"m")

    gl = GridLayout(f[5, 1:3])
    Textbox(gl[1, 1])
    Textbox(
        gl[1, 2], bordercolor = :red, cornerradius = 0,
        placeholder = "test string", fontsize = 16, textcolor_placeholder = :blue
    )
    tb = Textbox(
        gl[1, 3], bordercolor = :black, cornerradius = 20,
        fontsize = 10, textcolor = :red, boxcolor = :lightblue
    )
    Makie.set!(tb, "some string")
    f
end

@reference_test "Toggle orientation" begin
    f = Figure()
    for x in 1:3, y in 1:3
        x == y == 2 && continue
        Box(f[x, y], color = :tomato)
        Toggle(f[x, y], orientation = atan(x - 2, 2 - y))
    end
    f
end

@reference_test "Color dim convert + Colorbar" begin
    f = Figure()
    a = Axis(f[1, 1][1, 1], title = "default colorrange")
    p = scatter!(a, 1:5, 1:5, color = (1:5) .* u"m", markersize = 20)
    scatter!(a, 6:10, 6:10, color = (6:10) .* u"m", markersize = 20; p.color_dim_convert)
    Colorbar(f[1, 1][1, 2], p)

    a2 = Axis(f[1, 2][1, 1], title = "set colorrange")
    p2 = scatter!(a2, 1:5, 1:5, color = (1:5) .* u"m", markersize = 20, colorrange = (1, 10))
    scatter!(a2, 6:10, 6:10, color = (6:10) .* u"m", markersize = 20; p2.color_dim_convert, colorrange = (1, 10))
    Colorbar(f[1, 2][1, 2], p2, ticks = [1, 3, 5, 10])

    a = Axis(f[2, 1][1, 1])
    p = scatter!(
        RNG.randn(50), RNG.randn(50),
        color = Categorical(["A" for _ in 1:50]),
        strokewidth = 1, strokecolor = :black, colormap = :heat
    )
    scatter!(
        (2 .+ RNG.randn(50)), (2.5 .+ RNG.randn(50)),
        color = Categorical(["B" for _ in 1:50]),
        color_dim_convert = p.color_dim_convert,
        strokewidth = 1, strokecolor = :black, colormap = :heat
    )
    scatter!(
        (3 .+ RNG.randn(50)), (5 .+ RNG.randn(50)),
        color = Categorical(["C" for _ in 1:50]),
        color_dim_convert = p.color_dim_convert,
        strokewidth = 1, strokecolor = :black, colormap = :heat
    )
    cb = Colorbar(f[2, 1][1, 2], p)

    a = Axis(f[2, 2][1, 1])
    hidedecorations!(a)
    p1 = heatmap!(10 .* RNG.rand(10, 10) .* u"K", colormap = :blues)
    p2 = scatter!(
        1:10,
        color = Categorical(["A", "B", "B", "C", "C", "C", "A", "A", "B", "B"]),
        colormap = :solar,
        markersize = 20, strokewidth = 1, strokecolor = :white
    )
    Colorbar(f[2, 2][1, 0], p1, unit_in_label = false, unit_in_ticklabel = true)
    Colorbar(f[2, 2][1, 2], p2)

    f
end

@reference_test "Inverting colorscale" begin
    colorscale = Observable{Any}(inv)
    kwargs = (colorscale, markersize = 20, strokecolor = :black, strokewidth = 1)

    # Tests:
    # rows: different colormap types (top continuous, middle Categorical, bottom banded)
    # columns: different color ranges that may result in different spacing

    # 1. colorscale = inv
    # Colorbar ticks are pre-colorscale and should continue to be in ascending
    # order (i.e. small at the bottom, large at the top). The shows colors should
    # be sampled based on post-colorscale values, which is inverse to what you
    # would usually see (smallest tick = highest scaled value = high end of colormap)
    # colors: (yellow, yellow, white) .. (dark purple, black, blue) (bottom to top)

    # 2. colorscale = log10
    # Ticks are pre-colorscale but formatted as 10^x, in ascending order. The
    # colorscale does not invert values, so we should see:
    # (dark purple, black, blue) .. (yellow, yellow, white)

    # 3. colorscale = identity
    # probably not worth testing?

    f = Figure(size = (500, 700))
    a, p = scatter(f[1, 1], 1:10, color = 1:10, colorrange = (1, 10); kwargs...)
    Colorbar(f[1, 2], p)
    a, p = scatter(f[1, 3], 1:10, color = 11:20; kwargs...)
    Colorbar(f[1, 4], p)
    a, p = scatter(f[1, 5], 1:10, color = 91:100; kwargs...)
    Colorbar(f[1, 6], p, ticks = (91:3:100, ["A", "B", "C", "D"]))

    a, p = scatter(f[2, 1], 1:10, color = 1:10, colorrange = (1, 10), colormap = Categorical(:magma); kwargs...)
    cb = Colorbar(f[2, 2], p)
    a, p = scatter(f[2, 3], 1:10, color = 11:20, colormap = Categorical(:magma); kwargs...)
    Colorbar(f[2, 4], p)
    a, p = scatter(f[2, 5], 1:10, color = 91:100, colormap = Categorical(:magma); kwargs...)
    Colorbar(f[2, 6], p, ticks = (91:3:100, ["A", "B", "C", "D"]))

    cg = cgrad(:terrain, 10, categorical = true)
    a, p = scatter(f[3, 1], 1:10, color = 1:10, colorrange = (1, 10), colormap = cg; kwargs...)
    cb = Colorbar(f[3, 2], p)
    a, p = scatter(f[3, 3], 1:10, color = 11:20, colormap = cg; kwargs...)
    Colorbar(f[3, 4], p)
    a, p = scatter(f[3, 5], 1:10, color = 91:100, colormap = cg; kwargs...)
    Colorbar(f[3, 6], p, ticks = (91:3:100, ["A", "B", "C", "D"]))

    f

    st = Makie.Stepper(f)
    Makie.step!(st)

    colorscale[] = log10
    Makie.step!(st)

    # colorscale[] = identity
    # Makie.step!(st)

    st
end

@reference_test "SliderGrid horizontal and vertical" begin
    f = Figure(size = (500, 400))
    SliderGrid(
        f[1, 1],
        (label = "A", range = 0:0.1:10, format = "{:.1f}", startvalue = 3),
        (label = "B", range = 0:0.1:10, format = "{:.1f}", startvalue = 7),
        (label = "C", type = IntervalSlider, range = 0:100, format = t -> "$(t[1]), $(t[2])"),
        width = 280,
    )
    SliderGrid(
        f[1, 2],
        (label = "X", range = 0:0.1:10, format = "{:.1f}", startvalue = 2),
        (label = "Y", range = 0:0.1:10, format = "{:.1f}", startvalue = 8),
        (label = "Z", type = IntervalSlider, range = 0:100, startvalues = (20, 80)),
        horizontal = false,
        height = 280,
    )
    f
end

@reference_test "Transformed and transparent blocks" begin
    rotated_by(angle) = bbox -> Makie.frame_rotation(angle, Makie.center(bbox))
    f = Figure(size = (900, 700))

    ax = Axis(f[1, 1], title = "Rotated Axis", backgroundcolor = :gray95)
    lines!(ax, 0 .. 10, sin, linewidth = 4)
    scatter!(ax, 0:10, sin.(0:10), color = :red)
    Makie.frame_transform!(rotated_by(pi / 10), ax)

    ax = Axis(f[1, 2], title = "alpha = 0.4", alpha = 0.4)
    lines!(ax, 0 .. 10, cos, linewidth = 20, color = :black)
    scatter!(ax, 0:10, cos.(0:10), color = :red, markersize = 30)

    ax = PolarAxis(f[2, 1], title = "Clipped PolarAxis", thetalimits = (0, 1.5pi), rlimits = (2, 10))
    scatter!(ax, range(0, 1.5pi, 60), range(1, 12, 60), color = 1:60, markersize = 25)

    ax = Axis3(f[2, 2], title = "Rotated Axis3")
    surface!(ax, range(-3, 3, 50), range(-3, 3, 50), (x, y) -> exp(-x^2 - y^2))
    Makie.frame_transform!(rotated_by(-pi / 12), ax)
    f
end

@reference_test "Nested transformed blocks" begin
    f = Figure(size = (760, 430))
    skew = Makie.Mat3f(1, 0.35, 0, 0, 1, 0, 0, 0, 1)

    layers = map(1:3) do i
        ax = Axis(
            f; bbox = BBox(50, 290, 130, 300), title = "layer $i", limits = (0, 10, -1.5, 1.5),
            xgridvisible = false, ygridvisible = false
        )
        Makie.frame_transform!(_ -> Makie.frame_translation(Vec2f(215, -50) * (i - 1)) * skew, ax)
        return ax
    end

    lines!(layers[1], 0 .. 10, sin, linewidth = 4)

    polar = PolarAxis(layers[2].blockscene; bbox = BBox(85, 255, 135, 295), thetalimits = (0, 1.5pi), rlimits = (2, 10))
    scatter!(polar, range(0, 1.5pi, 60), range(1, 12, 60), color = 1:60, markersize = 20)

    rotated = Axis(layers[3].blockscene; bbox = BBox(120, 230, 170, 260))
    Makie.frame_transform!(bbox -> Makie.frame_rotation(pi / 6, Makie.center(bbox)), rotated)
    heatmap!(rotated, [sin(x / 3) * cos(y / 3) for x in 1:20, y in 1:20])
    f
end

@reference_test "Scene clip shapes and groups" begin
    scene = Scene(size = (600, 400), camera = campixel!, backgroundcolor = :white, clear = true)
    scatter!(scene, [Point2f(x, y) for x in 0:20:600 for y in 0:20:400], color = :gray, markersize = 6)

    star = [100 .+ r .* Point2f(cos(a), sin(a)) for (r, a) in zip(repeat([95, 40], 5), range(0, 2pi, 11))]
    for (i, clip) in enumerate([Circle(Point2f(90, 90), 80.0f0), star, Rect2f(20.5, 20.5, 150, 120)])
        child = Scene(
            scene; viewport = Rect2i(200i - 200, 180, 200, 200), camera = cam3d!,
            clear = true, backgroundcolor = :lightblue, clip
        )
        surface!(child, range(-2, 2, 50), range(-2, 2, 50), (x, y) -> sin(2x) * cos(2y))
        center!(child)
    end

    pane = Scene(
        scene; viewport = Rect2i(20, 20, 560, 140), camera = campixel!,
        clear = true, backgroundcolor = :gray90, alpha = 0.7
    )
    content = Scene(
        pane; camera = campixel!, clip = nothing,
        frame_transform = Makie.frame_translation(Vec2f(-100.3, 30.6))
    )
    text!(content, [Point2f(120i, 60) for i in 0:7], text = ["item $i" for i in 0:7], fontsize = 24)
    lines!(content, [Point2f(20i, 30 + 20 * (i % 2)) for i in 0:45], linestyle = :dash, linewidth = 3)
    scene
end

@reference_test "LayerAlpha" begin
    f = Figure(size = (900, 600))
    points = [Point2f(x, sin(x)) for x in range(0, 10, 25)]
    for (i, alpha) in enumerate((0.5, LayerAlpha(0.5)))
        ax = Axis(f[i, 1], title = string(alpha))
        hlines!(ax, 0, color = :black, linewidth = 10)
        scatterlines!(ax, points; alpha, linewidth = 10, markersize = 30, color = :blue, markercolor = :orange, label = "scatterlines")
        axislegend(ax)
        scatter(f[i, 2], 0.3 .* RNG.randn(Point2f, 200); alpha, markersize = 40)
        poly(f[i, 3], [Circle(Point2f(x, 0), 1.0f0) for x in 1:3]; alpha, strokewidth = 15, strokecolor = :red)
    end
    f
end
