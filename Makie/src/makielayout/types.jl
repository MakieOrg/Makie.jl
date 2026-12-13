const Optional{T} = Union{Nothing, T}


struct AxisAspect
    aspect::Float32
end

struct DataAspect end

struct Cycle
    attribute_lookup::Dict{Symbol, Int}
    palette_keys::Vector{Symbol}
    covary::Bool
end

function Base.:(==)(a::Cycle, b::Cycle)
    return a.covary == b.covary &&
        a.palette_keys == b.palette_keys &&
        a.attribute_lookup == b.attribute_lookup
end

Cycle(cycle::Cycle) = cycle
Cycle(cycle; covary = false) = Cycle(cycle, covary)
function Cycle(cycle, covary)
    attribute_lookup = Dict{Symbol, Int}()
    palette_keys = Symbol[] # keep order
    flatten_cycle!(attribute_lookup, palette_keys, cycle)
    return Cycle(attribute_lookup, palette_keys, covary)
end

# convert input to internal format
function unique_push!(vec, val)
    idx = findfirst(==(val), vec)
    if isnothing(idx)
        push!(vec, val)
        return length(vec)
    else
        return idx
    end
end

flatten_cycle!(lookup, keys, ::Nothing) = nothing
function flatten_cycle!(lookup, keys, s::Symbol)
    lookup[s] = unique_push!(keys, s)
    return
end
function flatten_cycle!(lookup, keys, p::Pair{Symbol, Symbol})
    lookup[p[1]] = unique_push!(keys, p[2])
    return
end
function flatten_cycle!(lookup, keys, p::Pair{Vector{Symbol}, Symbol})
    idx = unique_push!(keys, p[2])
    foreach(k -> lookup[k] = idx, first(p))
    return
end
flatten_cycle!(lookup, keys, v::Vector) = foreach(x -> flatten_cycle!(lookup, keys, x), v)

attrsyms(cycle::Cycle) = keys(cycle.attribute_lookup)
palettesyms(cycle::Cycle) = cycle.palette_keys

function get_cycle_attribute(palettes, attribute::Symbol, index::Int, cycle::Cycle)
    palette_idx = cycle.attribute_lookup[attribute]
    palette_key = cycle.palette_keys[palette_idx]
    palette = to_value(palettes[palette_key])
    if cycle.covary
        return palette[mod1(index, length(palette))]
    else
        cis = CartesianIndices(Tuple(length(to_value(palettes[s])) for s in palettesyms(cycle)))
        n = length(cis)
        k = mod1(index, n)
        idx = Tuple(cis[k])
        return palette[idx[palette_idx]]
    end
end

"""
    Cycled(i::Int)

If a `Cycled` value is passed as an attribute to a plotting function,
it is replaced with the value from the cycler for this attribute (as
long as there is one defined) at the index `i`.
"""
struct Cycled
    i::Int
end

"""
    LinearTicks(n_ideal::Int)

LinearTicks with ideally a number of `n_ideal` tick marks.
"""
struct LinearTicks
    n_ideal::Int

    function LinearTicks(n_ideal)
        if n_ideal <= 0
            error("Ideal number of ticks can't be smaller than 0, but is $n_ideal")
        end
        return new(n_ideal)
    end
end

struct WilkinsonTicks
    k_ideal::Int
    k_min::Int
    k_max::Int
    Q::Vector{Tuple{Float64, Float64}}
    granularity_weight::Float64
    simplicity_weight::Float64
    coverage_weight::Float64
    niceness_weight::Float64
end

"""
    MultipleTicks(n_ideal, multiple, suffix[; strip_zero])

Like LinearTicks but for multiples of `multiple`.
Example where approximately 5 numbers should be found
that are multiples of pi, printed like "1π", "2π", etc.:

```julia
MultiplesTicks(5, pi, "π")
```

If `strip_zero == true`, then the resulting labels
will be checked and any label that is a multiple of 0
will be set to "0".
"""
struct MultiplesTicks
    n_ideal::Int
    multiple::Float64
    suffix::String
    strip_zero::Bool
end

MultiplesTicks(n_ideal, multiple, suffix; strip_zero = false) = MultiplesTicks(n_ideal, multiple, suffix, strip_zero)

"""
    AngularTicks(label_factor, suffix[, n_ideal::Vector{Vec2f}])

Sets up AngularTicks with a predetermined amount of ticks. `label_factor` can be
used to transform the tick labels from radians to degree. `suffix` is added to
the end of the generated label strings. `n_ideal` can be used to affect the ideal
number of ticks. It represents a set of linear function which are combined using
`mapreduce(v -> v[1] * delta + v[2], min, m.n_ideal)` where
`delta = maximum(limits) - minimum(limits)`.
"""
struct AngularTicks
    label_factor::Float64
    suffix::String
    n_ideal::Vector{Vec2f}
    function AngularTicks(label_factor, suffix, n_ideal = [Vec2f(0, 9), Vec2f(3.8, 4)])
        return new(label_factor, suffix, n_ideal)
    end
end


# """
#     LogitTicks{T}(linear_ticks::T)

# Wraps any other tick object.
# Used to apply a linear tick searching algorithm on a logit-transformed interval.
# """
# struct LogitTicks{T}
#     linear_ticks::T
# end

"""
    LogTicks{T}(linear_ticks::T)

Wraps any other tick object.
Used to apply a linear tick searching algorithm on a log-transformed interval.
"""
struct LogTicks{T}
    linear_ticks::T
end

"""
    PseudologTicks(n_ideal::Int = 5)

Tick finder for axes using `Makie.pseudolog10`. Picks decade ticks (`±10ᵏ`) with a step
chosen so that roughly `n_ideal` ticks are produced overall, anchors zero when it is in the
visible range, and falls back to `WilkinsonTicks` when no decade fits the window.
"""
struct PseudologTicks
    n_ideal::Int
end
PseudologTicks() = PseudologTicks(5)

"""
    SymlogTicks(n_ideal::Int = 5)

Tick finder for axes using `Makie.Symlog10`. Picks decade ticks (`±10ᵏ`) outside the scale's
linear region, anchors zero when it is in the visible range, and falls back to
`WilkinsonTicks` inside the linear region. The `n_ideal` parameter is a soft target for the
total number of ticks produced.
"""
struct SymlogTicks
    n_ideal::Int
end
SymlogTicks() = SymlogTicks(5)

"""
    IntervalsBetween(n::Int, mirror::Bool = true)

Indicates to create n-1 minor ticks between every pair of adjacent major ticks.
"""
struct IntervalsBetween
    n::Int
    mirror::Bool
    function IntervalsBetween(n::Int, mirror::Bool)
        n < 2 && error("You can't have $n intervals (must be at least 2 which means 1 minor tick)")
        return new(n, mirror)
    end
end
IntervalsBetween(n) = IntervalsBetween(n, true)

include("ticklocators/linear.jl")
include("ticklocators/wilkinson.jl")

mutable struct LineAxis
    parent::Scene
    attributes::Attributes
    graph::ComputePipeline.ComputeGraphView
    elements::Dict{Symbol, Any}
end

struct LimitReset
    prev_pressed::Vector{Bool}
end
LimitReset() = LimitReset(fill(false, 3))

mutable struct RectangleZoom
    callback::Function
    active::Observable{Bool}
    restrict_x::Bool
    restrict_y::Bool
    from::Union{Nothing, Point2d}
    to::Union{Nothing, Point2d}
    rectnode::Observable{Rect2d}
    modifier::Any # e.g. Keyboard.left_alt, or some other button that needs to be pressed to start rectangle... Defaults to `true`, which means no modifier needed
    # The selection rectangle mesh is created lazily on the first drag:
    # it costs a Scene + mesh plot per Axis but is rarely ever used.
    mesh_initialized::Bool
end

function RectangleZoom(callback::Function; restrict_x = false, restrict_y = false, modifier = true)
    return RectangleZoom(
        callback, Observable(false), restrict_x, restrict_y,
        nothing, nothing, Observable(Rect2d(0, 0, 1, 1)), modifier, false
    )
end

mutable struct TicklabelspaceReset
    delay::Float64
    idle_time::Float64
    tick_listener::Union{Nothing, Observables.ObserverFunction}
    prev_xticklabelspace::Union{Automatic, Symbol, Float64}
    prev_yticklabelspace::Union{Automatic, Symbol, Float64}
end

TicklabelspaceReset(delay) = TicklabelspaceReset(delay, 0.0, nothing, 0.0, 0.0)

struct ScrollZoom
    speed::Float32
    ticklabelspace_reset::TicklabelspaceReset
end

ScrollZoom(speed, reset_delay::Real) = ScrollZoom(speed, TicklabelspaceReset(reset_delay))

struct DragPan
    ticklabelspace_reset::TicklabelspaceReset
end

DragPan(reset_delay::Real) = DragPan(TicklabelspaceReset(reset_delay))


struct DragRotate
end

mutable struct FocusOnCursor
    last_time::Float64
    timeout::Float64
    skip::Int64
end
FocusOnCursor(skip, timeout = 0.1) = FocusOnCursor(1.0e-9 * time_ns(), timeout, skip)

struct ScrollEvent
    x::Float32
    y::Float32
end

struct KeysEvent
    keys::Set{Makie.Keyboard.Button}
end

tickinfo = """
The following is a list of common tick objects.

Numeric:
- A vector of numbers
- A tuple with two vectors `(numbers, labels)` where `labels` can be any objects that `text` can handle.
- [`WilkinsonTicks`](@ref), the default tick finder for linear ticks
- [`LinearTicks`](@ref), an alternative tick finder for linear ticks
- [`LogTicks`](@ref), a wrapper that applies any other wrapped tick finder on log-transformed values
- [`MultiplesTicks`](@ref), for finding ticks at multiples of a given value, such as `π`
- [`AngularTicks`](@ref), for finding tick steps that are fitting for angles with base 12 numbering (90° instead of 100)

DateTime:
- A vector of `DateTime`s
- A tuple with two vectors `(datetimes, labels)`
- [`DateTimeTicks`](@ref), the default tick finder for datetime ticks
"""

tickformatinfo = """
The following is a list of common tick formatter objects.

Numeric:
- A `Function` that takes a vector of numbers and returns a vector of labels. A label can be anything
    that can be plotted by the `text` primitive.
- A `String` which is used as a format specifier for `Format.jl`. For example, `"{:.2f}kg"`
    formats numbers rounded to 2 decimal digits and with the suffix `kg`.

DateTime:
- A `Function` that takes a vector of datetimes and returns a vector of labels. A label can be anything
    that can be plotted by the `text` primitive.
- A `String` which is used to construct a `Dates.DateFormat` object for use with `Dates.format`. For example, `"dd.mm.yyyy"`.
- A `Dates.DateFormat` object which is used with `Dates.format` like the `String` option.
"""

