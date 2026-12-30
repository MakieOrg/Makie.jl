# Explores a table: choose the columns, filter with a condition, group by colour, look at the marginals, hover for details.
using Makie, Random, Statistics, Printf

struct Penguins
    species::Vector{String}
    columns::Dict{String, Vector{Float64}}
end
Base.length(table::Penguins) = length(table.species)

function simulate(n = 240)
    rng = Xoshiro(1)
    species = rand(rng, ["Adelie", "Chinstrap", "Gentoo"], n)
    size = Dict("Adelie" => 0.0, "Chinstrap" => 0.4, "Gentoo" => 1.6)
    draw(base, effect, spread) = [base + effect * size[s] + spread * randn(rng) for s in species]
    return Penguins(species, Dict("bill length" => draw(39, 5, 2.5), "bill depth" => draw(18.4, -2, 1), "flipper length" => draw(190, 17, 6), "body mass" => draw(3700, 850, 400)))
end

const CONDITION = r"^\s*(.+?)\s*(<|>)\s*(-?[0-9.]+)\s*$"
function matching(table::Penguins, condition::String)
    isempty(strip(condition)) && return trues(length(table))
    parts = match(CONDITION, condition)
    parts === nothing && error("write a condition like `body mass > 4000`")
    haskey(table.columns, parts[1]) || error("there is no column `$(parts[1])`")
    values, limit = table.columns[parts[1]], parse(Float64, parts[3])
    return parts[2] == "<" ? values .< limit : values .> limit
end

function make_app()
    table = simulate()
    names = sort(collect(keys(table.columns)))
    fig = Figure(; size = (1000, 720))

    controls = fig[1, 1:2] = GridLayout(; tellwidth = false)
    Label(controls[1, 1], "x"); xmenu = Menu(controls[1, 2]; options = names, default = "flipper length", width = 140)
    Label(controls[1, 3], "y"); ymenu = Menu(controls[1, 4]; options = names, default = "body mass", width = 140)
    Label(controls[1, 5], "Filter"); filter_box = Textbox(controls[1, 6]; placeholder = "body mass > 4000", width = 190)
    Label(controls[1, 7], "log y"); log_toggle = Toggle(controls[1, 8])
    Label(controls[1, 9], "Trend"); trend_check = Checkbox(controls[1, 10]; checked = true)

    ax = Axis(fig[3, 1])
    top = Axis(fig[2, 1]; ylabel = "count")
    side = Axis(fig[3, 2]; xlabel = "count")
    counts = Axis(fig[2, 2]; title = "Selected")
    summary = Label(fig[4, 1:2], ""; justification = :left, halign = :left)
    linkxaxes!(ax, top); linkyaxes!(ax, side)
    hidexdecorations!(top; grid = false); hideydecorations!(side; grid = false)
    rowsize!(fig.layout, 2, Relative(0.22)); colsize!(fig.layout, 2, Relative(0.22))

    selected = Observable(trues(length(table)))
    message = Observable("")
    on(filter_box.stored_string) do condition
        try
            selected[] = matching(table, something(condition, ""))
            message[] = ""
        catch error
            message[] = error isa ErrorException ? error.msg : "the filter failed"
        end
    end

    groups = unique(sort(table.species))
    for (i, group) in enumerate(groups)
        rows = lift(keep -> findall(keep .& (table.species .== group)), selected)
        points = lift((x, y, rows) -> Point2f.(table.columns[x][rows], table.columns[y][rows]), xmenu.selection, ymenu.selection, rows)
        color = Makie.wong_colors()[i]
        scatter!(
            ax, points; color = (color, 0.7), strokewidth = 0.5, markersize = 9, label = group,
            inspector_label = (plot, index, position) -> @sprintf("%s\n%.1f / %.1f", group, position[1], position[2])
        )
        hist!(top, lift(ps -> first.(ps), points); bins = 20, color = (color, 0.5))
        hist!(side, lift(ps -> last.(ps), points); bins = 20, color = (color, 0.5), direction = :x)

        ends = lift(points) do ps
            length(ps) < 3 && return Point2f[]
            x, y = first.(ps), last.(ps)
            slope = cov(x, y) / var(x)
            return [Point2f(u, mean(y) + slope * (u - mean(x))) for u in extrema(x)]
        end
        lines!(ax, ends; color, linewidth = 2, visible = trend_check.checked)
    end
    axislegend(ax; position = :lt)

    heights = lift(keep -> [count(keep .& (table.species .== group)) for group in groups], selected)
    barplot!(counts, 1:3, heights; color = Makie.wong_colors()[1:3], bar_labels = :y)
    counts.xticks = (1:3, first.(groups, 6)); ylims!(counts, 0, 120)

    onany(xmenu.selection, ymenu.selection, selected; update = true) do x, y, keep
        ax.xlabel = x; ax.ylabel = y
        foreach(reset_limits!, (ax, top, side, counts))
        return
    end
    on(on -> ax.yscale = on ? log10 : identity, log_toggle.active)
    onany(message, selected, ymenu.selection; update = true) do problem, keep, y
        values = table.columns[y][keep]
        summary.text = !isempty(problem) ? problem : isempty(values) ? "nothing selected" :
            @sprintf("%d of %d rows, %s: mean %.1f, median %.1f, standard deviation %.1f", count(keep), length(keep), y, mean(values), median(values), std(values))
        return
    end
    DataInspector(fig)
    return fig
end

# The toggle switches to an axis like this one
function examples()
    fig = Figure(); ax = Axis(fig[1, 1]; yscale = log10)
    scatter!(ax, [Point2f(1, 1), Point2f(2, 10)]; color = (:black, 0.7), strokewidth = 0.5, markersize = 9)
    lines!(ax, [Point2f(1, 1), Point2f(2, 10)]; linewidth = 2)
    return [fig]
end
