# Two chemicals react and spread (the Gray-Scott model), computed live in the page. Paint into the picture to add more.
using Makie, Printf, Random

struct Preset
    name::String
    feed::Float64
    kill::Float64
end
const PRESETS = [
    Preset("Coral", 0.0545, 0.062), Preset("Dividing cells", 0.0367, 0.0649), Preset("Maze", 0.029, 0.057),
    Preset("Holes", 0.039, 0.058), Preset("Worms", 0.058, 0.065), Preset("Waves", 0.014, 0.045),
]
const COLORS = [
    ("Lagoon", [:midnightblue, :teal, :mediumaquamarine, :moccasin, :white]),
    ("Ember", [:black, :darkred, :orangered, :gold, :lightyellow]),
    ("Ink", [:white, :lightsteelblue, :royalblue, :midnightblue, :black]),
    ("Orchid", [:indigo, :mediumvioletred, :salmon, :peachpuff, :white]),
]
const FEEDS = (0.008, 0.07)
const KILLS = (0.042, 0.068)

# Every cell has a frame of extra cells around it, so that all cells of the picture have neighbours.
mutable struct Reaction
    const feed::Vector{Float32}
    const kill::Vector{Float32}
    food::Matrix{Float32}
    eater::Matrix{Float32}
    next_food::Matrix{Float32}
    next_eater::Matrix{Float32}
    steps::Int
end
function Reaction(n)
    food() = ones(Float32, n + 2, n + 2)
    eater() = zeros(Float32, n + 2, n + 2)
    return Reaction(zeros(Float32, n + 2), zeros(Float32, n + 2), food(), eater(), food(), eater(), 0)
end
cells(r::Reaction) = size(r.food, 1) - 2
covered(r::Reaction) = count(>(0.15f0), r.eater) / length(r.eater)
picture(r::Reaction) = r.eater[2:(end - 1), 2:(end - 1)]
choose!(r::Reaction, feed, kill) = (fill!(r.feed, feed); fill!(r.kill, kill); r)

function repeat_border!(u)
    @views u[1, :] .= u[2, :]
    @views u[end, :] .= u[end - 1, :]
    @views u[:, 1] .= u[:, 2]
    @views u[:, end] .= u[:, end - 1]
    return
end
@inline function spread(u, i, j)
    return @inbounds 0.2f0 * (u[i - 1, j] + u[i + 1, j] + u[i, j - 1] + u[i, j + 1]) +
        0.05f0 * (u[i - 1, j - 1] + u[i + 1, j - 1] + u[i - 1, j + 1] + u[i + 1, j + 1]) - u[i, j]
end
function step!(r::Reaction)
    food, eater, next_food, next_eater, feed = r.food, r.eater, r.next_food, r.next_eater, r.feed
    repeat_border!(food)
    repeat_border!(eater)
    for j in 2:(size(food, 2) - 1)
        kill = r.kill[j]
        @inbounds @simd ivdep for i in 2:(size(food, 1) - 1)
            a, b, f = food[i, j], eater[i, j], feed[i]
            eaten = a * b * b
            next_food[i, j] = a + spread(food, i, j) - eaten + f * (1.0f0 - a)
            next_eater[i, j] = b + 0.5f0 * spread(eater, i, j) + eaten - (kill + f) * b
        end
    end
    r.food, r.next_food = next_food, food
    r.eater, r.next_eater = next_eater, eater
    r.steps += 1
    return
end

function square_distance(point, from, to)
    along, offset = to - from, point - from
    length2 = sum(abs2, along)
    t = length2 == 0 ? 0.0 : clamp(sum(along .* offset) / length2, 0.0, 1.0)
    return sum(abs2, offset - t * along)
end
function paint!(r::Reaction, from::Vec2d, to::Vec2d, radius)
    near(k) = max(1, floor(Int, min(from[k], to[k]) - radius)):min(cells(r), ceil(Int, max(from[k], to[k]) + radius) + 1)
    for j in near(2), i in near(1)
        square_distance(Vec2d(i - 0.5, j - 0.5), from, to) <= radius^2 || continue
        r.food[i + 1, j + 1] = 0.5f0
        r.eater[i + 1, j + 1] = 0.9f0
    end
    return
end
function sow!(r::Reaction, spots; rng = Xoshiro(4))
    for _ in 1:spots
        spot = cells(r) * rand(rng, Vec2d)
        paint!(r, spot, spot, 3.5)
    end
    return r