"""
A 2D axis which can be plotted into.

**Constructors**

```julia
Axis(fig_or_scene; palette = nothing, kwargs...)
```
"""
@Block Axis <: AbstractAxis begin
    scene::Scene
    xaxislinks::Vector{Axis}
    yaxislinks::Vector{Axis}
    mouseeventhandle::MouseEventHandle
    scrollevents::Observable{ScrollEvent}
    keysevents::Observable{KeysEvent}
    interactions::Dict{Symbol, Tuple{Bool, Any}}
    xaxis::LineAxis
    yaxis::LineAxis
    elements::Dict{Symbol, Any}
    @attributes begin
        """
        Global state for the x dimension conversion.
        """
        dim1_conversion = nothing
        """
        Global state for the y dimension conversion.
        """
        dim2_conversion = nothing

        "Controls whether the x dim_convert is shown in ticklabels."
        x_unit_in_ticklabel::Union{Bool, Automatic} = automatic
        "Controls whether the y dim_convert is shown in ticklabels."
        y_unit_in_ticklabel::Union{Bool, Automatic} = automatic
        "Controls whether the x dim_convert is shown in the xlabel."
        x_unit_in_label::Union{Bool, Automatic} = automatic
        "Controls whether the y dim_convert is shown in the ylabel."
        y_unit_in_label::Union{Bool, Automatic} = automatic
        """
        Formatter for the xlabel suffix generated from dim_converts. Can be a
        Format.jl format string or a callback function acting acting on the
        label suffix generated from the dim convert.
        Can also be a plain String replacing an active dim_convert label.
        """
        xlabel_suffix = "[{}]"
        """
        Formatter for the ylabel suffix generated from dim_converts. Can be a
        Format.jl format string or a callback function acting acting on the
        label suffix generated from the dim convert.
        Can also be a plain String replacing an active dim_convert label.
        """
        ylabel_suffix = "[{}]"

        """
        The content of the x axis label.
        The value can be any non-vector-valued object that the `text` primitive supports.
        """
        xlabel = ""
        """
        The content of the y axis label.
        The value can be any non-vector-valued object that the `text` primitive supports.
        """
        ylabel = ""
        """
        The content of the axis title.
        The value can be any non-vector-valued object that the `text` primitive supports.
        """
        title = ""
        "The font family of the title."
        titlefont = :bold
        "The title's font size."
        titlesize::Float64 = @inherit(:fontsize, 16.0f0)
        "The gap between axis and title."
        titlegap::Float64 = 4.0f0
        "Controls if the title is visible."
        titlevisible::Bool = true
        """
        The horizontal alignment of the title.
        The subtitle always follows this alignment setting.

        Options are `:center`, `:left` or `:right`.
        """
        titlealign::Symbol = :center
        "The color of the title"
        titlecolor::RGBAf = @inherit(:textcolor, :black)
        "The axis title line height multiplier."
        titlelineheight::Float64 = 1
        """
        The content of the axis subtitle.
        The value can be any non-vector-valued object that the `text` primitive supports.
        """
        subtitle = ""
        "The font family of the subtitle."
        subtitlefont = :regular
        "The subtitle's font size."
        subtitlesize::Float64 = @inherit(:fontsize, 16.0f0)
        "The gap between subtitle and title."
        subtitlegap::Float64 = 0
        "Controls if the subtitle is visible."
        subtitlevisible::Bool = true
        "The color of the subtitle"
        subtitlecolor::RGBAf = @inherit(:textcolor, :black)
        "The axis subtitle line height multiplier."
        subtitlelineheight::Float64 = 1
        "The font family of the xlabel."
        xlabelfont = :regular
        "The font family of the ylabel."
        ylabelfont = :regular
        "The color of the xlabel."
        xlabelcolor::RGBAf = @inherit(:textcolor, :black)
        "The color of the ylabel."
        ylabelcolor::RGBAf = @inherit(:textcolor, :black)
        "The font size of the xlabel."
        xlabelsize::Float64 = @inherit(:fontsize, 16.0f0)
        "The font size of the ylabel."
        ylabelsize::Float64 = @inherit(:fontsize, 16.0f0)
        "Controls if the xlabel is visible."
        xlabelvisible::Bool = true
        "Controls if the ylabel is visible."
        ylabelvisible::Bool = true
        "The additional padding between the xlabel and the ticks or axis."
        xlabelpadding::Float64 = 3.0f0
        "The additional padding between the ylabel and the ticks or axis."
        ylabelpadding::Float64 = 5.0f0 # xlabels usually have some more visual padding because of ascenders, which are larger than the hadvance gaps of ylabels
        "The xlabel rotation in radians."
        xlabelrotation = Makie.automatic
        "The ylabel rotation in radians."
        ylabelrotation = Makie.automatic
        "The font family of the xticklabels."
        xticklabelfont = :regular
        "The font family of the yticklabels."
        yticklabelfont = :regular
        "The color of xticklabels."
        xticklabelcolor = @inherit(:textcolor, :black)
        "The color of yticklabels."
        yticklabelcolor = @inherit(:textcolor, :black)
        "The font size of the xticklabels."
        xticklabelsize::Float64 = @inherit(:fontsize, 16.0f0)
        "The font size of the yticklabels."
        yticklabelsize::Float64 = @inherit(:fontsize, 16.0f0)
        "Controls if the xticklabels are visible."
        xticklabelsvisible::Bool = true
        "Controls if the yticklabels are visible."
        yticklabelsvisible::Bool = true
        "The space reserved for the xticklabels. Can be set to `Makie.automatic` to automatically determine the space needed, `:max_auto` to only ever grow to fit the current ticklabels, or a specific value."
        xticklabelspace::Union{Makie.Automatic, Symbol, Float64} = Makie.automatic
        "The space reserved for the yticklabels. Can be set to `Makie.automatic` to automatically determine the space needed, `:max_auto` to only ever grow to fit the current ticklabels, or a specific value."
        yticklabelspace::Union{Makie.Automatic, Symbol, Float64} = Makie.automatic
        "The space between xticks and xticklabels."
        xticklabelpad::Float64 = 2.0f0
        "The space between yticks and yticklabels."
        yticklabelpad::Float64 = 4.0f0
        "The counterclockwise rotation of the xticklabels in radians."
        xticklabelrotation::Float64 = 0.0f0
        "The counterclockwise rotation of the yticklabels in radians."
        yticklabelrotation::Float64 = 0.0f0
        "The horizontal and vertical alignment of the xticklabels."
        xticklabelalign::Union{Makie.Automatic, Tuple{Symbol, Symbol}} = Makie.automatic
        "The horizontal and vertical alignment of the yticklabels."
        yticklabelalign::Union{Makie.Automatic, Tuple{Symbol, Symbol}} = Makie.automatic
        "The size of the xtick marks."
        xticksize::Float64 = 5.0f0
        "The size of the ytick marks."
        yticksize::Float64 = 5.0f0
        "Controls if the xtick marks are visible."
        xticksvisible::Bool = true
        "Controls if the ytick marks are visible."
        yticksvisible::Bool = true
        "The alignment of the xtick marks relative to the axis spine (0 = out, 1 = in, 0.5 = centered). `:out_spine` and `:in_spine` start the marks at the spine centerline instead."
        xtickalign = 0.0f0
        "The alignment of the ytick marks relative to the axis spine (0 = out, 1 = in, 0.5 = centered). `:out_spine` and `:in_spine` start the marks at the spine centerline instead."
        ytickalign = 0.0f0
        "The width of the xtick marks."
        xtickwidth::Float64 = 1.0f0
        "The width of the ytick marks."
        ytickwidth::Float64 = 1.0f0
        "The color of the xtick marks."
        xtickcolor = RGBf(0, 0, 0)
        "The color of the ytick marks."
        ytickcolor = RGBf(0, 0, 0)
        "Controls if the x ticks and minor ticks are mirrored on the other side of the Axis."
        xticksmirrored::Bool = false
        "Controls if the y ticks and minor ticks are mirrored on the other side of the Axis."
        yticksmirrored::Bool = false
        "Locks interactive panning in the x direction."
        xpanlock::Bool = false
        "Locks interactive panning in the y direction."
        ypanlock::Bool = false
        "Locks interactive zooming in the x direction."
        xzoomlock::Bool = false
        "Locks interactive zooming in the y direction."
        yzoomlock::Bool = false
        "Controls if rectangle zooming affects the x dimension."
        xrectzoom::Bool = true
        "Controls if rectangle zooming affects the y dimension."
        yrectzoom::Bool = true
        "The width of the axis spines."
        spinewidth::Float64 = 1.0f0
        "Controls if the x grid lines are visible."
        xgridvisible::Bool = true
        "Controls if the y grid lines are visible."
        ygridvisible::Bool = true
        "The width of the x grid lines."
        xgridwidth::Float64 = 1.0f0
        "The width of the y grid lines."
        ygridwidth::Float64 = 1.0f0
        "The color of the x grid lines."
        xgridcolor = RGBAf(0, 0, 0, 0.12)
        "The color of the y grid lines."
        ygridcolor = RGBAf(0, 0, 0, 0.12)
        "The linestyle of the x grid lines."
        xgridstyle = nothing
        "The linestyle of the y grid lines."
        ygridstyle = nothing
        "Controls if the x minor grid lines are visible."
        xminorgridvisible::Bool = false
        "Controls if the y minor grid lines are visible."
        yminorgridvisible::Bool = false
        "The width of the x minor grid lines."
        xminorgridwidth::Float64 = 1.0f0
        "The width of the y minor grid lines."
        yminorgridwidth::Float64 = 1.0f0
        "The color of the x minor grid lines."
        xminorgridcolor = RGBAf(0, 0, 0, 0.05)
        "The color of the y minor grid lines."
        yminorgridcolor = RGBAf(0, 0, 0, 0.05)
        "The linestyle of the x minor grid lines."
        xminorgridstyle = nothing
        "The linestyle of the y minor grid lines."
        yminorgridstyle = nothing
        "Controls if the bottom axis spine is visible."
        bottomspinevisible::Bool = true
        "Controls if the left axis spine is visible."
        leftspinevisible::Bool = true
        "Controls if the top axis spine is visible."
        topspinevisible::Bool = true
        "Controls if the right axis spine is visible."
        rightspinevisible::Bool = true
        "The color of the bottom axis spine."
        bottomspinecolor::RGBAf = :black
        "The color of the left axis spine."
        leftspinecolor::RGBAf = :black
        "The color of the top axis spine."
        topspinecolor::RGBAf = :black
        "The color of the right axis spine."
        rightspinecolor::RGBAf = :black
        """
        Controls the forced aspect ratio of the axis.

        The default `nothing` will not constrain the aspect ratio.
        The axis area will span the available width and height in the layout.

        `DataAspect()` reduces the effective axis size within the available layout space
        so that the axis aspect ratio width/height matches that of the data limits.
        For example, if the x limits range from 0 to 300 and the y limits from 100 to 250, `DataAspect()` will result
        in an aspect ratio of `(300 - 0) / (250 - 100) = 2`.
        The limit widths are measured after applying `xscale` and `yscale`: with `log10` scales,
        x limits from 1 to 100 and y limits from 1000 to 10000 result in an aspect ratio of `2 / 1 = 2`.
        This can be useful when plotting images, because the image will be displayed unsquished.

        `AxisAspect(ratio)` reduces the effective axis size within the available layout space
        so that the axis aspect ratio width/height matches `ratio`.

        Note that both `DataAspect` and `AxisAspect` can result in excess whitespace around the axis.
        To make a `GridLayout` aware of aspect ratio constraints, refer to the `Aspect` column or row size setting.
        """
        aspect = nothing
        "The vertical alignment of the axis within its suggested bounding box."
        valign = :center
        "The horizontal alignment of the axis within its suggested bounding box."
        halign = :center
        "The width of the axis."
        width = nothing
        "The height of the axis."
        height = nothing
        "Controls if the parent layout can adjust to this element's width"
        tellwidth::Bool = true
        "Controls if the parent layout can adjust to this element's height"
        tellheight::Bool = true
        "The relative margins added to the autolimits in x direction."
        xautolimitmargin::Tuple{Float64, Float64} = (0.05f0, 0.05f0)
        "The relative margins added to the autolimits in y direction."
        yautolimitmargin::Tuple{Float64, Float64} = (0.05f0, 0.05f0)
        """
        Controls what numerical tick values are calculated for the x axis.

        To determine tick values and labels, Makie first calls `Makie.get_ticks(xticks, xscale, xtickformat, xmin, xmax)`.
        If there is no special method defined for the current combination of
        ticks, scale and formatter which returns both tick values and labels at once,
        then the numerical tick values will be determined using
        `xtickvalues = Makie.get_tickvalues(xticks, xscale, xmin, xmax)` after which the labels are determined using
        `Makie.get_ticklabels(xtickformat, xtickvalues)`.

        $tickinfo
        """
        xticks = Makie.automatic
        """
        The formatter for the ticks on the x axis.

        Usually, the tick values are determined first using `Makie.get_tickvalues`, after which
        `Makie.get_ticklabels(xtickformat, xtickvalues)` is called. If there is a special method defined,
        tick values and labels can be determined together using `Makie.get_ticks` instead. Check the
        docstring for `xticks` for more information.

        $tickformatinfo
        """
        xtickformat = Makie.automatic
        """
        Controls what numerical tick values are calculated for the y axis.

        To determine tick values and labels, Makie first calls `Makie.get_ticks(yticks, yscale, ytickformat, ymin, ymax)`.
        If there is no special method defined for the current combination of
        ticks, scale and formatter which returns both tick values and labels at once,
        then the numerical tick values will be determined using
        `ytickvalues = Makie.get_tickvalues(yticks, yscale, ymin, ymax)` after which the labels are determined using
        `Makie.get_ticklabels(ytickformat, ytickvalues)`.

        $tickinfo
        """
        yticks = Makie.automatic
        """
        The formatter for the ticks on the y axis.

        Usually, the tick values are determined first using `Makie.get_tickvalues`, after which
        `Makie.get_ticklabels(ytickformat, ytickvalues)` is called. If there is a special method defined,
        tick values and labels can be determined together using `Makie.get_ticks` instead. Check the
        docstring for `yticks` for more information.

        $tickformatinfo
        """
        ytickformat = Makie.automatic
        "The button for panning."
        panbutton::IsPressedInputType = Makie.Mouse.right
        "The key for limiting panning to the x direction."
        xpankey::IsPressedInputType = Makie.Keyboard.x
        "The key for limiting panning to the y direction."
        ypankey::IsPressedInputType = Makie.Keyboard.y
        "The key for limiting zooming to the x direction."
        xzoomkey::IsPressedInputType = Makie.Keyboard.x
        "The key for limiting zooming to the y direction."
        yzoomkey::IsPressedInputType = Makie.Keyboard.y
        "Button that needs to be pressed to allow scroll zooming."
        zoombutton::IsPressedInputType = true
        "The key (and button) combination for triggering a limit reset (equivalent to `reset_limits!(ax)`)"
        resetlimitskey::IsPressedInputType = Exclusively((Keyboard.left_control | Keyboard.right_control) & Mouse.left)
        "The key (and button) combination for triggering a limit recalculation (equivalent to `autolimits!(ax)`)"
        recomputelimitskey::IsPressedInputType = (Keyboard.left_control | Keyboard.right_control) & (Keyboard.left_shift | Keyboard.right_shift) & Mouse.left

        "The position of the x axis (`:bottom` or `:top`)."
        xaxisposition::Symbol = :bottom
        "The position of the y axis (`:left` or `:right`)."
        yaxisposition::Symbol = :left
        """
        If `true`, limits the x axis spine's extent to the outermost major tick marks.
        Can also be set to a `Tuple{Bool,Bool}` to control each side separately.
        """
        xtrimspine::Union{Bool, Tuple{Bool, Bool}} = false
        """
        If `true`, limits the y axis spine's extent to the outermost major tick marks.
        Can also be set to a `Tuple{Bool,Bool}` to control each side separately.
        """
        ytrimspine::Union{Bool, Tuple{Bool, Bool}} = false
        "The background color of the axis."
        backgroundcolor::RGBAf = :white
        "Controls if the ylabel's rotation is flipped."
        flip_ylabel::Bool = false
        """
        If `autolimitaspect` is set to a number, the limits of the axis
        will autoadjust such that the ratio of the limits to the axis size equals
        that number.

        For example, if the axis size is 100 x 200, then with `autolimitaspect = 1`,
        the autolimits will also have a ratio of 1 to 2. The setting `autolimitaspect = 1`
        is the complement to `aspect = AxisAspect(1)`, but while `aspect` changes the axis
        size, `autolimitaspect` changes the limits to achieve the desired ratio.
        The limit ratio is measured after applying `xscale` and `yscale`, so with `log10` scales
        `autolimitaspect = 1` gives one decade the same length on both axes.

        !!! warning
            `autolimitaspect` can introduce cyclical updates which result in stack overflow errors.
            This happens when the expanded limits have different ticks than the unexpanded ones.
            The difference in size causes a relayout which might again result in different autolimits
            to match the new aspect ratio, new ticks and again a relayout.

            You can hide the ticklabels or fix `xticklabelspace` and `yticklabelspace` to avoid the relayouts.
            You can choose the amount of space manually or pick the current automatic one with `tight_ticklabel_spacing!`.

        """
        autolimitaspect = nothing
        """
        Can be used to manually specify which axis limits are desired.

        The `limits` attribute cannot be used to read out the actual limits of the axis.
        The value of `limits` does not change when interactively zooming and panning and the axis can be reset
        accordingly using the function `reset_limits!`.

        The function `autolimits!` resets the value of `limits` to `(nothing, nothing)` and adjusts the axis limits according
        to the extents of the plots added to the axis.

        The value of `limits` can be a four-element tuple `(xlow, xhigh, ylow, yhigh)` where each value
        can be a real number or `nothing`.
        It can also be a tuple `(x, y)` where `x` and `y` can be `nothing` or a tuple `(low, high)`.
        In all cases, `nothing` means that the respective limit values will be automatically determined.

        Automatically determined limits are also influenced by `xautolimitmargin` and `yautolimitmargin`.

        The convenience functions `xlims!` and `ylims!` allow to set only the x or y part of `limits`.
        The function `limits!` is another option to set both x and y simultaneously.
        """
        limits = (nothing, nothing)
        "The align mode of the axis in its parent GridLayout."
        alignmode = Inside()
        "Controls if the y axis goes upwards (false) or downwards (true)"
        yreversed::Bool = false
        "Controls if the x axis goes rightwards (false) or leftwards (true)"
        xreversed::Bool = false
        "Controls if minor ticks on the x axis are visible"
        xminorticksvisible::Bool = false
        "The alignment of x minor ticks on the axis spine, see `xtickalign`."
        xminortickalign = 0.0f0
        "The tick size of x minor ticks"
        xminorticksize::Float64 = 3.0f0
        "The tick width of x minor ticks"
        xminortickwidth::Float64 = 1.0f0
        "The tick color of x minor ticks"
        xminortickcolor = :black
        """
        The tick locator for the minor ticks of the x axis.

        Common objects that can be used are:
        - `IntervalsBetween`, divides the space between two adjacent major ticks into `n` intervals
          for `n-1` minor ticks
        - A vector of numbers
        """
        xminorticks = IntervalsBetween(2)
        "Controls if minor ticks on the y axis are visible"
        yminorticksvisible::Bool = false
        "The alignment of y minor ticks on the axis spine, see `ytickalign`."
        yminortickalign = 0.0f0
        "The tick size of y minor ticks"
        yminorticksize::Float64 = 3.0f0
        "The tick width of y minor ticks"
        yminortickwidth::Float64 = 1.0f0
        "The tick color of y minor ticks"
        yminortickcolor = :black
        """
        The tick locator for the minor ticks of the y axis.

        Common objects that can be used are:
        - `IntervalsBetween`, divides the space between two adjacent major ticks into `n` intervals
          for `n-1` minor ticks
        - A vector of numbers
        """
        yminorticks = IntervalsBetween(2)
        """
        The scaling function for the x axis.

        Can be any invertible function, some predefined options are
        `identity`, `log`, `log2`, `log10`, `sqrt`, `logit`, `Makie.pseudolog10`, `Makie.Symlog10`, `Makie.AsinhScale`, `Makie.SinhScale`, `Makie.LogScale`, `Makie.LuptonAsinhScale`, and `Makie.PowerScale`.
        To use a custom function, you have to define appropriate methods for `Makie.inverse_transform`,
        `Makie.defaultlimits` and `Makie.defined_interval`.

        If the scaling function is only defined over a limited interval,
        no plot object may have a source datum that lies outside of that range.
        For example, there may be no x value lower than or equal to 0 when `log`
        is selected for `xscale`. What matters are the source data, not the user-selected
        limits, because all data have to be transformed, irrespective of whether they
        lie inside or outside of the current limits.

        The axis scale may affect tick finding and formatting, depending
        on the values of `xticks` and `xtickformat`.
        """
        xscale = identity
        """
        The scaling function for the y axis.

        Can be any invertible function, some predefined options are
        `identity`, `log`, `log2`, `log10`, `sqrt`, `logit`, `Makie.pseudolog10`, `Makie.Symlog10`, `Makie.AsinhScale`, `Makie.SinhScale`, `Makie.LogScale`, `Makie.LuptonAsinhScale`, and `Makie.PowerScale`.
        To use a custom function, you have to define appropriate methods for `Makie.inverse_transform`,
        `Makie.defaultlimits` and `Makie.defined_interval`.

        If the scaling function is only defined over a limited interval,
        no plot object may have a source datum that lies outside of that range.
        For example, there may be no y value lower than or equal to 0 when `log`
        is selected for `yscale`. What matters are the source data, not the user-selected
        limits, because all data have to be transformed, irrespective of whether they
        lie inside or outside of the current limits.

        The axis scale may affect tick finding and formatting, depending
        on the values of `yticks` and `ytickformat`.
        """
        yscale = identity
    end
