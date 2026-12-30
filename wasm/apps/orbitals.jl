# Mixes two states of the hydrogen atom, computed on a grid in the page: 3D contours, a cloud, slices, and what follows from them.
using Makie, Printf

const N = 57
const STATES = [
    ("1s", (1, 0, 0)), ("2s", (2, 0, 0)), ("2p z", (2, 1, 0)), ("2p x", (2, 1, 1)), ("3s", (3, 0, 0)), ("3p z", (3, 1, 0)),
    ("3d z²", (3, 2, 0)), ("3d xz", (3, 2, 1)), ("3d xy", (3, 2, -2)), ("4d z²", (4, 2, 0)), ("4f z³", (4, 3, 0)), ("4f xyz", (4, 3, -2)), ("4f x³", (4, 3, 3)),
]
const State = NTuple{3, Int}

function legendre(l, m, x)
    previous, current = 0.0, prod(1.0:2:(2m - 1)) * sqrt(max(0.0, 1 - x^2))^m
    for k in (m + 1):l
        previous, current = current, ((2k - 1) * x * current - (k + m - 1) * previous) / (k - m)
    end
    return current
end
function laguerre(k, a, x)
    previous, current = 0.0, 1.0
    for i in 1:k
        previous, current = current, ((2i - 1 + a - x) * current - (i - 1 + a) * previous) / i
    end
    return current
end
function wave_function((n, l, m)::State, x, y, z)
    r = sqrt(x^2 + y^2 + z^2)
    around = m < 0 ? sin(-m * atan(y, x)) : cos(m * atan(y, x))
    return exp(-r / n) * (2r / n)^l * laguerre(n - l - 1, 2l + 1, 2r / n) * legendre(l, abs(m), r == 0 ? 0.0 : z / r) * around
end

struct Pair3D
    coords::Vector{Float64}
    first::Array{Float32, 3}
    second::Array{Float32, 3}
end
function on_grid(state::State, coords)
    values = [Float32(wave_function(state, x, y, z)) for x in coords, y in coords, z in coords]
    return values ./ sqrt(sum(abs2, values) * Float32(step(coords))^3)
end
function Pair3D(a::State, b::State)
    reach = (4, 10, 17, 26)[max(a[1], b[1])]
    coords = range(-reach, reach; length = N)
    return Pair3D(collect(coords), on_grid(a, coords), on_grid(b, coords))
end

# The parts of `cos(mix) first + sin(mix) exp(-i time) second`, relative to the largest value it can have
function combine(pair::Pair3D, mix, time, part::String)
    p, q = Float32(cos(mix)), Float32(sin(mix))
    peak = maximum(abs(p * a) + abs(q * b) for (a, b) in zip(pair.first, pair.second))
    c, s = Float32(cos(time)), Float32(sin(time))
    part == "real part" && return @. (p * pair.first + q * c * pair.second) / peak
    return @. hypot(p * pair.first + q * c * pair.second, q * s * pair.second) / peak
end

function shells(coords, size::Array{Float32, 3})
    width = 2 * step_of(coords); sums = zeros(N ÷ 4); counts = zeros(Int, N ÷ 4)
    for (k, z) in enumerate(coords), (j, y) in enumerate(coords), (i, x) in enumerate(coords)
        shell = floor(Int, sqrt(x^2 + y^2 + z^2) / width) + 1
        shell <= length(sums) || continue
        sums[shell] += size[i, j, k]^2; counts[shell] += 1
    end
    radii = ((1:length(sums)) .- 0.5) .* width
    heights = sums ./ counts .* radii .^ 2
    return Point2f.(radii, heights ./ maximum(heights))
end
step_of(coords) = coords[2] - coords[1]
function mean_position(coords, size::Array{Float32, 3})
    total = 0.0; position = Vec3d(0)
    for (k, z) in enumerate(coords), (j, y) in enumerate(coords), (i, x) in enumerate(coords)
        weight = Float64(size[i, j, k])^2
        total += weight; position += weight * Vec3d(x, y, z)
    end
    return position / total
end

