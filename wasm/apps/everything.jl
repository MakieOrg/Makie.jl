# All controls, the common plots and what scripts do with them, in one figure: the app for testing the build.
using Makie, Dates, Printf

function make_app()
    fig = Figure(; size = (1100, 820))
    signal_ax = Axis(fig[1, 1]; title = "Signal", xlabel = "x", ylabel = "y")
    map_ax = Axis(fig[1, 2]; title = "Map")
    dates_ax = Axis(fig[1, 4]; title = "Dates")
    bars_ax = Axis(fig[2, 1]; title = rich("Bars ", rich("rich", color = :tomato)))
    hist_ax = Axis(fig[2, 2]; title = "Histogram")
    space_ax = Axis3(fig[2, 4]; title = "Space")

    sliders = SliderGrid(fig[3, 1], (label = "Frequency", range = 1:0.5:10, startvalue = 3, format = "{:.1f}"), (label = "Count", range = 10:10:200, startvalue = 100))
    interval = IntervalSlider(fig[3, 2]; range = 0:0.1:10, startvalues = (2, 8))
    row = fig[4, 1:4] = GridLayout(; tellwidth = false)
    points_on = Toggle(row[1, 1]; active = true); Label(row[1, 2], "Points")
    dashed = Checkbox(row[1, 3]); Label(row[1, 4], "Dashed")
    log_on = Toggle(row[1, 5]); Label(row[1, 6], "log y")
    color = Menu(row[1, 7]; options = ["dodgerblue", "tomato", "seagreen"], width = 130)
    power = Menu(row[1, 8]; options = [("linear", 1), ("square", 2), ("root", 0.5)], width = 110)
    title = Textbox(row[1, 9]; placeholder = "title", width = 120)
    add, clear, play = [Button(row[1, i]; label) for (i, label) in zip(10:12, ("Add", "Clear", "Play"))]

    frequency, count = [slider.value for slider in sliders.sliders]
    xs = lift((limits, n) -> collect(range(limits...; length = n)), interval.interval, count)
    signal = lift((x, f, p) -> Point2f.(x, 1.5 .+ abs.(sin.(f .* x)) .^ p), xs, frequency, power.selection)
    lines!(signal_ax, signal; color = lift(Symbol, color.selection), linestyle = lift(on -> on ? :dash : :solid, dashed.checked), label = "line")
    scatter!(
        signal_ax, signal; visible = points_on.active, color = (:black, 0.6), markersize = 6, label = "points",
        inspector_label = (plot, index, position) -> @sprintf("%d: %.2f", index, position[2])
    )
    axislegend(signal_ax; position = :rt)

    values = lift(f -> [sin(f * x / 10) * cos(y / 5) for x in 1:30, y in 1:20], frequency)
    heat = heatmap!(map_ax, values); contour!(map_ax, values; color = :white, levels = 5)
    Colorbar(fig[1, 3], heat)

    start = DateTime(2026, 1, 1)
    lines!(dates_ax, lift(n -> [start + Hour(6i) for i in 1:n], count), lift(n -> cumsum(cos.((1:n) ./ 9)), count); color = :seagreen)
    barplot!(bars_ax, 1:3, lift(f -> [f, 2f, 5.0], frequency); color = Makie.wong_colors()[1:3], bar_labels = :y)
    bars_ax.xticks = (1:3, ["one", "two", "three"])
    hist!(hist_ax, lift(points -> last.(points), signal); bins = 15, color = (:purple, 0.5)); band!(hist_ax, [1.5, 2.5], [0.0, 0.0], [4.0, 9.0]; color = (:orange, 0.3))
    scatter!(space_ax, lift((x, f) -> [Point3f(cos(f * u), sin(f * u), u) for u in x], xs, frequency); color = lift(x -> collect(x), xs), markersize = 6)

    added = Observable(0)
    on(add.clicks) do _
        added[] += 1
        lines!(signal_ax, [Point2f(x, added[] / 2 + cos(x)^2) for x in 0:0.2:10]; color = :gray50)
        text!(signal_ax, Point2f(9, added[] / 2); text = "line $(added[])", align = (:right, :bottom))
    end
    on(clear.clicks) do _
        for plot in copy(signal_ax.scene.plots)[3:end]
            delete!(signal_ax, plot)
        end
        added[] = 0; reset_limits!(signal_ax)
    end
    on(on -> signal_ax.yscale = on ? log10 : identity, log_on.active)
    on(text -> signal_ax.title = something(text, "Signal"), title.stored_string)

    playing = Observable(false)
    on(_ -> playing[] = !playing[], play.clicks)
    on(events(fig).tick) do tick
        playing[] && set_close_to!(sliders.sliders[1], 1 + mod(tick.time, 9))
    end
    DataInspector(signal_ax)
    return fig
end

# what the buttons and the toggle create
function examples()
    fig = Figure(); ax = Axis(fig[1, 1]; yscale = log10)
    lines!(ax, [Point2f(1, 1), Point2f(2, 10)]; color = :gray50); text!(ax, Point2f(1, 1); text = "line", align = (:right, :bottom))
    scatter!(ax, [Point2f(1, 1), Point2f(2, 10)]; color = (:black, 0.6), markersize = 6)
    return [fig]
end