end

RectangleZoom(f::Function, ax::Axis; kw...) = RectangleZoom(f; kw...)

function initialize_selection_mesh!(r::RectangleZoom, ax::Axis)
    r.mesh_initialized && return r
    r.mesh_initialized = true
    rect_scene = Scene(ax.scene)
    selection_vertices = lift(
        _selection_vertices, rect_scene, Observable(ax.scene), ax.finallimits,
        r.rectnode
    )
    # manually specify correct faces for a rectangle with a rectangle hole inside
    faces = [1 2 5; 5 2 6; 2 3 6; 6 3 7; 3 4 7; 7 4 8; 4 1 8; 8 1 5]
    # plot to blockscene, so ax.scene stays exclusive for user plots
    # That's also why we need to pass `ax.scene` to _selection_vertices, so it can project to that space
    mesh = mesh!(
        rect_scene,
        selection_vertices, faces, space = :pixel,
        color = (:black, 0.2), shading = NoShading,
        inspectable = false, transparency = true, overdraw = true, visible = r.active
    )
    # translate forward so selection mesh and frame are never behind data
    translate!(mesh, 0, 0, 1000)
    return r
end

function _axis_limits_are_valid(ax::Axis, lims::Rect)
    mi, ma = extrema(lims)
    return all(isfinite, mi) && all(isfinite, ma) && all(>(0), widths(lims)) &&
        validate_limits_for_scale((mi[1], ma[1]), ax.xscale[]) &&
        validate_limits_for_scale((mi[2], ma[2]), ax.yscale[])
end

function RectangleZoom(ax::Axis; kw...)
    return RectangleZoom(ax; kw...) do newlims
        if _axis_limits_are_valid(ax, newlims)
            ax.localxlimits[] = (left(newlims), right(newlims))
            ax.localylimits[] = (bottom(newlims), top(newlims))
        else
            @warn "Rectangle zoom ignored: selected limits are invalid for this axis scale" selected_limits = newlims visible_limits = ax.finallimits[] xscale = ax.xscale[] yscale = ax.yscale[] maxlog = 1
        end
        return
    end
end

"""
Create a colorbar that shows a continuous or categorical colormap with ticks
chosen according to the colorrange.

You can set colorrange and colormap manually, or pass a plot object as the second argument
to copy its respective attributes.

## Constructors

```julia
Colorbar(fig_or_scene; kwargs...)
Colorbar(fig_or_scene, plot::AbstractPlot; kwargs...)
Colorbar(fig_or_scene, heatmap::Union{Heatmap, Image}; kwargs...)
Colorbar(fig_or_scene, contourf::Makie.Contourf; kwargs...)
```
"""
@Block Colorbar begin
    axis::LineAxis
    @attributes begin
        "The color bar label string."
        label = ""
        "The label color."
        labelcolor = @inherit(:textcolor, :black)
        "The label font family."
        labelfont = :regular
        "The label font size."
        labelsize = @inherit(:fontsize, 16.0f0)
        "Controls if the label is visible."
        labelvisible = true
        "The gap between the label and the ticks."
        labelpadding = 5.0f0
        "The label rotation in radians."
        labelrotation = Makie.automatic
        "The font family of the tick labels."
        ticklabelfont = :regular
        "The font size of the tick labels."
        ticklabelsize = @inherit(:fontsize, 16.0f0)
        "Controls if the tick labels are visible."
        ticklabelsvisible = true
        "The color of the tick labels."
        ticklabelcolor = @inherit(:textcolor, :black)
        "The size of the tick marks."
        ticksize = 5.0f0
        "Controls if the tick marks are visible."
        ticksvisible = true
        "The ticks."
        ticks = Makie.automatic
        "Format for ticks."
        tickformat = Makie.automatic
        "The space reserved for the tick labels. Can be set to `Makie.automatic` to automatically determine the space needed, `:max_auto` to only ever grow to fit the current ticklabels, or a specific value."
        ticklabelspace::Union{Makie.Automatic, Symbol, Float64} = Makie.automatic
        "The gap between tick labels and tick marks."
        ticklabelpad = 3.0f0
        "The alignment of the tick marks relative to the axis spine (0 = out, 1 = in, 0.5 = centered). `:out_spine` and `:in_spine` start the marks at the spine centerline instead."
        tickalign = 0.0f0
        "The line width of the tick marks."
        tickwidth = 1.0f0
        "The color of the tick marks."
        tickcolor = RGBf(0, 0, 0)
        "The horizontal and vertical alignment of the tick labels."
        ticklabelalign = Makie.automatic
        "The rotation of the ticklabels."
        ticklabelrotation = 0.0f0
        "The line width of the spines."
        spinewidth = 1.0f0
        "Controls if the top spine is visible."
        topspinevisible = true
        "Controls if the right spine is visible."
        rightspinevisible = true
        "Controls if the left spine is visible."
        leftspinevisible = true
        "Controls if the bottom spine is visible."
        bottomspinevisible = true
        "The color of the top spine."
        topspinecolor = RGBf(0, 0, 0)
        "The color of the left spine."
        leftspinecolor = RGBf(0, 0, 0)
        "The color of the right spine."
        rightspinecolor = RGBf(0, 0, 0)
        "The color of the bottom spine."
        bottomspinecolor = RGBf(0, 0, 0)
        "The vertical alignment of the colorbar in its suggested bounding box."
        valign = :center
        "The horizontal alignment of the colorbar in its suggested bounding box."
        halign = :center
        "Controls if the colorbar is oriented vertically."
        vertical = true
        "Flips the axis to the right if vertical and to the top if horizontal."
        flipaxis = true
        "Flips the colorbar label if the axis is vertical."
        flip_vertical_label = false
        "The width setting of the colorbar. Use `size` to set width or height relative to colorbar orientation instead."
        width = Auto()
        "The height setting of the colorbar."
        height = Auto()
        "Controls if the parent layout can adjust to this element's width"
        tellwidth = true
        "Controls if the parent layout can adjust to this element's height"
        tellheight = true

        "The colormap that the colorbar uses."
        colormap = @inherit(:colormap, :viridis)
        "The range of values depicted in the colorbar."
        colorrange = automatic
        """
        Sets the color values of the Colorbar. The number of unique color values will set the number
        of categories for a categorical colormap. If `colorrange` is not given, this will set a
        default colorrange.
        """
        values = [0, 1]
        "The color of the high clip triangle."
        highclip = automatic
        "The color of the low clip triangle."
        lowclip = automatic
        "The axis scale"
        scale = identity
        "Sets the alpha value of the colormap."
        alpha = 1.0

        "Sets the color dim conversion. `automatic` gives the colorbar a conversion of its own."
        dim_conversion = automatic
        "Controls whether the dim conversion is shown in ticklabels."
        unit_in_ticklabel::Union{Bool, Automatic} = automatic
        "Controls whether the dim conversion is shown in the Colorbar label."
        unit_in_label::Union{Bool, Automatic} = automatic
        """
        Formatter for the label suffix generated from dim conversions. Can be a
        Format.jl format string or a callback function acting acting on the
        label suffix generated from the dim convert.
        Can also be a plain String replacing an active dim conversion label.
        """
        label_suffix = "[{}]"

        "The align mode of the colorbar in its parent GridLayout."
        alignmode = Inside()

        "The number of samples used for drawing the colormap. (This only affects continuous and banded colormaps.)"
        nsteps = 100

        "Controls if minor ticks are visible"
        minorticksvisible = false
        "The alignment of minor ticks on the axis spine, see `tickalign`."
        minortickalign = 0.0f0
        "The tick size of minor ticks"
        minorticksize = 3.0f0
        "The tick width of minor ticks"
        minortickwidth = 1.0f0
        "The tick color of minor ticks"
        minortickcolor = :black
        "The tick locator for the minor ticks"
        minorticks = IntervalsBetween(5)
        "The width or height of the colorbar, depending on if it's vertical or horizontal, unless overridden by `width` / `height`"
        size = 12
        "The additional space between the colorbar content and its suggested boundingbox. Only used for overlay positioning."
        margin = (0.0f0, 0.0f0, 0.0f0, 0.0f0)
        "`limits` has been removed in favor of `colorrange` in Makie v0.25."
        @deprecate limits colorrange
    end
end

@Block Label begin
    @attributes begin
        "The displayed text string."
        text = "Text"
        "Controls if the text is visible."
        visible::Bool = true
        "The color of the text."
        color::RGBAf = @inherit(:textcolor, :black)
        "The font size of the text."
        fontsize::Float32 = @inherit(:fontsize, 16.0f0)
        "The font family of the text."
        font = :regular
        "The justification of the text (:left, :right, :center)."
        justification = :center
        "The lineheight multiplier for the text."
        lineheight::Float32 = 1.0
        "The vertical alignment of the text in its suggested boundingbox"
        valign = :center
        "The horizontal alignment of the text in its suggested boundingbox"
        halign = :center
        "The counterclockwise rotation of the text in radians."
        rotation::Float32 = 0.0f0
        "The extra space added to the sides of the text boundingbox."
        padding = (0.0f0, 0.0f0, 0.0f0, 0.0f0)
        "The height setting of the text."
        height = Auto()
        "The width setting of the text."
        width = Auto()
        "Controls if the parent layout can adjust to this element's width"
        tellwidth::Bool = true
        "Controls if the parent layout can adjust to this element's height"
        tellheight::Bool = true
        "The align mode of the text in its parent GridLayout."
        alignmode = Inside()
        "Enable word wrapping to the suggested width of the Label."
        word_wrap::Bool = false

        textsize = @inherit textsize 16
        "`textsize` has been renamed to `fontsize` in Makie v0.19. Please change all occurrences of `textsize` to `fontsize` or revert back to an earlier version."
        @deprecate textsize fontsize
    end
end

"""
    Spinner(figposition; message = "Working…", running = false)

Braille-frame busy indicator. Set `sp.running = true`/`false` to
start/stop the frame animation.
"""
@Block Spinner begin
    @attributes begin
        message = "Working…"
        running::Bool = false
        fontsize::Float32 = @inherit(:fontsize, 20.0f0)
        color::RGBAf = @inherit((:colors, :accent), :black)
        frames::Vector{String} = ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"]
        frame_interval::Float32 = 0.09f0
        halign = :center
        valign = :center
        tellwidth::Bool = false
        tellheight::Bool = false
        alignmode = Inside()
        visible::Bool = true
    end
end

@Block Box begin
    @attributes begin
        "Controls if the rectangle is visible."
        visible = true
        "The color of the rectangle."
        color = RGBf(0.9, 0.9, 0.9)
        "The vertical alignment of the rectangle in its suggested boundingbox"
        valign = :center
        "The horizontal alignment of the rectangle in its suggested boundingbox"
        halign = :center
        "The line width of the rectangle's border."
        strokewidth = 1.0f0
        "Controls if the border of the rectangle is visible."
        strokevisible = true
        "The color of the border."
        strokecolor = RGBf(0, 0, 0)
        "The linestyle of the rectangle border"
        linestyle = nothing
        "The radius of the rounded corner. One number is for all four corners, four numbers for going clockwise from top-right."
        cornerradius = 0.0
        "The width setting of the rectangle."
        width = nothing
        "The height setting of the rectangle."
        height = nothing
        "Controls if the parent layout can adjust to this element's width"
        tellwidth = true
        "Controls if the parent layout can adjust to this element's height"
        tellheight = true
        "The align mode of the rectangle in its parent GridLayout."
        alignmode = Inside()
        "Sets the z value of the Box"
        z = 0.0
    end
end

@Block Slider begin
    selected_index::Observable{Int}
    # Whether the user has hold of the button right now. The GESTURE, as opposed
    # to the value: a slider moved from code changes `value` and never this.
    dragging::Observable{Bool}
    @attributes begin
        "The horizontal alignment of the element in its suggested bounding box."
        halign = :center
        "The vertical alignment of the element in its suggested bounding box."
        valign = :center
        "The width setting of the element."
        width = Auto()
        "The height setting of the element."
        height = Auto()
        "The range of values that the slider can pick from."
        range = 0:0.01:10
        "Controls if the parent layout can adjust to this element's width"
        tellwidth::Bool = true
        "Controls if the parent layout can adjust to this element's height"
        tellheight::Bool = true
        "The start value of the slider or the value that is closest in the slider range."
        startvalue = automatic
        "The current value of the slider. Don't set this manually, use the function `set_close_to!`."
        value = 0
        "The width of the slider line"
        linewidth::Float32 = 10
        "The color of the slider when the mouse hovers over it."
        color_active_dimmed::RGBAf = @inherit((:colors, :accent_subtle))
        "The color of the slider when the mouse clicks and drags the slider."
        color_active::RGBAf = @inherit((:colors, :accent))
        "The color of the slider when it is not interacted with."
        color_inactive::RGBAf = @inherit((:colors, :surface))
        "Controls if the slider has a horizontal orientation or not."
        horizontal::Bool = true
        "The align mode of the slider in its parent GridLayout."
        alignmode = Inside()
        "If false, slider only updates value once dragging stops"
        update_while_dragging = true
        "Controls if the button snaps to valid positions or moves freely"
        snap::Bool = true
    end