function make_app()
    fig = Figure(; size = (1200, 800))

    top = fig[1, 1:3] = GridLayout(; tellwidth = false)
    Label(top[1, 1], "Mix"); first_menu = Menu(top[1, 2]; options = STATES, default = "3d z²", width = 100)
    Label(top[1, 3], "with"); second_menu = Menu(top[1, 4]; options = STATES, default = "4f z³", width = 100)
    Label(top[1, 5], "Show"); part = Menu(top[1, 6]; options = ["real part", "magnitude"], width = 130)
    Label(top[1, 7], "as"); view = Menu(top[1, 8]; options = ["contours", "cloud", "slices"], width = 120)
    play = Button(top[1, 9]; label = "Play", width = 80)

    state_sliders = SliderGrid(
        fig[4, 1],
        (label = "Mix", range = 0:0.01:1, startvalue = 0.4, format = "{:.2f}"),
        (label = "Time", range = 0:0.001:6.283, startvalue = 0, format = "{:.2f}"),
        (label = "Contour", range = 0.04:0.01:0.8, startvalue = 0.2, format = "{:.2f}")
    )
    slice_sliders = SliderGrid(fig[4, 2:3], [(label = name, range = 1:N, startvalue = N ÷ 2 + 1, format = "slice {}") for name in ("x", "y", "z")]...)
    mix, time, level = [slider.value for slider in state_sliders.sliders]

    pair = lift((a, b) -> Pair3D(a::State, b::State), first_menu.selection, second_menu.selection)
    coords = lift(p -> p.coords, pair)
    ends = lift(c -> (first(c), last(c)), coords)
    values = lift((p, m, t, name) -> combine(p, m * π / 2, t, name::String), pair, mix, time, part.selection)
    levels = lift(l -> [-l, l], level)
    colors = (colormap = :balance, colorrange = (-1, 1))
    shown(name) = lift(chosen -> chosen::String == name, view.selection)

    space = Axis3(fig[2:3, 1]; aspect = :data, azimuth = 0.9, elevation = 0.35, xlabel = "x", ylabel = "y", zlabel = "z", title = "Hydrogen atom")
    contour!(space, ends, ends, ends, values; levels, colormap = :balance, colorrange = lift(l -> (-1.6l, 1.6l), level), alpha = 0.9, visible = shown("contours"))
    faint = [RGBAf(c.r, c.g, c.b, abs(t)^1.5) for (c, t) in zip(cgrad(:balance, 101; categorical = true), range(-1, 1; length = 101))]
    volume!(space, ends, ends, ends, values; algorithm = :absorption, absorption = 25.0f0, colormap = faint, colorrange = (-1, 1), visible = shown("cloud"))
    x, y, z = [slider.value for slider in slice_sliders.sliders]
    volumeslices!(space, coords, coords, coords, values; yz_index = x, xz_index = y, xy_index = z, colors..., interpolate = true, bbox_visible = false, visible = shown("slices"))

    slices = (
        (fig[2, 2], "x", "y", 1, 2, lift((v, k) -> v[:, :, k], values, z)),
        (fig[2, 3], "x", "z", 1, 3, lift((v, j) -> v[:, j, :], values, y)),
        (fig[3, 2], "y", "z", 2, 3, lift((v, i) -> v[i, :, :], values, x)),
    )
    axes = map(slices) do (place, xlabel, ylabel, across, up, slice)
        ax = Axis(place; xlabel, ylabel, aspect = DataAspect())
        heatmap!(ax, coords, coords, slice; colors..., interpolate = true)
        contour!(ax, coords, coords, slice; levels, color = :black, linewidth = 1)
        horizontal, vertical = slice_sliders.sliders[across], slice_sliders.sliders[up]
        vlines!(ax, lift((c, i) -> c[i], coords, horizontal.value); color = (:black, 0.4), linestyle = :dash)
        hlines!(ax, lift((c, i) -> c[i], coords, vertical.value); color = (:black, 0.4), linestyle = :dash)
        deregister_interaction!(ax, :rectanglezoom)
        on(events(ax).mouseposition) do _
            ispressed(ax, Mouse.left) && is_mouseinside(ax) || return
            position = mouseposition(ax)
            set_close_to!(horizontal, argmin(abs.(coords[] .- position[1]))); set_close_to!(vertical, argmin(abs.(coords[] .- position[2])))
            return
        end
        return ax
    end

    magnitude = lift((p, m, t) -> combine(p, m * π / 2, t, "magnitude"), pair, mix, time)
    radial = Axis(fig[3, 3]; xlabel = "distance from the nucleus", title = "Probability", titlesize = 14)
    curve = lift((c, v) -> shells(c, v), coords, magnitude)
    band!(radial, lift(ps -> first.(ps), curve), lift(ps -> zero(last.(ps)), curve), lift(ps -> last.(ps), curve); color = (:purple, 0.25))
    lines!(radial, curve; color = :purple, linewidth = 2)
    hideydecorations!(radial)
    summary = lift(coords, magnitude) do c, v
        position = round.(mean_position(c, v); digits = 2) .+ 0.0
        @sprintf("%d values computed in the page. Lengths in Bohr radii. Mean position of the electron: %.2f, %.2f, %.2f", length(v), position...)
    end
    Label(fig[5, 1:3], summary; tellwidth = false)

    on(ends; update = true) do (low, high)
        foreach(ax -> limits!(ax, low, high, low, high), axes)
        limits!(space, low, high, low, high, low, high)
        limits!(radial, 0, high, 0, 1.1)
        return
    end
    colsize!(fig.layout, 1, Relative(0.5))

    playing = Observable(false)
    on(playing) do on
        play.label = on ? "Pause" : "Play"
    end
    on(_ -> playing[] = !playing[], play.clicks)
    on(events(fig).tick) do tick
        playing[] && set_close_to!(state_sliders.sliders[2], mod(time[] + 1.5 * tick.delta_time, 2π))
        return
    end
    return fig
end
