# The page as a Makie screen: finds the plots under the mouse with WGLMakie's picking, in the page's JavaScript.
import ..WhiskHost, ..Makie
struct Screen <: Makie.MakieScreen
    scene::Scene
end
Base.isopen(::Screen) = true
Base.size(screen::Screen) = size(screen.scene)
# `render!` finds out itself what was added and removed
Base.insert!(screen::Screen, ::Scene, ::Plot) = screen
Base.delete!(::Screen, ::Scene, ::Plot) = nothing
Base.delete!(::Screen, ::Scene) = nothing
Base.empty!(::Screen) = nothing
Base.resize!(::Screen, ::Int, ::Int) = nothing        # the page does it

open_screen!(fig::Figure) = (Makie.CURRENT_BACKEND[] = @__MODULE__; Makie.push_screen!(fig.scene, Screen(fig.scene)); return)

# A page has no other kind of screen, so the compiler can follow every way to ask what is under the mouse.
function Makie.getscreen(scene::Scene, ::Union{Missing, Module})
    return isempty(scene.current_screens) ? nothing : first(scene.current_screens)::Screen
end

const PickedPlot = Tuple{Union{Nothing, Plot}, Int}
const NOTHING_PICKED = (nothing, 0)
# There is no page while the build records. It sets here what is "under the mouse".
const PICKED_IN_BUILD = Ref{PickedPlot}(NOTHING_PICKED)

# the page writes each hit as three numbers: the two halves of the plot's id, and the index
function picked_plot(hits::Vector{UInt32}, n::Int)
    id = string(UInt64(hits[3n - 2]) << 32 | hits[3n - 1])
    haskey(PLOTS, id) || return NOTHING_PICKED
    plot = PLOTS[id]
    return (plot, Int(hits[3n]) + !(plot isa Volume))
end
function ask_page(name::String, capacity::Int, area::Vararg{Float64, 4})
    WhiskHost.in_module() || return PickedPlot[PICKED_IN_BUILD[]]
    hits = zeros(UInt32, 3 * capacity)
    count = Int(WhiskHost.JSFunction(name)(hits, area...))
    return PickedPlot[picked_plot(hits, n) for n in 1:count]
end

const MAX_PLOTS_NEARBY = 1000
function Makie.pick_sorted(::Scene, ::Screen, xy, range)
    return filter!(hit -> hit[1] !== nothing, ask_page("pick_sorted", MAX_PLOTS_NEARBY, Float64(xy[1]), Float64(xy[2]), Float64(range), 0.0))
end
function Makie.pick_closest(::Scene, ::Screen, xy, range)
    return only(ask_page("pick_closest", 1, Float64(xy[1]), Float64(xy[2]), Float64(range), 0.0))
end
Makie.pick(::Scene, ::Screen, xy::Makie.VecTypes{2}) = only(ask_page("pick_area", 1, Float64(xy[1]), Float64(xy[2]), 1.0, 1.0))
function Makie.pick(::Scene, ::Screen, area::Rect2)
    (x, y), (w, h) = minimum(area), widths(area)
    w, h = round(Int, w), round(Int, h)
    hits = ask_page("pick_area", w * h, Float64(x), Float64(y), Float64(w), Float64(h))
    return WhiskHost.in_module() ? reshape(hits, w, h) : fill(PICKED_IN_BUILD[], w, h)
end

# Copying text in a Textbox ends here; pasting comes from the page as an event.
@eval Makie.InteractiveUtils clipboard(text) = ($(WhiskHost.JSFunction)("copy")(String(text)); nothing)