end

@Block IntervalSlider begin
    selected_indices::Observable{Tuple{Int, Int}}
    displayed_sliderfractions::Observable{Tuple{Float64, Float64}}
    @attributes begin
        "The horizontal alignment of the slider in its suggested bounding box."
        halign = :center
        "The vertical alignment of the slider in its suggested bounding box."
        valign = :center
        "The width setting of the slider."
        width = Auto()
        "The height setting of the slider."
        height = Auto()
        "The range of values that the slider can pick from."
        range = 0:0.01:10
        "Controls if the parent layout can adjust to this element's width"
        tellwidth::Bool = true
        "Controls if the parent layout can adjust to this element's height"
        tellheight::Bool = true
        "The start values of the slider or the values that are closest in the slider range."
        startvalues = Makie.automatic
        "The current interval of the slider. Don't set this manually, use the function `set_close_to!`."
        interval = (0, 0)
        "The width of the slider line"
        linewidth::Float64 = 10.0
        "The color of the slider when the mouse hovers over it."
        color_active_dimmed::RGBAf = @inherit((:colors, :accent_subtle))
        "The color of the slider when the mouse clicks and drags the slider."
        color_active::RGBAf = @inherit((:colors, :accent))
        "The color of the slider when it is not interacted with."
        color_inactive::RGBAf = @inherit((:colors, :surface))
        "Controls if the slider has a horizontal orientation or not."
        horizontal::Bool = true
        "The align mode of the slider in its parent GridLayout."
        alignmode = Inside()
        "Controls if the buttons snap to valid positions or move freely"
        snap::Bool = true
    end
end

"""
A grid of one or more labeled `Slider`s or `IntervalSlider`s.

By default (`horizontal = true`), each slider is laid out in a row with a name
label on the left and a value label on the right. With `horizontal = false`,
each slider becomes a column with the name label on top, a vertical slider,
and the value label below. Child sliders always match the grid orientation;
a per-slider `horizontal` kwarg is ignored.

Each `NamedTuple` you pass specifies one slider. You always have to pass `range`
and optionally `label` and a `format` for the value label. By default, a `Slider` is
created. Pass `type = IntervalSlider` to create an `IntervalSlider` instead. Beyond that,
you can set any keyword that the chosen slider type takes (except `horizontal`), such as
`startvalue` for `Slider` or `startvalues` for `IntervalSlider`.

The `format` keyword can be a `String` with Format.jl style, such as "{:.2f}Hz", or
a function.

Orientation is fixed at construction time.

## Constructors

```julia
SliderGrid(fig_or_scene, nts::NamedTuple...; kwargs...)
```

## Examples

```julia
sg = SliderGrid(fig[1, 1],
    (label = "Amplitude", range = 0:0.1:10, startvalue = 5.0),
    (label = "Band", type = IntervalSlider, range = 0:0.1:10, startvalues = (2.0, 8.0)),
    (label = "Frequency", range = 0:0.5:50, format = "{:.1f}Hz", startvalue = 10.0),
)

# vertical: one column per slider
sg_v = SliderGrid(fig[1, 2],
    (label = "X", range = 0:0.1:10, startvalue = 3),
    (label = "Y", range = 0:0.1:10, startvalue = 6);
    horizontal = false, height = 250)
```

Working with slider values:

```julia
on(sg.sliders[1].value) do val
    # do something with `val`
end

on(sg.sliders[2].interval) do interval
    # do something with `interval`
end
```
"""
@Block SliderGrid begin
    @forwarded_layout
    sliders::Vector{Union{Slider, IntervalSlider}}
    valuelabels::Vector{Label}
    labels::Vector{Label}
    @attributes begin
        "The horizontal alignment of the block in its suggested bounding box."
        halign = :center
        "The vertical alignment of the block in its suggested bounding box."
        valign = :center
        "The width setting of the block."
        width = Auto()
        "The height setting of the block."
        height = Auto()
        "Controls if the parent layout can adjust to this block's width"
        tellwidth::Bool = true
        "Controls if the parent layout can adjust to this block's height"
        tellheight::Bool = true
        "The align mode of the block in its parent GridLayout."
        alignmode = Inside()
        "Controls if the slider grid has a horizontal orientation or not. If `false`, each slider is a vertical column with label, slider, and value stacked."
        horizontal::Bool = true
        "For `horizontal = true`, the width of the value label column. For `horizontal = false`, the height of the value label row. If `automatic`, the size is determined by sampling a few values from the slider ranges and picking the largest label size found."
        value_column_width = automatic
    end
end

@Block Button begin
    @attributes begin
        "The horizontal alignment of the button in its suggested boundingbox"
        halign = :center
        "The vertical alignment of the button in its suggested boundingbox"
        valign = :center
        "The extra space added to the sides of the button label's boundingbox."
        padding = (8.0f0, 8.0f0, 8.0f0, 8.0f0)
        "The font size of the button label."
        fontsize = @inherit(:fontsize, 16.0f0)
        "The text of the button label."
        label = "Button"
        "The font family of the button label."
        font = :regular
        "The width setting of the button."
        width = Auto()
        "The height setting of the button."
        height = Auto()
        "Controls if the parent layout can adjust to this element's width"
        tellwidth = true
        "Controls if the parent layout can adjust to this element's height"
        tellheight = true
        "The radius of the rounded corners of the button."
        cornerradius = 4
        "The number of poly segments used for each rounded corner."
        cornersegments = 10
        "The line width of the button border."
        strokewidth = 2.0f0
        "The color of the button border."
        strokecolor = :transparent
        "The color of the button."
        buttoncolor = @inherit((:colors, :surface))
        "The color of the label."
        labelcolor = @inherit(:textcolor, :black)
        "The color of the label when the mouse hovers over the button."
        labelcolor_hover = @inherit((:colors, :text))
        "The color of the label when the mouse clicks the button."
        labelcolor_active = @inherit((:colors, :text_on_accent))
        "The color of the button when the mouse clicks the button."
        buttoncolor_active = @inherit((:colors, :accent))
        "The color of the button when the mouse hovers over the button."
        buttoncolor_hover = @inherit((:colors, :accent_subtle))
        "The number of clicks that have been registered by the button."
        clicks = 0
        "The align mode of the button in its parent GridLayout."
        alignmode = Inside()

        textsize = @inherit textsize 16
        "`textsize` has been renamed to `fontsize` in Makie v0.19. Please change all occurrences of `textsize` to `fontsize` or revert back to an earlier version."
        @deprecate textsize fontsize
    end
end

const CHECKMARK_BEZIER = scale(
    BezierPath(
        "M 81.449219,-0.08203125A 7.5,7.5 0 0 0 76.628906,3.0332031L 38.113281,58.792969 18.806641,34.650391A 7.5,7.5 0 0 0 8.265625,33.478516 7.5,7.5 0 0 0 7.0917969,44.019531L 32.697266,76.037109A 7.50075,7.50075 0 0 0 44.724609,75.615234L 88.970703,11.558594A 7.5,7.5 0 0 0 87.0625,1.125 7.5,7.5 0 0 0 81.449219,-0.08203125Z",
        fit = true,
        flipy = true,
    ), 0.85
)

@Block Checkbox begin
    @attributes begin
        "The horizontal alignment of the checkbox in its suggested boundingbox"
        halign = :center
        "The vertical alignment of the checkbox in its suggested boundingbox"
        valign = :center
        "The width setting of the checkbox."
        width = Auto()
        "The height setting of the checkbox."
        height = Auto()
        "Controls if the parent layout can adjust to this element's width"
        tellwidth = true
        "Controls if the parent layout can adjust to this element's height"
        tellheight = true
        "The size (width/height) of the checkbox"
        size = 11
        "The size of the checkmark, relative to the size."
        checkmarksize = 0.85
        "The checkmark marker symbol. Anything that `scatter` can use."
        checkmark = CHECKMARK_BEZIER
        "Roundness of the checkbox poly, 0 is square, 1 is circular."
        roundness = 0.15
        "The strokewidth of the checkbox poly."
        checkboxstrokewidth = 1.5
        "The color of the checkbox background when checked."
        checkboxcolor_checked = @inherit((:colors, :accent))
        "The color of the checkbox background when unchecked."
        checkboxcolor_unchecked = @inherit(:backgroundcolor, :white)
        "The strokecolor of the checkbox background when checked."
        checkboxstrokecolor_checked = @inherit((:colors, :accent))
        "The strokecolor of the checkbox background when unchecked."
        checkboxstrokecolor_unchecked = @inherit((:colors, :accent))
        "The color of the checkmark when unchecked."
        checkmarkcolor_unchecked = :transparent
        "The color of the checkmark when the mouse clicks the checkbox."
        checkmarkcolor_checked = @inherit((:colors, :text_on_accent))
        "The align mode of the checkbox in its parent GridLayout."
        alignmode = Inside()
        "If the checkbox is currently checked. This value should not be modified directly."
        checked = false
        "A function that is called when the user clicks to check or uncheck. The function is passed the current status as a `Bool` and needs to return a `Bool` that decides the checked status after the click. Intended for implementation of radio buttons."
        onchange = !
    end
end

"""
A switch with two states.

## Constructors

```julia
Toggle(fig_or_scene; kwargs...)
```

## Examples

```julia
t_horizontal = Toggle(fig[1, 1])
t_vertical = Toggle(fig[2, 1], orientation = :vertical)
t_diagonal = Toggle(fig[3, 1], orientation = pi/4)
on(t_vertical.active) do switch_is_on
    switch_is_on ? println("good morning!") : println("good night")
end
```

"""
@Block Toggle begin
    @attributes begin
        "The horizontal alignment of the toggle in its suggested bounding box."
        halign = :center
        "The vertical alignment of the toggle in its suggested bounding box."
        valign = :center
        "The width of the bounding box.  Use `length` and `markersize` to set the dimensions of the toggle."
        width = Auto()
        "The height of the bounding box.  Use `length` and `markersize` to set the dimensions of the toggle."
        height = Auto()
        "Controls if the parent layout can adjust to this element's width"
        tellwidth = true
        "Controls if the parent layout can adjust to this element's height"
        tellheight = true
        "The number of poly segments in each rounded corner."
        cornersegments = 15
        # strokewidth = 2f0
        # strokecolor = :transparent
        "The color of the border when the toggle is inactive."
        framecolor_inactive = @inherit((:colors, :surface))
        "The color of the border when the toggle is hovered."
        framecolor_active = @inherit((:colors, :accent_subtle))
        # buttoncolor = RGBf(0.2, 0.2, 0.2)
        "The color of the toggle button."
        buttoncolor = @inherit((:colors, :accent))
        "Indicates if the toggle is active or not."
        active = false
        "The duration of the toggle animation."
        toggleduration = 0.15
        "The border width as a fraction of the toggle height "
        rimfraction = 0.33
        "The align mode of the toggle in its parent GridLayout."
        alignmode = Inside()
        "The orientation of the toggle.  Can be :horizontal, :vertical, or -pi to pi.  0 is horizontal with \"on\" being to the right."
        orientation = :horizontal
        "The length of the toggle."
        length = 32
        "The size of the button."
        markersize = 18
    end
end

"""
A drop-down menu with multiple selectable options. You can pass options
with the keyword argument `options`.

Options are given as an iterable of elements.
For each element, the option label in the menu is determined with `optionlabel(element)`
and the option value with `optionvalue(element)`. These functions can be
overloaded for custom types. The default is that tuples of two elements are expected to be label and value,
where `string(label)` is used as the label, while for all other objects, label = `string(object)` and value = object.

When an item is selected in the menu, the menu's `selection` attribute is set to
`optionvalue(selected_element)`. When nothing is selected, that value is `nothing`.

You can set the initial selection by passing one of the labels with the `default` keyword.

## Constructors

```julia
Menu(fig_or_scene; default = nothing, kwargs...)
```

## Examples

Menu with string entries, second preselected:

```julia
menu1 = Menu(fig[1, 1], options = ["first", "second", "third"], default = "second")
```

Menu with two-element entries, label and function:

```julia
funcs = [sin, cos, tan]
labels = ["Sine", "Cosine", "Tangens"]

menu2 = Menu(fig[1, 1], options = zip(labels, funcs))
```

Executing a function when a selection is made:

```julia
on(menu2.selection) do selected_function
    # do something with the selected function
end
```

By default the menu is searchable: while it is open, its selection box acts as a
text box and typing filters the visible options. The filter predicate is the
`filter` attribute and defaults to a case-insensitive substring match on the
option label. Set `searchable = false` for a plain dropdown; the attribute is
only honored at construction time. `i_selected` and `selection` always reference
the original options, not the visible subset.

```julia
menu3 = Menu(fig[1, 1], options = ["Apple", "Apricot", "Banana", "Cherry"],
             search_placeholder = "filter fruit...")
# custom filter: prefix match instead of substring
menu4 = Menu(fig[1, 1], options = ["sin", "sinh", "cos", "cosh"],
             filter = (q, label) -> startswith(label, q))
```
"""
@Block Menu begin
    @attributes begin
        "The height setting of the menu."
        height = Auto()
        "The width setting of the menu."
        width = nothing
        "Controls if the parent layout can adjust to this element's width"
        tellwidth = true
        "Controls if the parent layout can adjust to this element's height"
        tellheight = true
        "The horizontal alignment of the menu in its suggested bounding box."
        halign = :center
        "The vertical alignment of the menu in its suggested bounding box."
        valign = :center
        "The alignment of the menu in its suggested bounding box."
        alignmode = Inside()
        "Index of selected item. Should not be set by the user."
        i_selected = 0
        "Selected item value. This is the output observable that you should listen to to react to menu interaction. Should not be set by the user."
        selection = nothing
        "Is the menu showing the available options"
        is_open = false
        "Cell color when hovered"
        cell_color_hover::RGBAf = @inherit((:colors, :accent_subtle))
        "Cell color when active"
        cell_color_active::RGBAf = @inherit((:colors, :accent))
        "Cell color when inactive even"
        cell_color_inactive_even::RGBAf = @inherit((:colors, :surface_subtle))
        "Cell color when inactive odd"
        cell_color_inactive_odd::RGBAf = @inherit((:colors, :surface_subtle))
        "Selection cell color when inactive"
        selection_cell_color_inactive::RGBAf = @inherit((:colors, :surface))
        "Color of the dropdown arrow"
        dropdown_arrow_color = @inherit((:colors, :text_muted))
        "Size of the dropdown arrow"
        dropdown_arrow_size = 10
        "The list of options selectable in the menu. This can be any iterable of a mixture of strings and containers with one string and one other value. If an entry is just a string, that string is both label and selection. If an entry is a container with one string and one other value, the string is the label and the other value is the selection."
        options = ["no options"]
        "Font size of the cell texts"
        fontsize = @inherit(:fontsize, 16.0f0)
        "Padding of entry texts"
        textpadding = (8, 10, 8, 8)
        "Color of entry texts"
        textcolor::RGBAf = @inherit(:textcolor, :black)
        "Color of entry text in the currently selected row of the open dropdown."
        textcolor_active::RGBAf = @inherit((:colors, :text_on_accent))
        "Color of the text of the entry that is hovered"
        textcolor_hover::RGBAf = @inherit(:textcolor, :black)
        "The opening direction of the menu (:up or :down)"
        direction = automatic
        "The default message prompting a selection when i == 0"
        prompt = "Select..."
        "Speed of scrolling in large Menu lists."
        scroll_speed = 15.0
        "If `true`, typing while the dropdown is open filters the options by `filter(query, label)` (API as in MakieOrg/Makie.jl#5642). Honored only at construction time."
        searchable = true
        "Placeholder shown in place of the prompt while the searchable dropdown is open and the query is empty."
        search_placeholder = "Search…"
        "Predicate `(query::String, label::String) -> Bool` deciding whether an option matches the search. Used only when `searchable = true`."
        filter = (q, s) -> occursin(lowercase(q), lowercase(s))

        textsize = @inherit textsize 16
        "`textsize` has been renamed to `fontsize` in Makie v0.19. Please change all occurrences of `textsize` to `fontsize` or revert back to an earlier version."
        @deprecate textsize fontsize
    end