end
function restart!(r::Reaction, spots)
    fill!(r.food, 1)
    fill!(r.eater, 0)
    r.steps = 0
    return sow!(r, spots)
end

function bare_axis(place; kw...)
    ax = Axis(place; aspect = DataAspect(), kw...)
    hidedecorations!(ax)
    hidespines!(ax)
    foreach(name -> deregister_interaction!(ax, name), collect(keys(interactions(ax))))
    return ax
end

function make_app()
    main = restart!(choose!(Reaction(200), PRESETS[1].feed, PRESETS[1].kill), 14)
    previews = [restart!(choose!(Reaction(72), p.feed, p.kill), 5) for p in PRESETS]
    atlas = Reaction(260)
    atlas.feed .= range(FEEDS...; length = 262)
    atlas.kill .= range(KILLS...; length = 262)
    restart!(atlas, 160)

    fig = Figure(; size = (1100, 760), backgroundcolor = RGBf(0.965, 0.97, 0.98))
    top = fig[1, 1:2] = GridLayout()
    Label(top[1, 1], "Pattern lab"; font = :bold, fontsize = 22, halign = :left)
    Label(top[2, 1], "Two chemicals react and spread. Paint into the picture to add more."; halign = :left, color = :gray45)
    status = Observable(" ")
    Label(top[1:2, 2], status; halign = :right, tellwidth = false, color = :gray45)
    play = Button(top[1:2, 3]; label = "Pause", width = 80)
    again = Button(top[1:2, 4]; label = "Restart", width = 80)
    more = Button(top[1:2, 5]; label = "Settings", width = 80)
    rowgap!(top, 2)

    modal = Modal(fig; title = "Settings", width = 460, height = 270)
    form = SliderGrid(
        modal[1, 1:2],
        (label = "Feed", range = FEEDS[1]:0.0001:FEEDS[2], startvalue = PRESETS[1].feed, format = "{:.4f}"),
        (label = "Removal", range = KILLS[1]:0.0001:KILLS[2], startvalue = PRESETS[1].kill, format = "{:.4f}"),
        (label = "Speed", range = 1:40, startvalue = 14, format = "{} steps"),
        (label = "Brush", range = 2:20, startvalue = 5, format = "{} cells")
    )
    Label(modal[2, 1], "Colors")
    colors = Menu(modal[2, 2]; options = COLORS, default = "Lagoon")
    feed, kill, speed, brush = [slider.value for slider in form.sliders]
    colormap = lift(names -> to_colormap(names::Vector{Symbol}), colors.selection)

    tabs = Tabs(fig[2, 2], ["Pattern", "Surface", "Map", "Over time"])
    foreach(i -> set_tab!(tabs, i; closable = false), 1:4)
    look = (colormap = colormap, colorrange = (0, 0.4), interpolate = true)

    n = cells(main)
    flat = Observable(picture(main))
    canvas = bare_axis(tabs[1][1, 1])
    heatmap!(canvas, (0, n), (0, n), flat; look...)
    limits!(canvas, 0, n, 0, n)

    hills = Observable(picture(main))
    space = Axis3(tabs[2][1, 1]; aspect = (1, 1, 0.2), azimuth = 0.9, elevation = 0.7, protrusions = 0)
    hidedecorations!(space)
    hidespines!(space)
    surface!(space, (0, n), (0, n), hills; colormap, colorrange = (0, 0.4))
    limits!(space, 0, n, 0, n, 0, 0.45)

    overview = Observable(picture(atlas))
    chart = Axis(tabs[3][1, 1]; xlabel = "Feed", ylabel = "Removal", title = "Click to choose the settings of the pattern")
    foreach(name -> deregister_interaction!(chart, name), collect(keys(interactions(chart))))
    heatmap!(chart, FEEDS, KILLS, overview; look...)
    places = [Point2f(p.feed, p.kill) for p in PRESETS]
    scatter!(chart, places; color = :white, strokewidth = 1.5, markersize = 9)
    text!(chart, places; text = [p.name for p in PRESETS], color = :white, strokecolor = :black, strokewidth = 2, offset = (0, 8), align = (:center, :bottom))
    scatter!(chart, lift(Point2f, feed, kill); color = :transparent, strokecolor = :tomato, strokewidth = 4, markersize = 24)
    limits!(chart, FEEDS..., KILLS...)

    amounts = Observable(Point2f[])
    record = Axis(tabs[4][1, 1]; xlabel = "Step", ylabel = "Covered part of the picture", xtickformat = "{:.0f}", ytickformat = "{:.0%}")
    band!(record, lift(ps -> first.(ps), amounts), lift(ps -> zero(last.(ps)), amounts), lift(ps -> last.(ps), amounts); color = (:teal, 0.25))
    lines!(record, amounts; color = :teal, linewidth = 3)

    function show_progress()
        status[] = @sprintf("Step %d, %.1f million cells computed per picture", main.steps, speed[] * n^2 / 1.0e6)
        tabs.active[] == 4 || return
        notify(amounts)
        limits!(record, 0, max(1000, main.steps), 0, max(0.1, 1.1 * maximum(last, amounts[]; init = 0.0f0)))
        return
    end
    function show_active()
        tab = tabs.active[]
        tab == 1 && (flat[] = picture(main))
        tab == 2 && (hills[] = picture(main))
        tab == 3 && (overview[] = picture(atlas))
        return
    end
    function start_again()
        restart!(main, 14)
        amounts[] = [Point2f(0, covered(main))]
        show_active()
        show_progress()
        return
    end

    list = ScrollArea(fig[2, 1])
    stack = GridLayout(list[1, 1]; default_rowgap = 0, valign = :top)
    cards = [Card(stack[i, 1]; title = p.name, foldable = false, selected = i == 1) for (i, p) in enumerate(PRESETS)]
    thumbs = [Observable(picture(r)) for r in previews]
    function choose_preset(i)
        set_close_to!(form.sliders[1], PRESETS[i].feed)
        set_close_to!(form.sliders[2], PRESETS[i].kill)
        start_again()
        return
    end
    for (i, card) in enumerate(cards)
        ax = bare_axis(card[1, 1]; height = 120)
        heatmap!(ax, thumbs[i]; look...)
        on(_ -> choose_preset(i), card.headerclicks)
        on(events(ax).mousebutton) do event
            event.button == Mouse.left && event.action == Mouse.press && is_mouseinside(ax) && choose_preset(i)
            return
        end
    end
    colsize!(fig.layout, 1, Fixed(230))

    onany(feed, kill) do f, k
        choose!(main, f, k)
        covered(main) == 0 && sow!(main, 14)
        foreach((card, p) -> card.selected = p.feed == f && p.kill == k, cards, PRESETS)
        return
    end

    on(_ -> (show_active(); show_progress()), tabs.active)

    playing = Observable(true)
    on(_ -> playing[] = !playing[], play.clicks)
    on(playing) do on
        play.label = on ? "Pause" : "Play"
        return
    end
    on(_ -> start_again(), again.clicks)
    on(_ -> open!(modal), more.clicks)

    last_point = Ref(Vec2d(NaN))
    function paint_to_mouse()
        point = Vec2d(mouseposition(canvas))
        paint!(main, isnan(last_point[]) ? point : last_point[], point, brush[])
        last_point[] = point
        flat[] = picture(main)
        return
    end
    on(events(canvas).mousebutton) do event
        event.button == Mouse.left || return
        last_point[] = Vec2d(NaN)
        event.action == Mouse.press && tabs.active[] == 1 && is_mouseinside(canvas) && paint_to_mouse()
        return
    end
    on(events(canvas).mouseposition) do _
        isnan(last_point[]) || paint_to_mouse()
        return
    end
    onany(events(chart).mouseposition, events(chart).mousebutton) do _, _
        tabs.active[] == 3 && ispressed(chart, Mouse.left) && is_mouseinside(chart) || return
        point = mouseposition(chart)
        set_close_to!(form.sliders[1], point[1])
        set_close_to!(form.sliders[2], point[2])
        return
    end

    on(events(fig).tick) do tick
        playing[] || return
        foreach(_ -> step!(main), 1:speed[])
        tabs.active[] == 3 && foreach(_ -> step!(atlas), 1:speed[])
        show_active()
        i = mod1(tick.count, length(previews))
        if previews[i].steps < 9000
            foreach(_ -> step!(previews[i]), 1:60)
            thumbs[i][] = picture(previews[i])
        end
        if i == 1
            push!(amounts[], Point2f(main.steps, covered(main)))
            length(amounts[]) > 1500 && deleteat!(amounts[], 1:2:1500)
            show_progress()
        end
        return
    end
    return fig
end