end


"""
    Subfigure(fig_or_scene; kwargs...)

A clipped, scrollable region with its own `Scene` paired with a
`GridLayout` — the same shape as a `Figure`, scoped to a sub-region. Place
blocks via `Axis(subfig[1, 1])` etc., or plot directly into
`content_scene(subfig)` (in viewport-local pixel coords).

The `visible::Observable{Bool}` attribute controls whether the subfigure is
shown. When hidden it renders nothing and, because the scene-stacking event
router (`receives_events`) treats hidden subtrees as inert, receives no
mouse or keyboard input either.

Content larger than the subfigure scrolls vertically and horizontally;
scrollbars appear only when there is overflow. Content size is derived
from the inner `GridLayout`'s determinable size, so setting fixed row /
column sizes makes the subfigure overflow and scroll.

`Tabs` is built on `Subfigure` — one per tab, with
`visible = (tabs.active == i)`. Use `Subfigure` directly for scrollable
scientific-figure panels, sidebars, dialog regions, etc.
"""
@Block Subfigure begin
    scene::Scene
    scroll::Observable{Vec2f}
    contentsize::Observable{Vec2f}
    # Which listeners each of a content block's observables carried when it was
    # built, so `replace_content!` can reuse the block and still drop what the
    # previous closure hung on it. Without the record, every rebuild registers
    # another copy of every callback.
    buildlisteners::IdDict{Any, Dict{Symbol, Vector{Any}}}
    buildkeys::IdDict{Any, Any}
    @attributes begin
        "Whether the subfigure is shown. When `false` it renders nothing and receives no input."
        visible = true
        "Padding (in pixels) around the content, as a number or a (left, right, bottom, top) tuple."
        contentpadding = 10
        "Background color of the content area."
        backgroundcolor = :transparent
        "Whether wheel/trackpad scroll inside the subfigure scrolls its content."
        scrollable = true
        "Speed of wheel/trackpad scrolling."
        scroll_speed = 15.0
        "Thickness in pixels of the scrollbar thumbs shown when content overflows."
        scrollbar_size = 6
        "Background color of the scrollbar track (default transparent — only the thumb is drawn)."
        scrollbar_color = RGBAf(0, 0, 0, 0)
        "Color of the scrollbar thumb (the draggable handle)."
        scrollbar_thumb_color = RGBAf(0, 0, 0, 0.3)
        "Color of the scrollbar thumb when hovered or dragged."
        scrollbar_thumb_color_active = RGBAf(0, 0, 0, 0.5)
        # halign / valign / alignmode match the block layout mixin defaults and
        # are added automatically; only the ones that differ are set here.
        "The height setting of the subfigure."
        height = nothing
        "The width setting of the subfigure."
        width = nothing
        "Controls if the parent layout can adjust to this element's width."
        tellwidth = false
        "Controls if the parent layout can adjust to this element's height."
        tellheight = false
    end
end


"""
Resolved metrics of a tab label's font, in EM units (multiply by fontsize for
pixels). Used to size and baseline-align the close `×`.
"""
struct TabFontMetrics
    ascent::Float32
    descent::Float32
    x_height::Float32
end

"""
Per-tab state for [`Tabs`](@ref): the tab's [`Subfigure`](@ref), its label and
closability, and the observables backing its header rendering. One `TabData`
exists per live tab, so closing a tab in the middle is a single `deleteat!` with
nothing to keep in sync. Mutate via [`add_tab!`](@ref), [`remove_tab!`](@ref),
[`set_tab!`](@ref) rather than directly.
"""
struct TabData
    subfigure::Subfigure
    label::Observable{Any}
    closable::Observable{Bool}
    visible::Observable{Bool}
    rect::Observable{Rect2f}
    bgcolor::Observable{RGBAf}
    labelpos::Observable{Point2f}
    labelcolor::Observable{RGBAf}
    labelboundingboxes::Observable
    close_segments::Observable{Vector{Point2f}}
    close_color::Observable{RGBAf}
    close_rect::Observable{Rect2f}
    close_visible::Observable{Bool}
    plots::Tuple{Any, Any, Any}  # (poly, label, close) for deletion
end

"""
    Tabs(fig_or_scene, labels = ["Tab 1", "Tab 2"]; closable = true, kwargs...)

A tabbed container. Each tab is backed by a [`Subfigure`](@ref): place blocks
with `tabs[i][row, col] = Axis(...)` or plot directly into
`content_scene(tabs, i)`. Only the active tab is visible, and because hidden
scenes are inert to the event router, only the active tab receives mouse /
keyboard events. Content larger than the visible area scrolls vertically and
horizontally.

`labels` (a positional argument) and the `closable` keyword seed the initial
tabs; they are not reactive attributes. Change the set of tabs afterwards with
the setter functions [`add_tab!`](@ref), [`remove_tab!`](@ref) and
[`set_tab!`](@ref). `closable` may be a single `Bool` (applied to every initial
tab) or a `Vector{Bool}` (one entry per tab; tabs beyond its length are not
closable). The active tab is the scalar `active` attribute.
"""
@Block Tabs begin
    tabs::Vector{TabData}
    content_area::Observable{Rect2i}
    headerheight::Observable{Float64}
    separator_path::Observable{Vector{Point2f}}
    hovered::Observable{Int}
    close_hovered::Observable{Int}
    font_metrics::Observable{TabFontMetrics}
    font_metrics_captured::Bool
    @attributes begin
        "Index of the active (visible) tab, or `0` when there are no tabs."
        active = 1
        "Height of the tab header strip in pixels, or `automatic` to derive it from the label size."
        tabheight = automatic
        "Font size of the tab labels."
        fontsize = @inherit(:fontsize, 16.0f0)
        "Font of the tab labels."
        font = :regular
        "Padding (left, right, bottom, top) around each tab label in pixels."
        tabpadding = (12, 12, 8, 8)
        "Corner radius of the tab header backgrounds."
        cornerradius = 0
        "Number of vertices used to render rounded tab corners."
        cornersegments = 10
        "Background color of the active tab header."
        tabcolor_active = @inherit((:colors, :background))
        "Background color of inactive tab headers."
        tabcolor_inactive = @inherit((:colors, :surface_subtle))
        "Background color of a hovered, inactive tab header (brief feedback while pointing/clicking)."
        tabcolor_hover = @inherit((:colors, :surface))
        "Color of the active tab label."
        labelcolor_active = @inherit((:colors, :text))
        "Color of inactive tab labels."
        labelcolor_inactive = @inherit((:colors, :text_muted))
        "Color of the close (×) icon when idle."
        closecolor = @inherit((:colors, :text_muted))
        "Color of the close (×) icon when hovered."
        closecolor_hover = @inherit((:colors, :text))
        "Gap in pixels between adjacent tab headers."
        tabgap = 0
        "Color of the thin separator line drawn under the header strip (broken under the active tab)."
        separator_color = @inherit((:colors, :border))
        "Thickness in pixels of the header bottom separator."
        separator_thickness = 1
        "Padding (in pixels) forwarded to each tab's content area."
        contentpadding = 10
        "The height setting of the tabs block."
        height = nothing
        "The width setting of the tabs block."
        width = nothing
        "Controls if the parent layout can adjust to this element's width."
        tellwidth = false
        "Controls if the parent layout can adjust to this element's height."
        tellheight = false
        "The horizontal alignment of the block in its suggested bounding box."
        halign = :center
        "The vertical alignment of the block in its suggested bounding box."
        valign = :center
        "The alignment of the block in its suggested bounding box."
        alignmode = Inside()
    end
end


"""
    Table(fig_or_scene; kwargs...)

A table widget for displaying tabular data with interactive features like row selection,
column sorting, and scrolling.

## Example

```julia
fig = Figure()
data = (name = ["Alice", "Bob", "Charlie"], age = [25, 30, 35], city = ["NYC", "LA", "Chicago"])
t = Table(fig[1,1]; data = data)

# Listen to selection changes
on(t.selection) do sel
    println("Selected: ", sel)
end
```

## Attributes
"""
@Block Table begin
    @attributes begin
        # Only `width` differs from the block layout mixin defaults; the rest
        # (height, tellwidth, tellheight, halign, valign, alignmode) are added
        # automatically with the same values.
        "The width setting of the table."
        width = nothing

        "The tabular data to display. Can be a NamedTuple or Dict{Symbol, Any} where each value is a column vector."
        data = (a = [1, 2, 3], b = ["x", "y", "z"])
        "Custom column names to display. If `automatic`, uses the data's keys."
        column_names = automatic
        "Column widths. Can be `:auto` (equal widths), `:fit` (auto-fit to content), a number (all same width), or a vector of widths."
        column_widths = :auto
        "Row heights. Can be `automatic` (uniform using row_height), a number, or a vector of heights per row."
        row_heights = automatic

        "Index of the currently selected row. 0 means no selection."
        i_selected = 0
        "The data of the currently selected row as a NamedTuple. This is the output observable to listen to."
        selection = nothing
        "Selected cell as (row, col) tuple. (0, 0) means no cell selection."
        i_selected_cell = (0, 0)
        "The data of the currently selected cell. This is the output observable for cell-level selection."
        cell_selection = nothing

        "Index of the column to sort by. 0 means no sorting."
        sort_column = 0
        "Sort direction, either `:ascending` or `:descending`."
        sort_direction = :ascending
        "Whether clicking column headers enables sorting."
        sortable = true

        "Maximum number of visible rows. If `nothing`, shows all rows."
        max_visible_rows = nothing
        "Current scroll offset (row index to start displaying from)."
        scroll_offset = 0
        "Scroll speed multiplier for mouse wheel scrolling."
        scroll_speed = 3.0

        "Background color of the header row."
        header_color = RGBf(0.2, 0.2, 0.2)
        "Text color of the header row."
        header_textcolor = :white
        "Font size of the header text."
        header_fontsize = 14.0f0
        "Height of the header row in pixels."
        header_height = 30.0
        "Whether to show sort direction indicator (↑/↓) in the header."
        show_sort_indicator = true

        "Per-cell background colors as a Matrix. If `automatic`, uses even/odd coloring."
        cell_color = automatic
        "Background color of even-numbered data rows (when cell_color is automatic)."
        cell_color_even = RGBf(0.98, 0.98, 0.98)
        "Background color of odd-numbered data rows (when cell_color is automatic)."
        cell_color_odd = RGBf(0.94, 0.94, 0.94)
        "Background color of the hovered row."
        cell_color_hover = @inherit((:colors, :accent_subtle))
        "Background color of the selected row."
        cell_color_selected = @inherit((:colors, :accent))
        "Text color of data cells."
        cell_textcolor = :black
        "Font size of data cell text."
        cell_fontsize = 12.0f0
        "Height of each data row in pixels."
        row_height = 25.0
        "Padding inside cells as (left, right, bottom, top)."
        cell_padding = (8, 8, 4, 4)

        "Whether to show grid lines."
        show_grid = true
        "Color of grid lines."
        grid_color = RGBf(0.8, 0.8, 0.8)
        "Width of grid lines."
        grid_linewidth = 1.0
        "Whether to show vertical grid lines."
        show_vertical_lines = true
        "Whether to show horizontal grid lines."
        show_horizontal_lines = true

        "Callback function `(table, row_index, row_data) -> nothing` called on row click."
        on_row_click = nothing
        "Callback function `(table, row_index, row_data) -> nothing` called on row double-click."
        on_row_doubleclick = nothing
        "Callback function `(table, column_index, direction) -> nothing` called when sort changes."
        on_sort_change = nothing
        "Callback function `(table, row, col, cell_data) -> nothing` called on cell click."
        on_cell_click = nothing
        "Callback function `(table, row, col, cell_data) -> nothing` called on cell right-click."
        on_cell_rightclick = nothing
    end
end


abstract type LegendElement end

struct LineElement <: LegendElement
    attributes::Attributes
end

struct MarkerElement <: LegendElement
    attributes::Attributes
end

struct PolyElement <: LegendElement
    attributes::Attributes
end

struct ImageElement <: LegendElement
    attributes::Attributes
end

struct MeshElement <: LegendElement
    attributes::Attributes
end

struct MeshScatterElement <: LegendElement
    attributes::Attributes
end

struct SurfaceElement <: LegendElement
    attributes::Attributes
end

struct LegendEntry
    plots::Vector{AbstractPlot}
    elements::Vector{LegendElement}
    attributes::Attributes

    function LegendEntry(plots::Vector, elements::Vector, attr::Attributes)
        return new(plots, elements, attr)
    end
end

const EntryGroup = Tuple{Any, Vector{LegendEntry}}

@Block Legend begin
    scene::Scene
    entrygroups::Observable{Vector{EntryGroup}}
    _tellheight::Observable{Bool}
    _tellwidth::Observable{Bool}
    grid::GridLayout
    @attributes begin
        "The horizontal alignment of the legend in its suggested bounding box."
        halign = :center
        "The vertical alignment of the legend in its suggested bounding box."
        valign = :center
        "The width setting of the legend."
        width = Auto()
        "The height setting of the legend."
        height = Auto()
        "Controls if the parent layout can adjust to this element's width"
        tellwidth = automatic
        "Controls if the parent layout can adjust to this element's height"
        tellheight = automatic
        "The font family of the legend group titles."
        titlefont = :bold
        "The font size of the legend group titles."
        titlesize = @inherit(:fontsize, 16.0f0)
        "The horizontal alignment of the legend group titles."
        titlehalign = :center
        "The vertical alignment of the legend group titles."
        titlevalign = :center
        "Controls if the legend titles are visible."
        titlevisible = true
        "The color of the legend titles"
        titlecolor = @inherit(:textcolor, :black)
        "The group title positions relative to their groups. Can be `:top` or `:left`."
        titleposition = :top
        "The font size of the entry labels."
        labelsize = @inherit(:fontsize, 16.0f0)
        "The font family of the entry labels."
        labelfont = :regular
        "The color of the entry labels."
        labelcolor = @inherit(:textcolor, :black)
        "The horizontal alignment of the entry labels."
        labelhalign = :left
        "The justification of the label text. Default is `automatic`, which will set the justification to labelhalign."
        labeljustification = automatic
        "The vertical alignment of the entry labels."
        labelvalign = :center
        "The additional space between the legend content and the border."
        padding = (6.0f0, 6.0f0, 6.0f0, 6.0f0)
        "The additional space between the legend and its suggested boundingbox."
        margin = (0.0f0, 0.0f0, 0.0f0, 0.0f0)
        "The background color of the legend."
        backgroundcolor = :white
        "The color of the legend border."
        framecolor = :black
        "The line width of the legend border."
        framewidth = 1.0f0
        "Controls if the legend border is visible."
        framevisible = true
        "The size of the rectangles containing the legend markers. It can help to increase the width if line patterns are not clearly visible with the default size."
        patchsize = (20.0f0, 20.0f0)
        "The color of the border of the patches containing the legend markers."
        patchstrokecolor = :transparent
        "The line width of the border of the patches containing the legend markers."
        patchstrokewidth = 1.0f0
        "The color of the patches containing the legend markers."
        patchcolor = :transparent
        "The default entry label."
        label = "undefined"
        "The number of banks in which the legend entries are grouped. Columns if the legend is vertically oriented, otherwise rows."
        nbanks = 1
        "The gap between the label of one legend entry and the patch of the next."
        colgap = 16
        "The gap between the entry rows."
        rowgap = 3
        "The gap between the patch and the label of each legend entry."
        patchlabelgap = 5

        "The default points used for LineElements in normalized coordinates relative to each label patch."
        linepoints = [Point2f(0, 0.5), Point2f(1, 0.5)]
        "The default line width used for LineElements."
        linewidth = theme(scene, :linewidth)
        "The default line color used for LineElements"
        linecolor = theme(scene, :linecolor)
        "The default colormap for LineElements"
        linecolormap = theme(scene, :colormap)
        "The default colorrange for LineElements"
        linecolorrange = automatic
        "The default line style used for LineElements"
        linestyle = :solid
        "The default line cap used for LineElements"
        linecap = theme(scene, :linecap)
        "The default join style used for LineElements"
        joinstyle = theme(scene, :joinstyle)

        "The default marker color for MarkerElements"
        markercolor = theme(scene, :markercolor)
        "The default marker colormap for MarkerElements"
        markercolormap = theme(scene, :colormap)
        "The default marker colorrange for MarkerElements"
        markercolorrange = automatic
        "The default marker for MarkerElements"
        marker = theme(scene, :marker)
        "The default marker points used for MarkerElements in normalized coordinates relative to each label patch."
        markerpoints = [Point2f(0.5, 0.5)]
        "The default marker size used for MarkerElements."
        markersize = theme(scene, :markersize)
        "The default marker stroke width used for MarkerElements."
        markerstrokewidth = theme(scene, :markerstrokewidth)
        "The default marker stroke color used for MarkerElements."
        markerstrokecolor = theme(scene, :markerstrokecolor)

        "The default poly points used for PolyElements in normalized coordinates relative to each label patch."
        polypoints = [Point2f(0, 0), Point2f(1, 0), Point2f(1, 1), Point2f(0, 1)]
        "The default poly stroke width used for PolyElements."
        polystrokewidth = theme(scene, :patchstrokewidth)
        "The default poly color used for PolyElements."
        polycolor = theme(scene, :patchcolor)
        "The default poly stroke color used for PolyElements."
        polystrokecolor = theme(scene, :patchstrokecolor)
        "The default colormap for PolyElements"
        polycolormap = theme(scene, :colormap)
        "The default colorrange for PolyElements"
        polycolorrange = automatic

        """
        The default mesh used for MeshElements.
        For 3D elements the camera is positioned at (1, 1, 1), looking towards (0, 0, 0) with z being up.
        """
        mesh = Rect3f(Point3f(-0.7), Vec3f(1.4))
        "The default mesh color used for MeshElements."
        meshcolor = wong_colors()[1]
        "The default colormap for MeshElements"
        meshcolormap = theme(scene, :colormap)
        "The default colorrange for MeshElements."
        meshcolorrange = automatic

        """
        The default (x, y, z) data used for surface-based MeshElements.
        For 3D elements the camera is positioned at (1, 1, 1), looking towards (0, 0, 0) with z being up.
        """
        surfacedata = (-0.7 .. 0.7, -0.7 .. 0.7, [-0.007 * x^3 * (1 - 0.05 * y^2) for x in -5:5, y in -5:5])
        """
        The default values/colors used for surface-based MeshElements. These need to match the size of zs.
        If not set the z values will be used.
        """
        surfacevalues = automatic
        "The default colormap for surface-based MeshElements"
        surfacecolormap = theme(scene, :colormap)
        "The default colorrange for surface-based MeshElements. If not set this will be derived from surfacevalues."
        surfacecolorrange = automatic

        "The default (x, y) limits used for ImageElements in normalized coordinates relative to each label patch."
        imagelimits = (0 .. 1, 0 .. 1)
        "The default values (or colors) used for ImageElements."
        imagevalues = [0 0.3; 0.6 1]
        "The default colorrange for ImageElements. If not set this will be derived from imagevalues."
        imagecolorrange = automatic

        "The default (x, y) limits (or vectors) used for HeatmapElements in normalized coordinates relative to each label patch."
        heatmaplimits = (0 .. 1, 0 .. 1)
        "The default values used for HeatmapElements."
        heatmapvalues = [0 0.3; 0.6 1]
        "The default colorrange for HeatmapElements. If not set this will be derived from heatmapvalues."
        heatmapcolorrange = automatic

        "The default marker color for MeshScatterElements"
        meshscattercolor = theme(scene, :markercolor)
        "The default marker colormap for MeshScatterElements"
        meshscattercolormap = theme(scene, :colormap)
        "The default marker colorrange for MeshScatterElements"
        meshscattercolorrange = automatic
        "The default marker for MeshScatterElements"
        meshscattermarker = Sphere(Point3f(0), 1.0f0)
        """
        The default marker points used for MeshScatterElements.
        For 3D elements the camera is positioned at (1, 1, 1), looking towards (0, 0, 0) with z being up.
        """
        meshscatterpoints = [Point3f(0)]
        "The default marker size used for MeshScatterElements."
        meshscattersize = 0.8
        "The default marker rotation used for MeshScatterElements."
        meshscatterrotation = Quaternionf(0, 0, 0, 1)

        "The default alpha for legend elements"
        alpha = 1
        "The orientation of the legend (:horizontal or :vertical)."
        orientation = :vertical
        "The gap between each group title and its group."
        titlegap = 8
        "The gap between each group and the next."
        groupgap = 16
        "The horizontal alignment of entry groups in their parent GridLayout."
        gridshalign = :center
        "The vertical alignment of entry groups in their parent GridLayout."
        gridsvalign = :center
        "The align mode of the legend in its parent GridLayout."
        alignmode = Inside()

        "The background color of the legend. DEPRECATED - use `backgroundcolor` instead."
        @deprecate bgcolor backgroundcolor
    end
end

@Block LScene <: AbstractAxis begin
    scene::Scene
    @attributes begin
        """
        Global state for the x dimension conversion.
        """
        dim1_conversion = nothing
        """
        Global state for the y dimension conversion.
        """
        dim2_conversion = nothing
        """
        Global state for the z dimension conversion.
        """
        dim3_conversion = nothing

        "The height setting of the scene."
        height = nothing
        "The width setting of the scene."
        width = nothing
        "Controls if the parent layout can adjust to this element's width"
        tellwidth = true
        "Controls if the parent layout can adjust to this element's height"
        tellheight = true
        "The horizontal alignment of the scene in its suggested bounding box."
        halign = :center
        "The vertical alignment of the scene in its suggested bounding box."
        valign = :center
        "The alignment of the scene in its suggested bounding box."
        alignmode = Inside()
        "Controls the visibility of the 3D axis plot object."
        show_axis::Bool = true
    end
end

@Block Textbox begin
    # `editor` exposes the embedded `EditableText` recipe so tests / advanced
    # consumers can drive cursor and selection state directly. Internal.
    editor::Any
    @attributes begin
        "The height setting of the textbox."
        height = Auto()
        "The width setting of the textbox."
        width = Auto()
        "Controls if the parent layout can adjust to this element's width."
        tellwidth = true
        "Controls if the parent layout can adjust to this element's height."
        tellheight = true
        "The horizontal alignment of the textbox in its suggested bounding box."
        halign = :center
        "The vertical alignment of the textbox in its suggested bounding box."
        valign = :center
        "The alignment of the textbox in its suggested bounding box."
        alignmode = Inside()
        "A placeholder text that is displayed when the saved string is nothing."
        placeholder = "Click to edit..."
        "The currently stored string."
        stored_string = nothing
        "Controls if the displayed text is reset to the stored text when defocusing the textbox without submitting."
        reset_on_defocus = false
        "Controls if the textbox is defocused when a string is submitted."
        defocus_on_submit = true
        "Whether Enter starts a new line, in which case Ctrl+Enter (Cmd+Enter on macOS) submits."
        multiline = false
        "Text size."
        fontsize = @inherit(:fontsize, 16.0f0)
        "Text color."
        textcolor = @inherit(:textcolor, :black)
        "Text color for the placeholder."
        textcolor_placeholder = @inherit((:colors, :text_muted))
        "Font family."
        font = :regular
        "Color of the box."
        boxcolor = :transparent
        "Color of the box when focused."
        boxcolor_focused = :transparent
        "Color of the box when focused."
        boxcolor_focused_invalid = RGBAf(1, 0, 0, 0.3)
        "Color of the box when hovered."
        boxcolor_hover = :transparent
        "Color of the box border."
        bordercolor = @inherit((:colors, :border))
        "Color of the box border when hovered."
        bordercolor_hover = @inherit((:colors, :accent_subtle))
        "Color of the box border when focused."
        bordercolor_focused = @inherit((:colors, :accent))
        "Color of the box border when focused and invalid."
        bordercolor_focused_invalid = RGBf(1, 0, 0)
        "Width of the box border."
        borderwidth = 1.0f0
        "Padding of the text against the box."
        textpadding = (8, 8, 8, 8)
        "If the textbox is focused and receives text input."
        focused = false
        "Corner radius of text box."
        cornerradius = 5
        "Corner segments of one rounded corner."
        cornersegments = 20
        "Validator that is called with validate_textbox(string, validator) to determine if the current string is valid. Can by default be a RegEx that needs to match the complete string, or a function taking a string as input and returning a Bool. If the validator is a type T (for example Float64), validation will be `tryparse(T, string)`."
        validator = str -> true
        "Restricts the allowed unicode input via is_allowed(char, restriction)."
        restriction = nothing
        "The color of the cursor."
        cursorcolor = @inherit((:colors, :accent))

        textsize = @inherit textsize 16
        "`textsize` has been renamed to `fontsize` in Makie v0.19. Please change all occurrences of `textsize` to `fontsize` or revert back to an earlier version."
        @deprecate textsize fontsize
    end
end

@Block Axis3 <: AbstractAxis begin
    scene::Scene
    finallimits::Observable{Rect3d}
    mouseeventhandle::MouseEventHandle
    scrollevents::Observable{ScrollEvent}
    keysevents::Observable{KeysEvent}
    interactions::Dict{Symbol, Tuple{Bool, Any}}
    axis_offset::Observable{Vec2d} # center of scene -> center of Axis3
    zoom_mult::Observable{Float64}
    @attributes begin
        """
        Global state for the x dimension conversion.
        """
        dim1_conversion = nothing
        """
        Global state for the y dimension conversion.
        """
        dim2_conversion = nothing
        """
        Global state for the z dimension conversion.
        """
        dim3_conversion = nothing

        "Controls whether the x dim_convert is shown in ticklabels."
        x_unit_in_ticklabel::Union{Bool, Automatic} = automatic
        "Controls whether the y dim_convert is shown in ticklabels."
        y_unit_in_ticklabel::Union{Bool, Automatic} = automatic
        "Controls whether the z dim_convert is shown in ticklabels."
        z_unit_in_ticklabel::Union{Bool, Automatic} = automatic
        "Controls whether the x dim_convert is shown in the xlabel."
        x_unit_in_label::Union{Bool, Automatic} = automatic
        "Controls whether the y dim_convert is shown in the ylabel."
        y_unit_in_label::Union{Bool, Automatic} = automatic
        "Controls whether the z dim_convert is shown in the zlabel."
        z_unit_in_label::Union{Bool, Automatic} = automatic
        """
        Formatter for the xlabel suffix generated from dim_converts. Can be a
        Format.jl format string or a callback function acting acting on the
        label suffix generated from the dim convert.
        Can also be a plain String replacing an active dim_convert label.
        """
        xlabel_suffix = "[{}]"
        """
        Formatter for the ylabel suffix generated from dim_converts. Can be a
        Format.jl format string or a callback function acting acting on the
        label suffix generated from the dim convert.
        Can also be a plain String replacing an active dim_convert label.
        """
        ylabel_suffix = "[{}]"
        """
        Formatter for the zlabel suffix generated from dim_converts. Can be a
        Format.jl format string or a callback function acting acting on the
        label suffix generated from the dim convert.
        Can also be a plain String replacing an active dim_convert label.
        """
        zlabel_suffix = "[{}]"

        "The height setting of the scene."
        height = nothing
        "The width setting of the scene."
        width = nothing
        "Controls if the parent layout can adjust to this element's width"
        tellwidth = true
        "Controls if the parent layout can adjust to this element's height"
        tellheight = true
        "The horizontal alignment of the scene in its suggested bounding box."
        halign = :center
        "The vertical alignment of the scene in its suggested bounding box."
        valign = :center
        "The alignment of the scene in its suggested bounding box."
        alignmode = Inside()
        "The elevation (up / down) angle of the camera. Possible values are between -pi/2 (looking from the bottom up) and +pi/2 (looking from the top down)."
        elevation = pi / 8
        """
        The azimuth (left / right) angle of the camera.

        At `azimuth = 0`, the camera looks at the axis from a point on the positive x axis, and rotates to the right from there
        with increasing values. At the default value 1.275π, the x axis goes to the right and the y axis to the left.
        """
        azimuth = 1.275 * pi
        """
        This setting offers a simple scale from 0 to 1, where 0 looks like an orthographic projection (no perspective)
        and 1 is a strong perspective look. For most data visualization applications, perspective should
        be avoided because it makes interpreting the data correctly harder. It can be of use, however,
        if aesthetics are more important than neutral presentation.
        """
        perspectiveness = 0.0f0
        "Sets the minimum value for `near`. Increasing this value will make objects close to the camera clip earlier. Reducing this value too much results in depth values becoming inaccurate. Must be > 0."
        near = 1.0e-3
        """
        Controls the lengths of the three axes relative to each other.

        Options are:
          - A three-tuple of numbers, which sets the relative lengths of the x, y and z axes directly
          - `:data` which sets the length ratios equal to the limit ratios of the axes. This results in an "unsquished" look
            where a cube in data space looks like a cube and not a cuboid.
          - `:equal` which is a shorthand for `(1, 1, 1)`
        """
        aspect = (1.0, 1.0, 2 / 3) # :data :equal
        """
        The view mode affects the final projection of the axis by fitting the axis cuboid into the available
        space in different ways.

          - `:fit` uses a fixed scaling such that a tight sphere around the cuboid touches the frame edge.
            This means that the scaling doesn't change when rotating the axis (the apparent size
            of the axis stays the same), but not all available space is used.
            The chosen `aspect` is maintained using this setting.
          - `:fitzoom` uses a variable scaling such that the closest cuboid corner touches the frame edge.
            When rotating the axis, the apparent size of the axis changes which can result in a "pumping" visual effect.
            The chosen `aspect` is also maintained using this setting.
          - `:stretch` pulls the cuboid corners to the frame edges such that the available space is filled completely.
            The chosen `aspect` is not maintained using this setting, so `:stretch` should not be used
            if a particular aspect is needed.
          - `:free` behaves like `:fit` but changes some interactions. Zooming affects the whole axis rather
            than just the content. This allows you to zoom in on content without it getting clipped by the 3D
            bounding box of the Axis3. `zoommode = :cursor` is disabled. Translations can no also affect the axis as
            a whole with `control + right drag`.
        """
        viewmode = :fitzoom # :fit :fitzoom :stretch
        "Controls whether content is clipped at the axis frame. Note that you can also overwrite clipping per plot by setting `clip_planes = Plane3f[]`."
        clip::Bool = true
        "The background color"
        backgroundcolor = :transparent
        "The x label"
        xlabel = "x"
        "The y label"
        ylabel = "y"
        "The z label"
        zlabel = "z"
        "The x label color"
        xlabelcolor = @inherit(:textcolor, :black)
        "The y label color"
        ylabelcolor = @inherit(:textcolor, :black)
        "The z label color"
        zlabelcolor = @inherit(:textcolor, :black)
        "Controls if the x label is visible"
        xlabelvisible = true
        "Controls if the y label is visible"
        ylabelvisible = true
        "Controls if the z label is visible"
        zlabelvisible = true
        "Controls if the x ticklabels are visible"
        xticklabelsvisible = true
        "Controls if the y ticklabels are visible"
        yticklabelsvisible = true
        "Controls if the z ticklabels are visible"
        zticklabelsvisible = true
        "Controls if the x ticks are visible"
        xticksvisible = true
        "Controls if the y ticks are visible"
        yticksvisible = true
        "Controls if the z ticks are visible"
        zticksvisible = true
        "The x label size"
        xlabelsize = @inherit(:fontsize, 16.0f0)
        "The y label size"
        ylabelsize = @inherit(:fontsize, 16.0f0)
        "The z label size"
        zlabelsize = @inherit(:fontsize, 16.0f0)
        "The x label font"
        xlabelfont = :regular
        "The y label font"
        ylabelfont = :regular
        "The z label font"
        zlabelfont = :regular
        "The x label rotation in radians"
        xlabelrotation = Makie.automatic
        "The y label rotation in radians"
        ylabelrotation = Makie.automatic
        "The z label rotation in radians"
        zlabelrotation = Makie.automatic
        "The x label align"
        xlabelalign = Makie.automatic
        "The y label align"
        ylabelalign = Makie.automatic
        "The z label align"
        zlabelalign = Makie.automatic
        "The x label offset"
        xlabeloffset = 40
        "The y label offset"
        ylabeloffset = 40
        "The z label offset"
        zlabeloffset = 50
        "The x ticklabel color"
        xticklabelcolor = @inherit(:textcolor, :black)
        "The y ticklabel color"
        yticklabelcolor = @inherit(:textcolor, :black)
        "The z ticklabel color"
        zticklabelcolor = @inherit(:textcolor, :black)
        "The x ticklabel size"
        xticklabelsize = @inherit(:fontsize, 16.0f0)
        "The y ticklabel size"
        yticklabelsize = @inherit(:fontsize, 16.0f0)
        "The z ticklabel size"
        zticklabelsize = @inherit(:fontsize, 16.0f0)
        "The x ticklabel pad"
        xticklabelpad = 5
        "The y ticklabel pad"
        yticklabelpad = 5
        "The z ticklabel pad"
        zticklabelpad = 10
        "The x ticklabel font"
        xticklabelfont = :regular
        "The y ticklabel font"
        yticklabelfont = :regular
        "The z ticklabel font"
        zticklabelfont = :regular
        "The x grid color"
        xgridcolor = RGBAf(0, 0, 0, 0.12)
        "The y grid color"
        ygridcolor = RGBAf(0, 0, 0, 0.12)
        "The z grid color"
        zgridcolor = RGBAf(0, 0, 0, 0.12)
        "The x grid width"
        xgridwidth = 1
        "The y grid width"
        ygridwidth = 1
        "The z grid width"
        zgridwidth = 1
        "The x tick color"
        xtickcolor = :black
        "The y tick color"
        ytickcolor = :black
        "The z tick color"
        ztickcolor = :black
        "The x tick width"
        xtickwidth = 1
        "The y tick width"
        ytickwidth = 1
        "The z tick width"
        ztickwidth = 1
        "The size of the xtick marks."
        xticksize::Float64 = 6
        "The size of the ytick marks."
        yticksize::Float64 = 6
        "The size of the ztick marks."
        zticksize::Float64 = 6
        "The color of x spine 1 where the ticks are displayed"
        xspinecolor_1 = :black
        "The color of y spine 1 where the ticks are displayed"
        yspinecolor_1 = :black
        "The color of z spine 1 where the ticks are displayed"
        zspinecolor_1 = :black
        "The color of x spine 2 towards the center"
        xspinecolor_2 = :black
        "The color of y spine 2 towards the center"
        yspinecolor_2 = :black
        "The color of z spine 2 towards the center"
        zspinecolor_2 = :black
        "The color of x spine 3 opposite of the ticks"
        xspinecolor_3 = :black
        "The color of y spine 3 opposite of the ticks"
        yspinecolor_3 = :black
        "The color of z spine 3 opposite of the ticks"
        zspinecolor_3 = :black
        "Controls if the 4. Spines are created to close the outline box"
        front_spines = false
        "The color of x spine 4"
        xspinecolor_4 = :black
        "The color of y spine 4"
        yspinecolor_4 = :black
        "The color of z spine 4"
        zspinecolor_4 = :black
        "The x spine width"
        xspinewidth = 1
        "The y spine width"
        yspinewidth = 1
        "The z spine width"
        zspinewidth = 1
        "Controls if the x spine is visible"
        xspinesvisible = true
        "Controls if the y spine is visible"
        yspinesvisible = true
        "Controls if the z spine is visible"
        zspinesvisible = true
        "Controls if the x grid is visible"
        xgridvisible = true
        "Controls if the y grid is visible"
        ygridvisible = true
        "Controls if the z grid is visible"
        zgridvisible = true
        """
        The protrusions control how much gap space is reserved for labels etc. on the sides of the `Axis3`.
        Unlike `Axis`, `Axis3` currently does not set these values automatically depending on the properties
        of ticks and labels. This is because the effective protrusions also depend on the rotation and scaling
        of the axis cuboid, which changes whenever the `Axis3` shifts in the layout. Therefore, auto-updating
        protrusions could lead to an endless layout update cycle.

        The default value of `30` for all sides is just a heuristic and might lead to collisions of axis
        decorations with the `Figure` boundary or other plot elements. If that's the case, you can try increasing
        the value(s).

        The `protrusions` attribute accepts a single number for all sides, or a tuple of `(left, right, bottom, top)`.
        """
        protrusions = 30
        "The x ticks"
        xticks = automatic
        "The y ticks"
        yticks = automatic
        "The z ticks"
        zticks = automatic
        "The x tick format"
        xtickformat = Makie.automatic
        "The y tick format"
        ytickformat = Makie.automatic
        "The z tick format"
        ztickformat = Makie.automatic
        "The axis title string."
        title = ""
        "The font family of the title."
        titlefont = :bold
        "The title's font size."
        titlesize = @inherit(:fontsize, 16.0f0)
        "The gap between axis and title."
        titlegap = 4.0f0
        "Controls if the title is visible."
        titlevisible = true
        "The horizontal alignment of the title."
        titlealign = :center
        "The color of the title"
        titlecolor = @inherit(:textcolor, :black)
        "The color of the xy panel"
        xypanelcolor = :transparent
        "The color of the yz panel"
        yzpanelcolor = :transparent
        "The color of the xz panel"
        xzpanelcolor = :transparent
        "Controls if the xy panel is visible"
        xypanelvisible = true
        "Controls if the yz panel is visible"
        yzpanelvisible = true
        "Controls if the xz panel is visible"
        xzpanelvisible = true
        "The limits that the axis tries to set given other constraints like aspect. Don't set this directly, use `xlims!`, `ylims!` or `limits!` instead."
        targetlimits = Rect3d(Vec3d(0), Vec3d(1))
        "The limits that the user has manually set. They are reinstated when calling `reset_limits!` and are set to nothing by `autolimits!`. Can be either a tuple (xlow, xhigh, ylow, yhigh, zlow, zhigh) or a tuple (nothing_or_xlims, nothing_or_ylims, nothing_or_zlims). Are set by `xlims!`, `ylims!`, `zlims!` and `limits!`."
        limits = (nothing, nothing, nothing)
        "The relative margins added to the autolimits in x direction."
        xautolimitmargin = (0.05, 0.05)
        "The relative margins added to the autolimits in y direction."
        yautolimitmargin = (0.05, 0.05)
        "The relative margins added to the autolimits in z direction."
        zautolimitmargin = (0.05, 0.05)
        "Controls if the x axis goes rightwards (false) or leftwards (true) in default camera orientation."
        xreversed::Bool = false
        "Controls if the y axis goes leftwards (false) or rightwards (true) in default camera orientation."
        yreversed::Bool = false
        "Controls if the z axis goes upwards (false) or downwards (true) in default camera orientation."
        zreversed::Bool = false
        "Controls whether decorations are cut off outside the layout area assigned to the axis."
        clip_decorations::Bool = false

        # Interaction
        "Locks interactive zooming in the x direction."
        xzoomlock::Bool = false
        "Locks interactive zooming in the y direction."
        yzoomlock::Bool = false
        "Locks interactive zooming in the z direction."
        zzoomlock::Bool = false
        "The key for limiting zooming to the x direction."
        xzoomkey::IsPressedInputType = Keyboard.x
        "The key for limiting zooming to the y direction."
        yzoomkey::IsPressedInputType = Keyboard.y
        "The key for limiting zooming to the z direction."
        zzoomkey::IsPressedInputType = Keyboard.z
        """
        Controls what reference point is used when zooming. Can be `:center` for centered zooming or `:cursor`
        for zooming centered approximately where the cursor is. This is disabled with `viewmode = :free`.
        """
        zoommode::Symbol = :center
        "The key (and button) combination for triggering a limit reset (equivalent to `reset_limits!(ax)`)"
        resetlimitskey::IsPressedInputType = Exclusively((Keyboard.left_control | Keyboard.right_control) & Mouse.left)
        "The key (and button) combination for triggering a rotation reset (sets `elevation` and `azimuth` to its default values)"
        resetrotationkey::IsPressedInputType = (Keyboard.left_shift | Keyboard.right_shift) & Mouse.left
        "The key (and button) combination for triggering a limit recalculation (equivalent to `autolimits!(ax)`)"
        recomputelimitskey::IsPressedInputType = (Keyboard.left_control | Keyboard.right_control) & (Keyboard.left_shift | Keyboard.right_shift) & Mouse.left


        "Locks interactive translation in the x direction."
        xtranslationlock::Bool = false
        "Locks interactive translation in the y direction."
        ytranslationlock::Bool = false
        "Locks interactive translation in the z direction."
        ztranslationlock::Bool = false
        "The key for limiting translation to the x direction."
        xtranslationkey::IsPressedInputType = Keyboard.x
        "The key for limiting translations to the y direction."
        ytranslationkey::IsPressedInputType = Keyboard.y
        "The key for limiting translations to the y direction."
        ztranslationkey::IsPressedInputType = Keyboard.z
        "Sets the key that must be pressed to translate the whole axis (as opposed to the content) with `viewmode = :free`."
        axis_translation_mod::IsPressedInputType = Keyboard.left_control | Keyboard.right_control

        "Sets the key/button for centering the Axis3 on the currently hovered position."
        cursorfocuskey::IsPressedInputType = Keyboard.left_alt & Mouse.left
    end
end

@Block PolarAxis <: AbstractAxis begin
    scene::Scene
    overlay::Scene
    target_rlims::Observable{Tuple{Float64, Float64}}
    target_thetalims::Observable{Tuple{Float64, Float64}}
    target_theta_0::Observable{Float32}
    target_r0::Observable{Float32}
    @attributes begin
        # Generic
        """
        Global state for the x dimension conversion.
        """
        dim1_conversion = nothing
        """
        Global state for the y dimension conversion.
        """
        dim2_conversion = nothing


        "The height setting of the scene."
        height = nothing
        "The width setting of the scene."
        width = nothing
        "Controls if the parent layout can adjust to this element's width"
        tellwidth::Bool = true
        "Controls if the parent layout can adjust to this element's height"
        tellheight::Bool = true
        "The horizontal alignment of the scene in its suggested bounding box."
        halign = :center
        "The vertical alignment of the scene in its suggested bounding box."
        valign = :center
        "The alignment of the scene in its suggested bounding box."
        alignmode = Inside()

        # Background / clip settings

        "The background color of the axis."
        backgroundcolor = inherit(scene, :backgroundcolor, :white)
        "The density at which curved lines are sampled. (grid lines, spine lines, clip)"
        sample_density::Int = 90
        "Controls whether to activate the nonlinear clip feature. Note that this should not be used when the background is ultimately transparent."
        clip::Bool = true
        "Sets the color of the clip polygon. Mainly for debug purposes."
        clipcolor = automatic

        # Limits & transformation settings

        "The radial limits of the PolarAxis. "
        rlimits = (:origin, nothing)
        "The angle limits of the PolarAxis. (0.0, 2pi) results a full circle. (nothing, nothing) results in limits picked based on plot limits."
        thetalimits = (0.0, 2pi)
        "The direction of rotation. Can be -1 (clockwise) or 1 (counterclockwise)."
        direction::Int = 1
        "The angular offset for (1, 0) in the PolarAxis. This rotates the axis."
        theta_0::Float32 = 0.0f0
        "Sets the radius at the origin of the PolarAxis such that `r_out = r_in - radius_at_origin`. Can be set to `automatic` to match rmin. Note that this will affect the shape of plotted objects."
        radius_at_origin = automatic
        "Controls the argument order of the Polar transform. If `theta_as_x = true` it is (θ, r), otherwise (r, θ)."
        theta_as_x::Bool = true
        "Controls whether `r < 0` (after applying `radius_at_origin`) gets clipped (true) or not (false)."
        clip_r::Bool = true
        "The relative margins added to the autolimits in r direction."
        rautolimitmargin::Tuple{Float64, Float64} = (0.05, 0.05)
        "The relative margins added to the autolimits in theta direction."
        thetaautolimitmargin::Tuple{Float64, Float64} = (0.05, 0.05)

        # Spine

        "The width of the spine."
        spinewidth::Float32 = 1
        "The color of the spine."
        spinecolor = :black
        "Controls whether the spine is visible."
        spinevisible::Bool = true
        "The linestyle of the spine."
        spinestyle = nothing

        # r ticks

        "The specifier for the radial (`r`) ticks, similar to `xticks` for a normal Axis."
        rticks = LinearTicks(4)
        "If set to true and theta range is below 2pi, mirrors r ticks to the other side in a PolarAxis."
        rticksmirrored = false

        "The size of the rtick marks."
        rticksize::Float64 = 5.0f0
        "Controls if the rtick marks are visible."
        rticksvisible::Bool = false
        "The alignment of the rtick marks relative to the axis spine (0 = out, 1 = in)."
        rtickalign::Float64 = 0.0f0
        "The width of the rtick marks."
        rtickwidth::Float64 = 1.0f0
        "The color of the rtick marks."
        rtickcolor = RGBf(0, 0, 0)

        "The specifier for the minor `r` ticks."
        rminorticks = IntervalsBetween(2)

        "Controls if minor ticks on the r axis are visible"
        rminorticksvisible::Bool = false
        "The alignment of r minor ticks on the axis spine"
        rminortickalign::Float64 = 0.0f0
        "The tick size of r minor ticks"
        rminorticksize::Float64 = 3.0f0
        "The tick width of r minor ticks"
        rminortickwidth::Float64 = 1.0f0
        "The tick color of r minor ticks"
        rminortickcolor = :black

        "The formatter for the `r` ticks"
        rtickformat = Makie.automatic
        "The fontsize of the `r` tick labels."
        rticklabelsize::Float32 = inherit(scene, (:Axis, :yticklabelsize), inherit(scene, :fontsize, 16))
        "The font of the `r` tick labels."
        rticklabelfont = inherit(scene, (:Axis, :xticklabelfont), inherit(scene, :font, "default"))
        "The color of the `r` tick labels."
        rticklabelcolor = inherit(scene, (:Axis, :xticklabelcolor), inherit(scene, :textcolor, :black))
        "The width of the outline of `r` ticks. Setting this to 0 will remove the outline."
        rticklabelstrokewidth::Float32 = 0.0
        "The color of the outline of `r` ticks. By default this uses the background color."
        rticklabelstrokecolor = automatic
        "Padding of the `r` ticks label."
        rticklabelpad::Float32 = 4.0f0
        "Controls if the `r` ticks are visible."
        rticklabelsvisible::Bool = inherit(scene, (:Axis, :xticklabelsvisible), true)
        "The angle in radians along which the `r` ticks are printed."
        rtickangle = automatic
        """
        Sets the rotation of `r` tick labels.

        Options:
        - `:radial` rotates labels based on the angle they appear at
        - `:horizontal` keeps labels at a horizontal orientation
        - `:aligned` rotates labels based on the angle they appear at but keeps them up-right and close to horizontal
        - `automatic` uses `:horizontal` when theta limits span >1.9pi and `:aligned` otherwise
        - `::Real` sets the label rotation to a specific value
        """
        rticklabelrotation = automatic

        # Theta ticks

        "The specifier for the angular (`theta`) ticks, similar to `yticks` for a normal Axis."
        thetaticks = AngularTicks(180 / pi, "°") # ((0:45:315) .* pi/180, ["$(x)°" for x in 0:45:315])
        "If set to true and rmin > 0, mirrors theta ticks to the other side of the PolarAxis."
        thetaticksmirrored = false

        "The size of the theta tick marks."
        thetaticksize::Float64 = 5.0f0
        "Controls if the theta tick marks are visible."
        thetaticksvisible::Bool = false
        "The alignment of the theta tick marks relative to the axis spine (0 = out, 1 = in)."
        thetatickalign::Float64 = 0.0f0
        "The width of the theta tick marks."
        thetatickwidth::Float64 = 1.0f0
        "The color of the theta tick marks."
        thetatickcolor = RGBf(0, 0, 0)

        "The specifier for the minor `theta` ticks."
        thetaminorticks = IntervalsBetween(2)

        "Controls if minor ticks on the theta axis are visible"
        thetaminorticksvisible::Bool = false
        "The alignment of theta minor ticks on the axis spine"
        thetaminortickalign::Float64 = 0.0f0
        "The tick size of theta minor ticks"
        thetaminorticksize::Float64 = 3.0f0
        "The tick width of theta minor ticks"
        thetaminortickwidth::Float64 = 1.0f0
        "The tick color of theha minor ticks"
        thetaminortickcolor = :black

        "The formatter for the `theta` ticks."
        thetatickformat = Makie.automatic
        "The fontsize of the `theta` tick labels."
        thetaticklabelsize::Float32 = inherit(scene, (:Axis, :xticklabelsize), inherit(scene, :fontsize, 16))
        "The font of the `theta` tick labels."
        thetaticklabelfont = inherit(scene, (:Axis, :yticklabelfont), inherit(scene, :font, "default"))
        "The color of the `theta` tick labels."
        thetaticklabelcolor = inherit(scene, (:Axis, :yticklabelcolor), inherit(scene, :textcolor, :black))
        "Padding of the `theta` ticks label."
        thetaticklabelpad::Float32 = 4.0f0
        "The width of the outline of `theta` ticks. Setting this to 0 will remove the outline."
        thetaticklabelstrokewidth::Float32 = 0.0
        "The color of the outline of `theta` ticks. By default this uses the background color."
        thetaticklabelstrokecolor = automatic
        "Controls if the `theta` ticks are visible."
        thetaticklabelsvisible::Bool = inherit(scene, (:Axis, :yticklabelsvisible), true)
        "Sets whether shown theta ticks get normalized to a -2pi to 2pi range. If not, the limits such as (2pi, 4pi) will be shown as that range."
        normalize_theta_ticks::Bool = true

        # r minor and major grid

        "Sets the z value of grid lines. To place the grid above plots set this to a value between 1 and 8999."
        gridz::Float32 = -100

        "The color of the `r` grid."
        rgridcolor = inherit(scene, (:Axis, :xgridcolor), RGBAf(0, 0, 0, 0.12))
        "The linewidth of the `r` grid."
        rgridwidth::Float32 = inherit(scene, (:Axis, :xgridwidth), 1)
        "The linestyle of the `r` grid."
        rgridstyle = inherit(scene, (:Axis, :xgridstyle), nothing)
        "Controls if the `r` grid is visible."
        rgridvisible::Bool = inherit(scene, (:Axis, :xgridvisible), true)

        "The color of the `r` minor grid."
        rminorgridcolor = inherit(scene, (:Axis, :xminorgridcolor), RGBAf(0, 0, 0, 0.05))
        "The linewidth of the `r` minor grid."
        rminorgridwidth::Float32 = inherit(scene, (:Axis, :xminorgridwidth), 1)
        "The linestyle of the `r` minor grid."
        rminorgridstyle = inherit(scene, (:Axis, :xminorgridstyle), nothing)
        "Controls if the `r` minor grid is visible."
        rminorgridvisible::Bool = inherit(scene, (:Axis, :xminorgridvisible), false)

        # Theta minor and major grid

        "The color of the `theta` grid."
        thetagridcolor = inherit(scene, (:Axis, :ygridcolor), RGBAf(0, 0, 0, 0.12))
        "The linewidth of the `theta` grid."
        thetagridwidth::Float32 = inherit(scene, (:Axis, :ygridwidth), 1)
        "The linestyle of the `theta` grid."
        thetagridstyle = inherit(scene, (:Axis, :ygridstyle), nothing)
        "Controls if the `theta` grid is visible."
        thetagridvisible::Bool = inherit(scene, (:Axis, :ygridvisible), true)


        "The color of the `theta` minor grid."
        thetaminorgridcolor = inherit(scene, (:Axis, :yminorgridcolor), RGBAf(0, 0, 0, 0.05))
        "The linewidth of the `theta` minor grid."
        thetaminorgridwidth::Float32 = inherit(scene, (:Axis, :yminorgridwidth), 1)
        "The linestyle of the `theta` minor grid."
        thetaminorgridstyle = inherit(scene, (:Axis, :yminorgridstyle), nothing)
        "Controls if the `theta` minor grid is visible."
        thetaminorgridvisible::Bool = inherit(scene, (:Axis, :yminorgridvisible), false)

        # Title

        "The title of the plot"
        title = ""
        "The gap between the title and the top of the axis"
        titlegap::Float32 = inherit(scene, (:Axis, :titlegap), 4)
        "The alignment of the title.  Can be any of `:center`, `:left`, or `:right`."
        titlealign = :center
        "The fontsize of the title."
        titlesize::Float32 = inherit(scene, (:Axis, :titlesize), inherit(scene, :fontsize, 16))
        "The font of the title."
        titlefont = inherit(scene, (:Axis, :titlefont), :bold)
        "The color of the title."
        titlecolor = inherit(scene, (:Axis, :titlecolor), inherit(scene, :textcolor, :black))
        "Controls if the title is visible."
        titlevisible::Bool = inherit(scene, (:Axis, :titlevisible), true)

        # Interactive Controls

        "Sets the speed of scroll based zooming. Setting this to 0 effectively disables zooming."
        zoomspeed::Float32 = 0.1
        "Sets the key used to restrict zooming to the r-direction. Can be set to `true` to always restrict zooming or `false` to disable the interaction."
        rzoomkey::IsPressedInputType = Keyboard.r
        "Sets the key used to restrict zooming to the theta-direction. Can be set to `true` to always restrict zooming or `false` to disable the interaction."
        thetazoomkey::IsPressedInputType = Keyboard.t
        "Controls whether rmin remains fixed during zooming and translation. (The latter will be turned off by setting this to true.)"
        fixrmin::Bool = true
        "Controls whether adjusting the rlimits through interactive zooming is blocked."
        rzoomlock::Bool = false
        "Controls whether adjusting the thetalimits through interactive zooming is blocked."
        thetazoomlock::Bool = true
        "Sets the mouse button for translating the plot in r-direction."
        r_translation_button::IsPressedInputType = Mouse.right
        "Sets the mouse button for translating the plot in theta-direction. Note that this can be the same as `radial_translation_button`."
        theta_translation_button::IsPressedInputType = Mouse.right
        "Sets the button for rotating the PolarAxis as a whole. This replaces theta translation when triggered and must include a mouse button."
        axis_rotation_button::IsPressedInputType = Keyboard.left_control & Mouse.right
        "Sets the button or button combination for resetting the axis view. (This should be compatible with `ispressed`.)"
        reset_button::IsPressedInputType = Keyboard.left_control & Mouse.left
        "Sets whether the axis orientation (changed with the axis_rotation_button) gets reset when resetting the axis. If set to false only the limits will reset."
        reset_axis_orientation::Bool = false
    end
end

"""
An empty block which does nothing on its own. It is used as a target for
`Block(::BlockSpec)` and `Block(::GridLayoutSpec)`. It can also be used as a
container for an inner `GridLayout()`, i.e. as an alternative to

```julia
gl = fig[i, j] = GridLayout()
SomeBlock(gl[1, 1], ...)
# or
SomeBlock(fig[i, j][1, 1], ...)
```
"""
@Block Container

@Block HoverMenu begin
    @forwarded_layout
    box::Box
    save_button::Button
    copy_button::Button
    reset_button::Button
    @attributes begin
        "The horizontal alignment of the HoverMenu bar"
        halign = :center
        "The vertical alignment of the HoverMenu bar"
        valign = :top
        "The width of the HoverMenu bar"
        width = 220
        "The height of the HoverMenu bar"
        height = 40
        "Controls if the parent layout can adjust to this element's width"
        tellwidth = false
        "Controls if the parent layout can adjust to this element's height"
        tellheight = false
        "The background color of the bar"
        bar_color = @inherit((:colors, :surface))
        "The stroke color of the bar"
        bar_strokecolor = @inherit((:colors, :border))
        "The corner radius of the bar"
        corner_radius = 8
        "The button background color"
        button_color = @inherit((:colors, :surface))
        "The button hover color"
        button_color_hover = @inherit((:colors, :accent_subtle))
        "The button color while pressed"
        button_color_active = @inherit((:colors, :accent))
        "The button label color"
        label_color = @inherit((:colors, :text))
        "The button label color while pressed"
        label_color_active = @inherit((:colors, :text_on_accent))
        "The button font"
        font = :regular
        "The button font size"
        fontsize = 12
        "The axis to reset when clicking the reset button"
        target_axis = nothing
    end
end

"""
    Modal(fig; title = "", kwargs...)

A modal dialog floating above the figure: a translucent backdrop dims and
blocks pointer input to everything underneath, while a centered body holds a
`GridLayout` for content. Place content with `modal[row, col] = ...` (or
`Axis(modal[1, 1])` etc.), then show it with `open!(modal)` and hide it with
`close!(modal)` (also triggered by the × button and — unless
`dismiss_on_backdrop_click = false` — by clicking the backdrop).

The body auto-sizes to its content (floored at `min_size`); pass numbers for
`width`/`height` to fix the body size instead, in which case overflowing
content scrolls (the content area is a [`Subfigure`](@ref)).

Pointer isolation uses the scene-stacking event router: the overlay scene is
marked `captures_mouse = true`, so while the modal is open only its own
subtree receives events.
"""
@Block Modal begin
    overlay::Scene
    subfigure::Subfigure
    @attributes begin
        "Title shown in the modal's header."
        title = ""
        "Whether the modal is currently shown. Use `open!`/`close!` or set directly."
        open = false
        "Color of the backdrop dimming the figure behind the modal."
        backdrop_color = (:black, 0.35)
        "Background color of the modal body."
        color = @inherit((:colors, :background))
        "Border color of the modal body."
        strokecolor = @inherit((:colors, :border))
        "Border line width of the modal body."
        strokewidth = 1.0
        "Corner radius of the modal body."
        cornerradius = 8
        "Number of vertices used per rounded corner."
        cornersegments = 10
        "Font size of the title."
        titlesize = 16.0f0
        "Font of the title."
        titlefont = :bold
        "Color of the title."
        titlecolor = @inherit((:colors, :text))
        "Color of the separator line under the header."
        separator_color = @inherit((:colors, :border))
        "Color of the close (×) icon when idle."
        closecolor = @inherit((:colors, :text_muted))
        "Color of the close (×) icon when hovered."
        closecolor_hover = @inherit((:colors, :text))
        "Whether clicking the backdrop (outside the body) closes the modal."
        dismiss_on_backdrop_click = true
        "Padding in pixels between the body border and the content layout."
        contentpadding = 16
        "Height in pixels of the title header strip."
        header_height = 40
        "Minimum body size (width, height) in pixels when auto-sizing."
        min_size = (280, 140)
        "Maximum body size (width, height) in pixels when auto-sizing; content beyond this scrolls."
        max_size = (Inf, Inf)
        "Body width in pixels, or `Auto()` to size to the content."
        width = Auto()
        "Body height in pixels, or `Auto()` to size to the content."
        height = Auto()
        "The horizontal alignment of the block in its suggested bounding box."
        halign = :center
        "The vertical alignment of the block in its suggested bounding box."
        valign = :center
        "Controls if the parent layout can adjust to this element's width."
        tellwidth = false
        "Controls if the parent layout can adjust to this element's height."
        tellheight = false
        "The alignment of the block in its suggested bounding box."
        alignmode = Inside()
    end
end
