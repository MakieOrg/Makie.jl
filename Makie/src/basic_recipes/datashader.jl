# originally from https://github.com/cjdoris/ShadeYourData.jl
module Aggregation

    import Base.Threads: @threads
    import Makie: Makie, (..), Rect2, widths
    abstract type AggOp end

    """
        Canvas(bounds::Rect2; resolution::Tuple{Int,Int}=(800, 800), op=AggCount())
        Canvas(xmin::Number, xmax::Number, ymin::Number, ymax::Number; args...)

    # Example

    ```Julia
    using Makie
    canvas = Canvas(-1, 1, -1, 1; op=AggCount(), resolution=(800, 800))
    aggregate!(canvas, points; point_transform=reverse, method=AggThreads())
    aggregated_values = get_aggregation(canvas; operation=equalize_histogram, local_operation=identity)
    # Recipes are defined for canvas as well and incorporate the `get_aggregation`, but `aggregate!` must be called manually.
    image!(canvas; operation=equalize_histogram, local_operation=identity, colormap=:viridis, colorrange=(0, 20))
    surface!(canvas; operation=equalize_histogram, local_operation=identity)
    ```
    """
    mutable struct Canvas
        bounds::Rect2{Float64}
        resolution::Tuple{Int, Int}
        op::AggOp
        # temporaries / results
        aggbuffer::Vector
        pixelbuffer::Vector
        resultbuffer::Matrix
        data_extrema::Tuple{Float64, Float64}
    end

    function result_buffer!(canvas::Canvas)
        ET = eltype(canvas.pixelbuffer)
        buffer = canvas.resultbuffer
        if !(buffer isa Matrix{ET}) || size(buffer) != canvas.resolution
            buffer = Matrix{ET}(undef, canvas.resolution)
            canvas.resultbuffer = buffer
        end
        return buffer
    end

    """
        get_aggregation(canvas::Canvas; operation=equalize_histogram, local_operation=identity, result=result_buffer!(canvas))

    Basically does `operation(map!(local_operation, result, canvas.pixelbuffer))`, but does the correct reshaping of the flat pixelbuffer and
    simplifies passing a local or global operation.
    By default this reuses a result buffer owned by the canvas, so the returned array is
    overwritten by the next call for the same canvas. Pass `result` to write into your own buffer.
    """
    function get_aggregation(canvas::Canvas; operation = equalize_histogram, local_operation = identity, result = result_buffer!(canvas))
        pix_reshaped = Base.ReshapedArray(canvas.pixelbuffer, canvas.resolution, ())
        # we want to make it easy to set local_operation or operation, without them clashing, while also being able to set both!
        if operation === Makie.automatic
            postfunc = local_operation === identity ? Makie.equalize_histogram : identity
        else
            postfunc = operation
        end
        mapped = map!(local_operation, result, pix_reshaped)
        # the default operation can run in place, which keeps the whole call allocation free
        postfunc === Makie.equalize_histogram && return Makie.equalize_histogram!(mapped, mapped)
        return postfunc(mapped)
    end

    Base.size(c::Canvas) = c.resolution
    Base.:(==)(a::Canvas, b::Canvas) = size(a) == size(b) && (a.bounds == b.bounds) && a.op == b.op

    @inline update(a::AggOp, x, args...) = merge(a, x, embed(a, args...))

    struct AggCount{T} <: AggOp end
    AggCount() = AggCount{Int}()
    null(::AggCount{T}) where {T} = zero(T)
    embed(::AggCount{T}) where {T} = oneunit(T)
    merge(::AggCount{T}, x::T, y::T) where {T} = x + y
    value(::AggCount{T}, x::T) where {T} = x

    struct AggAny <: AggOp end
    null(::AggAny) = false
    embed(::AggAny) = true
    merge(::AggAny, x::Bool, y::Bool) = x | y
    value(::AggAny, x::Bool) = x

    struct AggSum{T} <: AggOp end
    AggSum() = AggSum{Float64}()
    null(::AggSum{T}) where {T} = zero(T)
    embed(::AggSum{T}, x) where {T} = convert(T, x)
    merge(::AggSum{T}, x::T, y::T) where {T} = x + y
    value(::AggSum{T}, x::T) where {T} = x

    struct AggMean{T} <: AggOp end
    AggMean() = AggMean{Float64}()
    null(::AggMean{T}) where {T} = (zero(T), zero(T))
    embed(::AggMean{T}, x) where {T} = (convert(T, x), oneunit(T))
    merge(::AggMean{T}, x::Tuple{T, T}, y::Tuple{T, T}) where {T} = (x[1] + y[1], x[2] + y[2])
    value(::AggMean{T}, x::Tuple{T, T}) where {T} = float(x[1]) / float(x[2])

    abstract type AggMethod end

    struct AggSerial <: AggMethod end
    struct AggThreads <: AggMethod end

    function Canvas(xmin::Number, xmax::Number, ymin::Number, ymax::Number; args...)
        return Canvas(Rect2(xmin, ymin, xmax - xmin, ymax - ymin); args...)
    end

    function Canvas(bounds::Rect2; resolution::Tuple{Int, Int} = (800, 800), op = AggCount())
        xsize, ysize = resolution
        n_elements = xsize * ysize
        o0 = null(op)
        v0 = value(op, o0)
        aggbuffer = fill(o0, n_elements)
        pixelbuffer = fill(v0, n_elements)
        resultbuffer = Matrix{typeof(v0)}(undef, 0, 0)
        return Canvas(Rect2{Float64}(bounds), resolution, op, aggbuffer, pixelbuffer, resultbuffer, (v0, v0))
    end

    n_threads(::AggSerial) = 1
    n_threads(::AggThreads) = Threads.nthreads()

    function Base.resize!(canvas::Canvas, resolution::Tuple{Int, Int}, nthreads = 1)
        npixel = prod(resolution)
        n_elements = npixel * nthreads
        length(canvas.pixelbuffer) == npixel && length(canvas.aggbuffer) == n_elements && return false
        canvas.resolution = resolution
        Base.resize!(canvas.pixelbuffer, npixel)
        Base.resize!(canvas.aggbuffer, n_elements)
        return true
    end

    function change_op!(canvas::Canvas, op::AggOp)
        op == canvas.op && return false
        o0 = null(op)
        v0 = value(op, o0)
        if eltype(canvas.aggbuffer) != typeof(o0)
            canvas.aggbuffer = fill(o0, size(c.aggbuffer))
            canvas.pixelbuffer = fill(v0, size(c.pixelbuffer))
        end
        return true
    end

    using InteractiveUtils

    """
        aggregate!(c::Canvas, points; point_transform=identity, method::AggMethod=AggSerial())

    Aggregate points into a canvas. The points are transformed by `point_transform` before aggregation.
    Method can be `AggSerial()` or `AggThreads()`.
    """
    function aggregate!(c::Canvas, points; point_transform = identity, method::AggMethod = AggSerial())
        resize!(c, c.resolution, n_threads(method)) # make sure we have the right size for the method
        aggbuffer, pixelbuffer = c.aggbuffer, c.pixelbuffer
        fill!(aggbuffer, null(c.op))
        return aggregation_implementation!(method, aggbuffer, pixelbuffer, c, c.op, points, point_transform)
    end

    """
        bin_scale(size::Integer, width::Real)

    Scaling factor from a coordinate offset to a bin index, chosen so that
    `bin_scale(size, width) * width < size` holds exactly in floating point.
    That way `unsafe_trunc` of a scaled in-bounds offset can never reach `size`,
    which lets the aggregation loop skip a bounds clamp per point.
    """
    function bin_scale(size::Integer, width::Real)
        width > 0 || return zero(float(width))
        scale = size / width
        while scale * width >= size
            scale = prevfloat(scale)
        end
        return scale
    end

    function aggregation_implementation!(
            ::AggSerial,
            aggbuffer::AbstractVector, pixelbuffer::AbstractVector,
            c::Canvas, op::AggOp,
            points, point_transform
        )
        (xmin, ymin), (xmax, ymax) = extrema(c.bounds)
        xsize, ysize = size(c)
        xscale = bin_scale(xsize, xmax - xmin)
        yscale = bin_scale(ysize, ymax - ymin)

        @assert length(aggbuffer) == xsize * ysize
        @assert length(pixelbuffer) == xsize * ysize
        @assert eltype(aggbuffer) === typeof(null(op)) "$(eltype(aggbuffer)) !== $(typeof(null(op)))"

        # using ReshapedArray directly like this is not advised, but as it lives only briefly it should be ok
        out = Base.ReshapedArray(aggbuffer, (xsize, ysize), ())
        aggregate_points!(out, op, points, point_transform, xmin, xmax, ymin, ymax, xscale, yscale)
        mini, maxi = Inf, -Inf

        for i in eachindex(pixelbuffer, aggbuffer)
            final_value = value(op, aggbuffer[i])
            if isfinite(final_value)
                mini = min(final_value, mini)
                maxi = max(final_value, maxi)
            end
            pixelbuffer[i] = final_value
        end
        c.data_extrema = (mini, maxi)
        return c
    end

    # point_transform is annotated so this stays specialized on it when called through
    # aggregation_implementation!, which only passes it along
    function aggregate_points!(out, op, points, point_transform::F, xmin, xmax, ymin, ymax, xscale, yscale) where {F}
        @inbounds for point in points
            p = point_transform(point)
            x = p[1]
            y = p[2]
            if length(p) > 2 # should compile away
                z = p[3]
            end
            xmin ≤ x ≤ xmax || continue
            ymin ≤ y ≤ ymax || continue
            # the bounds checks above make the scaled values non-negative and `bin_scale`
            # keeps them below the axis length, so unsafe_trunc stays in range
            i = 1 + unsafe_trunc(Int, xscale * (x - xmin))
            j = 1 + unsafe_trunc(Int, yscale * (y - ymin))
            if length(p) == 2 # should compile away
                out[i, j] = update(op, out[i, j])
            elseif length(p) == 3
                out[i, j] = update(op, out[i, j], z)
            end
        end
        return out
    end

    function aggregation_implementation!(
            ::AggThreads,
            aggbuffer::AbstractVector, pixelbuffer::AbstractVector,
            c::Canvas, op::AggOp,
            points, point_transform
        )
        (xmin, ymin), (xmax, ymax) = extrema(c.bounds)
        xsize, ysize = size(c)
        xscale = bin_scale(xsize, xmax - xmin)
        yscale = bin_scale(ysize, ymax - ymin)
        # each thread reduces some of the data separately
        @assert length(aggbuffer) == Threads.nthreads() * xsize * ysize
        @assert length(pixelbuffer) == xsize * ysize
        @assert eltype(aggbuffer) === typeof(null(op)) "$(eltype(aggbuffer)) !== $(typeof(null(op)))"

        nthreads = Threads.nthreads()
        npixel = xsize * ysize
        n = length(points)
        chunks = round.(Int, range(0, n; length = nthreads + 1))

        @threads for t in 1:nthreads
            # using ReshapedArray directly like this is not advised, but as it lives only briefly it should be ok
            # https://stackoverflow.com/questions/41781621/resizing-a-matrix/41804908#41804908
            out = Base.ReshapedArray(view(aggbuffer, ((t - 1) * npixel + 1):(t * npixel)), (xsize, ysize), ())
            chunk = view(points, (chunks[t] + 1):chunks[t + 1])
            aggregate_points!(out, op, chunk, point_transform, xmin, xmax, ymin, ymax, xscale, yscale)
        end

        # reduce the per-thread results into the first slice and finalize into the
        # pixelbuffer, split over pixel ranges so this runs in parallel too
        pixel_chunks = round.(Int, range(0, npixel; length = nthreads + 1))
        extremas = fill((Inf, -Inf), nthreads)
        @threads for t in 1:nthreads
            pixels = (pixel_chunks[t] + 1):pixel_chunks[t + 1]
            for s in 2:nthreads
                offset = (s - 1) * npixel
                @inbounds for idx in pixels
                    aggbuffer[idx] = merge(op, aggbuffer[idx], aggbuffer[offset + idx])
                end
            end
            mini, maxi = Inf, -Inf
            @inbounds for idx in pixels
                final_value = value(op, aggbuffer[idx])
                if isfinite(final_value)
                    mini = min(final_value, mini)
                    maxi = max(final_value, maxi)
                end
                pixelbuffer[idx] = final_value
            end
            extremas[t] = (mini, maxi)
        end
        c.data_extrema = (minimum(first, extremas), maximum(last, extremas))
        return c
    end

    export AggAny, AggCount, AggMean, AggSum, AggSerial, AggThreads

end

using ..Aggregation
using ..Aggregation: Canvas, bin_scale, change_op!, aggregate!

equalize_histogram(matrix; nbins = 256) = equalize_histogram!(similar(matrix, Float32), matrix; nbins = nbins)

"""
    equalize_histogram!(result::AbstractMatrix{Float32}, matrix; nbins = 256)

In-place version of [`equalize_histogram`](@ref). `result` may alias `matrix`.
"""
function equalize_histogram!(result::AbstractMatrix{Float32}, matrix; nbins = 256)
    # binning happens in the element type's own precision, so that the scaled offsets
    # below stay within the range `bin_scale` was checked against
    FT = float(eltype(matrix))
    mini, maxi = FT(Inf), FT(-Inf)
    @inbounds for x in matrix
        if isfinite(x)
            mini = min(mini, x)
            maxi = max(maxi, x)
        end
    end
    mini < maxi || return fill!(result, 1.0f0)

    binscale = bin_scale(nbins, maxi - mini)
    # one bin of headroom, so the interpolation below can always read the following entry
    counts = zeros(Float32, nbins + 1)
    @inbounds for x in matrix
        isfinite(x) || continue
        counts[1 + unsafe_trunc(Int, binscale * (x - mini))] += 1
    end
    cdf = cumsum!(counts, counts)
    cdf ./= cdf[end]

    @inbounds for i in eachindex(matrix, result)
        x = matrix[i]
        if !isfinite(x)
            result[i] = NaN32
            continue
        end
        pos = binscale * (x - mini)
        bin = unsafe_trunc(Int, pos)
        low, high = cdf[bin + 1], cdf[bin + 2]
        result[i] = low + (high - low) * (pos - bin)
    end
    return result
end

"""
    datashader(points::AbstractVector{<: Point})

!!! warning
    This feature might change outside breaking releases, since the API is not yet finalized.
    Please be wary of bugs in the implementation and open issues if you encounter odd behaviour.

Points can be any array type supporting iteration & getindex, including memory mapped arrays.
If you have separate arrays for x and y coordinates and want to avoid conversion and copy, consider using:
```Julia
using Makie.StructArrays
points = StructArray{Point2f}((x, y))
datashader(points)
```
Do pay attention though, that if x and y don't have a fast iteration/getindex implemented, this might be slower than just copying the data into a new array.

For best performance, use `method=Makie.AggThreads()` and make sure to start julia with `julia -tauto` or have the environment variable `JULIA_NUM_THREADS` set to the number of cores you have.
"""
@recipe DataShader (points,) begin
    """
    Can be `AggCount()`, `AggAny()` or `AggMean()`.
    Be sure, to use the correct element type e.g. `AggCount{Float32}()`, which needs to accommodate the output of `local_operation`.
    User-extensible by overloading:
    ```julia
    struct MyAgg{T} <: Makie.AggOp end
    MyAgg() = MyAgg{Float64}()
    Makie.Aggregation.null(::MyAgg{T}) where {T} = zero(T)
    Makie.Aggregation.embed(::MyAgg{T}, x) where {T} = convert(T, x)
    Makie.Aggregation.merge(::MyAgg{T}, x::T, y::T) where {T} = x + y
    Makie.Aggregation.value(::MyAgg{T}, x::T) where {T} = x
    ```
    """
    agg = AggCount{Float32}()
    """
    Can be `AggThreads()` or `AggSerial()` for threaded vs. serial aggregation.
    """
    method = AggThreads()
    """
    Will calculate `get_aggregation` in a task, and skip any zoom/pan updates while busy. Great for interaction, but must be disabled for saving to e.g. png or when inlining in Documenter.
    """
    async = true
    # Defaults to equalize_histogram
    # just set to automatic, so that if one sets local_operation, one doesn't do equalize_histogram on top of things.
    """
    Defaults to `Makie.equalize_histogram` function which gets called on the whole get_aggregation array before display (`operation(final_aggregation_result)`).
    """
    operation = automatic
    """
    Function which gets called on each element after the aggregation (`map!(x-> local_operation(x), final_aggregation_result)`).
    """
    local_operation = identity

    """
    Function which gets applied to every point before aggregating it.
    """
    point_transform = identity
    """
    Factor defining how many bins one wants per screen pixel. Set to n > 1 if you want a coarser image.
    """
    binsize = 1
    """
    Set to `true` to show how long it takes to aggregate each frame.
    """
    show_timings = false
    """
    If the resulting image should be displayed interpolated.
    Note that interpolation can make NaN-adjacent bins also NaN in some backends, for example
    due to interpolation schemes used in GPU hardware. This can make it look
    like there are more NaN bins than there actually are.
    """
    interpolate = false
    mixin_generic_plot_attributes()...
    mixin_colormap_attributes()...
end

function fast_bb(points, f)
    N = length(points)
    NT = Threads.nthreads()
    slices = ceil(Int, N / NT)
    results = fill(Point2d(0), NT, 2)
    R = eltype(points) isa Point2 ? Rect2d : Rect3d
    Threads.@threads for i in 1:NT
        start = ((i - 1) * slices + 1)
        stop = min(length(points), i * slices)
        pmin, pmax = extrema(R(view(points, start:stop)))
        results[i, 1] = f(Point2d(Point3d(pmin)))
        results[i, 2] = f(Point2d(Point3d(pmax)))
    end
    return Rect3f(Rect2f(vec(results)))
end


function canvas_computation!(p::DataShader)
    return register_computation!(p, [:axis_limits, :pixel_area, :binsize, :agg], [:canvas]) do (lims, pxarea, binsize, op), _, last
        if isnothing(last)
            canvas = Canvas(lims; resolution = (widths(pxarea)...,), op = op)
        else
            canvas = last.canvas
        end
        binsize isa Int || error("Bin factor $binsize is not an Int.")
        xsize, ysize = round.(Int, Makie.widths(pxarea) ./ binsize)
        has_changed = Base.resize!(canvas, (xsize, ysize))
        has_changed = has_changed || change_op!(canvas, op)
        lims64 = Rect2{Float64}(lims)
        if canvas.bounds != lims64
            has_changed = true
            canvas.bounds = lims64
        end
        has_changed = has_changed || isnothing(last)
        return has_changed ? (canvas,) : nothing
    end
end

function Makie.plot!(p::DataShader{<:Tuple{<:AbstractVector{<:Point}}})
    scene = parent_scene(p)
    add_axis_limits!(p)
    add_input!(p.attributes, :pixel_area, scene.viewport)
    canvas_computation!(p)

    register_computation!(p, [:points, :point_transform], [:data_limits]) do (points, f), _, _
        return (fast_bb(points, f),)
    end

    register_computation!(p, [:canvas, :points, :point_transform, :method, :colorrange], [:canvas_with_aggregation, :raw_colorrange]) do (canvas, points, f, method, crange), changed, _
        Aggregation.aggregate!(canvas, points; point_transform = f, method = method)
        if crange isa Automatic
            cr = Vec2f(distinct_extrema_nan(canvas.data_extrema))
        else
            cr = Vec2f(crange)
        end
        return (canvas, cr)
    end
    image!(
        p, p.canvas_with_aggregation, p.operation, p.local_operation;
        interpolate = p.interpolate,
        generic_plot_attributes(p)...,
        colormap_attributes(p)...
    )
    return p
end


function aggregate_categories!(canvases, categories; method = AggThreads())
    for (k, canvas) in canvases
        points = categories[k]
        Aggregation.aggregate!(canvas, points; method = method)
    end
    return
end

Makie.convert_arguments(::Type{<:DataShader}, x::Dict{String, Vector{<:Point2}}) = (x,)

function Makie.convert_arguments(::Type{<:DataShader}, groups::AbstractVector, points::AbstractVector{<:Point2})
    if length(groups) != length(points)
        error("Each point needs a group. Length $(length(groups)) != $(length(points))")
    end
    categories = Dict{String, Vector{Point2f}}()
    for (g, p) in zip(groups, points)
        gpoints = get!(() -> Point2f[], categories, string(g))
        push!(gpoints, p)
    end
    return (categories,)
end

function Makie.plot!(p::DataShader{<:Tuple{Dict{String, Vector{Point{2, Float32}}}}})
    scene = parent_scene(p)
    add_axis_limits!(p)
    add_input!(p.attributes, :pixel_area, scene.viewport)
    canvas_computation!(p)
    register_computation!(p, [:points, :point_transform], [:data_limits]) do (categories, f), _, _
        rects = map(points -> fast_bb(points, f), values(categories))
        return (reduce(union, rects),)
    end
    categories = p.points[]
    canvas = p.canvas[]
    canvases = Dict(
        k => Canvas(canvas.bounds; resolution = canvas.resolution, op = AggCount{Float32}())
            for (k, v) in categories
    )

    register_computation!(p, [:canvas, :points], [:canvas_with_aggregation, :total_value]) do (canvas, cats), _, _
        for (k, c) in canvases
            Base.resize!(c, canvas.resolution)
            c.bounds = canvas.bounds
        end
        aggregate_categories!(canvases, cats; method = p.method[])
        total_value = Float32(maximum(sum(map(x -> x.pixelbuffer, values(canvases)))))
        return (canvases, total_value)
    end
    # sorted, so that colors, draw order and legend entries don't depend on the
    # hash order of the category dict
    category_names = sort!(collect(keys(categories)))
    palette = categorical_colors(Makie.wong_colors(), length(category_names), true)
    colors = Dict(zip(category_names, palette))
    p._categories = [k => colors[k] for k in category_names]
    op = lift(total -> (x -> log10(x + 1) / log10(total + 1)), p, p.total_value)

    for (i, k) in enumerate(category_names)
        canvas_key = Symbol(:category_canvas_, i)
        map!(cs -> cs[k], p, :canvas_with_aggregation, canvas_key)
        canv = p[canvas_key]
        color = colors[k]
        cmap = [(color, 0.0), (color, 1.0)]
        image!(p, canv, identity, op; colorrange = Vec2f(0, 1), colormap = cmap)
    end
    return p
end

data_limits(p::DataShader)::Rect3d = p.data_limits[]
boundingbox(p::DataShader, space::Symbol = :data)::Rect3d = apply_transform_and_model(p, p.data_limits[])

function convert_arguments(P::Type{<:Union{MeshScatter, Image, Surface, Contour, Contour3d}}, canvas::Canvas, operation = automatic, local_operation = identity)
    pixel = Aggregation.get_aggregation(canvas; operation = operation, local_operation = local_operation)
    (xmin, ymin), (xmax, ymax) = extrema(canvas.bounds)
    return convert_arguments(P, xmin .. xmax, ymin .. ymax, pixel)
end

# TODO improve color legend API, to not need a fake plot like this
struct FakePlot <: AbstractPlot{Poly}
    attributes::Attributes
end
Base.getindex(x::FakePlot, key::Symbol) = getindex(getfield(x, :attributes), key)

function get_plots(plot::DataShader)
    return map(plot._categories[]) do (name, color)
        return FakePlot(Attributes(; plot = plot, label = name, color = color))
    end
end

function legendelements(plot::FakePlot, legend)
    return [PolyElement(; plots = plot.attributes.plot[], color = plot.attributes.color, strokecolor = legend.polystrokecolor, strokewidth = legend.polystrokewidth)]
end

# Sadly we must define the colorbar here and can't use the default fallback,
# Since the Image plot will only see the scaled data, and since its hard to make Colorbar support the equalize_histogram
# transform, we just create the colorbar form the raw data.
# TODO, should we merge the local/global op with colorscale?
function extract_colormap(plot::DataShader)
    color = lift(x -> x.pixelbuffer, plot, plot.canvas)
    attributes = [:colormap, :raw_colorrange, :colorscale, :alpha, :highclip, :lowclip, :nan_color]
    return ColorMapping(color[], color, map(k -> getindex(plot, k), attributes)...)
end

function xy_to_rect(x, y)
    xmin, xmax = extrema(x)
    ymin, ymax = extrema(y)
    return Rect2f(xmin, ymin, xmax - xmin, ymax - ymin)
end

"""
    Resampler(matrix; max_resolution=automatic, method=FastInterpolations.LinearInterp(), update_while_button_pressed=false, lowres_background=true)

Creates a resampling type which can be used with `heatmap`, to display large images/heatmaps.
Passed can be any array that supports `array(x_inds, y_inds)` (the resampling interface).
With linear axes, it is called as `array(::LinRange, ::LinRange)`.
When plotting on scaled axes (e.g. `xscale = log10`), it is instead called with non-uniformly spaced
sample positions of the form `array(::AbstractVector, ::AbstractVector)`.
If the array doesn't support `array(::LinRange, ::LinRange)`, it is wrapped in an interpolation object built
from `method`, which may be a `FastInterpolations` method (the default) or an `Interpolations` degree.
* `max_resolution` can be set to `automatic` to use the full resolution of the screen, or a tuple/integer of the desired resolution.
* `method` is the interpolation method used, defaulting to `FastInterpolations.LinearInterp()`.
* `update_while_button_pressed` will update the heatmap while a mouse button is pressed, useful for zooming/panning. Set it to false for e.g. WGLMakie to avoid updating while dragging.
* `lowres_background` will always show a low resolution background while the high resolution image is being calculated.
When plotting, `x` and `y` are typically omitted. To control the absolute coordinates, they can be given as
2-tuples, intervals or `EndPoints`, e.g. `heatmap((xmin, xmax), (ymin, ymax), Resampler(data))`.
As for `heatmap`, they refer to the centers of the first and last cells.
"""
struct Resampler{T <: AbstractMatrix{<:Union{Real, Colorant}}}
    data::T
    max_resolution::Union{Automatic, Tuple{Int, Int}}
    update_while_button_pressed::Bool
    lowres_background::Bool
end

function Base.:(==)(a::Resampler, b::Resampler)
    return a.data == b.data && a.max_resolution == b.max_resolution &&
        a.update_while_button_pressed == b.update_while_button_pressed &&
        a.lowres_background == b.lowres_background
end

using Interpolations: Interpolations
using ImageBase: ImageBase
using FastInterpolations: FastInterpolations

_to_resolution(::Automatic) = automatic
_to_resolution(x::Tuple{Int, Int}) = x
_to_resolution(x::Int) = (x, x)
_to_resolution(x) = error("Resolution must be automatic, a tuple or integer, got $x")

function Resampler(resampler::Resampler, new_data)
    return Resampler(
        new_data, resampler.max_resolution,
        resampler.update_while_button_pressed,
        resampler.lowres_background
    )
end

# FastInterpolations-backed `AbstractMatrix` payload: the data plus a persistent interpolant, built
# once. Used both as a `Resampler` payload and as a `Pyramid` level.
struct FastInterpolant{T, D <: AbstractMatrix{T}, I} <: AbstractMatrix{T}
    data::D
    itp::I
end

# Built over axes `axs` (its own for a `Resampler` payload, the original image's for a `Pyramid` level).
function FastInterpolant(axs, data::AbstractMatrix{T}, method::FastInterpolations.AbstractInterpMethod) where {T}
    # InBounds: resample_image / Pyramid never query outside the axes.
    itp = FastInterpolations.interp(axs, data; method = method, extrap = FastInterpolations.InBounds())
    return FastInterpolant{T, typeof(data), typeof(itp)}(data, itp)
end

Base.size(r::FastInterpolant) = size(r.data)
Base.getindex(r::FastInterpolant, i::Int, j::Int) = r.data[i, j]

function (r::FastInterpolant)(xrange::AbstractVector, yrange::AbstractVector)
    return r.itp(FastInterpolations.GriddedQuery(xrange, yrange))
end

function Resampler(
        data;
        max_resolution = automatic,
        method = FastInterpolations.LinearInterp(),
        update_while_button_pressed = false,
        lowres_background = true,
        resolution = nothing
    )
    if resolution !== nothing
        @warn "Resampler(data; resolution=...) got renamed to max_resolution, please update your code"
        max_resolution = resolution
    end
    # Our interpolation interface is to do matrix(linrange, linrange)
    # There doesn't seem to be an official trait for this,
    # so we fall back to just check if this method applies:
    # The type of LinRange has changed since Julia 1.6, so we need to construct it and use that
    lr = LinRange(0, 1, 10)
    res = _to_resolution(max_resolution)
    if applicable(data, lr, lr)
        return Resampler(data, res, update_while_button_pressed, lowres_background)
    elseif method isa FastInterpolations.AbstractInterpMethod
        # FastInterpolations backend (the default).
        dataf32 = el32convert(data)
        return Resampler(FastInterpolant(axes(dataf32), dataf32, method), res, update_while_button_pressed, lowres_background)
    else
        # Opt-in Interpolations backend (an `Interpolations` degree).
        dataf32 = el32convert(data)
        ET = eltype(dataf32)
        # Interpolations happily converts to Float64 here, but that's not desirable for e.g. RGB{N0f8}, or Float32 data
        # Since we expect these arrays to be huge, this is no laughing matter ;)
        interp = Interpolations.interpolate(eltype(ET), ET, data, Interpolations.BSpline(method))
        return Resampler(interp, res, update_while_button_pressed, lowres_background)
    end
end

const HeatmapShader = Heatmap{<:Tuple{EndPoints{Float32}, EndPoints{Float32}, <:Resampler}}
const ImageShader = Image{<:Tuple{EndPoints{Float32}, EndPoints{Float32}, <:Resampler}}

# The things we need to do, to allow the atomic Heatmap plot type to be overloaded as a recipe
struct HeatmapShaderConversion <: ConversionTrait end

conversion_trait(::Type{<:Image}, x, y, ::Resampler) = HeatmapShaderConversion()
conversion_trait(::Type{<:Heatmap}, x, y, ::Resampler) = HeatmapShaderConversion()
conversion_trait(::Type{<:Image}, ::Resampler) = HeatmapShaderConversion()
conversion_trait(::Type{<:Heatmap}, ::Resampler) = HeatmapShaderConversion()

function types_for_plot_arguments(::Type{<:Union{Image, Heatmap}}, ::HeatmapShaderConversion)
    return Tuple{EndPoints{Float32}, EndPoints{Float32}, <:Resampler}
end

function data_limits(p::Union{HeatmapShader, ImageShader})
    return Rect3d(p.data_limits[])
end

function boundingbox(p::Union{HeatmapShader, ImageShader}, space::Symbol = :data)
    return apply_transform_and_model(p, data_limits(p))
end

calculated_attributes!(::Type{Image}, ::ImageShader) = nothing
calculated_attributes!(::Type{Heatmap}, ::HeatmapShader) = nothing

extract_colormap_recursive(plot::ImageShader) = extract_colormap_recursive(plot.plots[1])
extract_colormap_recursive(plot::HeatmapShader) = extract_colormap_recursive(plot.plots[1])


function resample_image(x, y, image, max_resolution, limits, transform_func)
    # extent of the image in data coordinates (same as limits)
    xmin, xmax = x
    ymin, ymax = y
    data_rect = Rect2f(xmin, ymin, xmax - xmin, ymax - ymin)
    visible_rect = GeometryBasics.intersect(data_rect, limits)
    vmini = minimum(visible_rect)
    vw = widths(visible_rect)
    if !(visible_rect in data_rect) || any(w -> w <= 0, vw)
        return nothing
    end

    # (xmin, ymin), (xmax, ymax)
    ranges = minmax.(vmini, vmini .+ vw)
    # scaling from data coordinates to indices
    data_min = (xmin, ymin)
    data_width = (xmax - xmin, ymax - ymin)
    imgsize = size(image)
    x_index_range, y_index_range = ntuple(2) do i
        nrange = ranges[i]
        si = imgsize[i]
        indices = ((nrange .- data_min[i]) ./ data_width[i]) .* (si .- 1) .+ 1
        resolution = max(2, round(Int, indices[2] - indices[1]))
        len = min(resolution, max_resolution[i])
        return LinRange(max(1, indices[1]), min(indices[2], si), len)
    end
    if isempty(x_index_range) || isempty(y_index_range)
        return nothing
    end
    xtf, ytf = transform_func
    # Without axis scaling, image(...) is called with LinRange{Float32} indices as before.
    # With at least one scaled axis, both axes use Vector{Float32} indices. Keeping Float32
    # (rather than Float64) generally makes the interpolator return the same element type in
    # both branches. Callables that only support (::LinRange, ::LinRange), like Pyramid, error
    # on scaled axes.
    if xtf === identity && ytf === identity
        interpolated = image(x_index_range::LinRange{Float32}, y_index_range::LinRange{Float32})
    else
        xinds = _scaled_indices(xtf, x_index_range, ranges[1], data_min[1], data_width[1], imgsize[1])
        yinds = _scaled_indices(ytf, y_index_range, ranges[2], data_min[2], data_width[2], imgsize[2])
        interpolated = image(xinds::Vector{Float32}, yinds::Vector{Float32})
    end
    return EndPoints{Float32}(ranges[1]), EndPoints{Float32}(ranges[2]), interpolated
end

function _scaled_indices(tf, index_range, nrange, data_min, data_width, si)::Vector{Float32}
    tf === identity && return index_range
    # `image` places its pixels uniformly in *transformed* space, so we pick data
    # coordinates that are evenly spaced after applying the axis transform and only
    # then convert them to (fractional) indices.
    # Float64 to avoid quantizing the sample positions for data far from 0 (limits are Float32).
    # Converting back to Float32 is safe once we are in (small) index space.
    tlo, thi = apply_transform(tf, Float64(nrange[1])), apply_transform(tf, Float64(nrange[2]))
    data_coords = apply_transform(inverse_transform(tf), LinRange(tlo, thi, length(index_range)))
    indices = ((data_coords .- data_min) ./ data_width) .* (si - 1) .+ 1
    # prevent oob due to rounding
    return clamp.(indices, 1, si)
end

function convert_arguments(::Type{<:Union{Image, Heatmap}}, image::Resampler)
    x, y, _ = convert_arguments(Heatmap, image.data)
    return (x, y, image)
end

function convert_arguments(::Type{<:Union{Image, Heatmap}}, x, y, image::Resampler)
    x, y, _ = convert_arguments(Heatmap, x, y, image.data)
    x = to_endpoints_with_range(x, "x", HeatmapShaderConversion)
    y = to_endpoints_with_range(y, "y", HeatmapShaderConversion)
    return (EndPoints{Float32}(x.data...), EndPoints{Float32}(y.data...), image)
end

function empty_channel!(channel::Channel)
    return lock(channel.cond_take) do
        while !isempty(channel)
            take!(channel)
        end
    end
end


function calculate_colorrange(img, crange)
    if eltype(img) <: Number
        if crange isa Automatic
            return Vec2f(nan_extrema(img))
        else
            return Vec2f(crange)
        end
    else
        return automatic # Matrix{<:Colorant}
    end
end

function Makie.plot!(p::Union{HeatmapShader, ImageShader})
    scene = Makie.parent_scene(p)
    events = scene.events
    add_axis_limits!(p)
    slow_limits = Observable(Rect2f())
    onany(p, p.axis_limits, events.mousebutton, events.keyboardbutton) do lims, mbs, kbs
        update_while_pressed = p.image[].update_while_button_pressed
        no_mbutton = isempty(events.mousebuttonstate)
        no_kbutton = isempty(events.keyboardstate)
        last_lims = slow_limits[]
        if update_while_pressed || (no_mbutton && no_kbutton)
            # instead of ignore_equal_values=true (uses ==),
            # we check with isapprox to not update when there are very small changes
            if !(minimum(lims) ≈ minimum(last_lims) && widths(lims) ≈ widths(last_lims))
                slow_limits[] = lims
            end
        end
        return
    end
    add_input!(p.attributes, :slow_limits, slow_limits)

    map!(p.attributes, :resolution, :max_resolution) do resolution
        resampler = p.image[]
        res = resampler.max_resolution isa Automatic ? resolution : resampler.max_resolution
        return round.(Int, max.(res, 512)) # Not sure why, but viewport can become (1, 1)
    end

    map!(xy_to_rect, p.attributes, [:x, :y], :data_limits)


    T = eltype(p.image[].data) <: Colors.Colorant ? RGB{Float32} : Float32
    map!(
        p.attributes,
        [:image, :x, :y, :max_resolution, :data_limits, :colorrange, :transform_func],
        [:x_endpoints, :y_endpoints, :overview_image, :computed_colorrange]
    ) do image, x, y, max_resolution, image_area, crange, transform_func
        x, y, img = resample_image(x, y, image.data, max_resolution, image_area, transform_func)
        cr = calculate_colorrange(img, crange)
        if image.lowres_background
            val = cr isa Vec2 ? mean(cr) : 0.0f0 # TODO color mean?
            _img = [T(val) for _ in 1:1, _ in 1:1]
        else
            _img = img
        end
        return x, y, _img, cr
    end

    ComputePipeline.map!(
        p.attributes,
        [:image, :x, :y, :max_resolution, :slow_limits, :transform_func],
        [:lx_endpoints, :ly_endpoints, :limit_image, :l_visible],
        init = (p.x[], p.y[], fill(zero(T), 2, 2), false)
    ) do image, x, y, max_resolution, limits, transform_func
        xe_ye_oimg = resample_image(x, y, image.data, max_resolution, limits, transform_func)
        isnothing(xe_ye_oimg) && return nothing
        return (xe_ye_oimg..., true)
    end

    # Create an overview image that gets shown behind, so we always see the "big picture"
    # In case updating the detailed view takes longer
    lp = image!(
        p, p.attributes,
        p.x, p.y, p.overview_image;
        interpolate = p.interpolate, colorrange = p.computed_colorrange,
        visible = p.background_visible, fxaa = false
    )
    translate!(lp, 0, 0, -1)

    image!(
        p, p.attributes,
        p.lx_endpoints, p.ly_endpoints, p.limit_image;
        interpolate = p.interpolate, colorrange = p.computed_colorrange,
        visible = p.l_visible, fxaa = false
    )

    return p
end

struct Pyramid{T, M <: AbstractMatrix{T}} <: AbstractMatrix{T}
    data::Vector{M}
end

# One pyramid level over axes `axs`, dispatched on `mode`: a `FastInterpolations` method (default)
# → `FastInterpolant`, or an `Interpolations` degree → a `Gridded` interpolation. Both are
# AbstractMatrix payloads queried via `level(xrange, yrange)`.
function pyramid_level(ET::Type, axs, resized, mode)
    return Interpolations.interpolate(eltype(ET), ET, axs, resized, Interpolations.Gridded(mode))
end
function pyramid_level(::Type, axs, resized::AbstractMatrix, mode::FastInterpolations.AbstractInterpMethod)
    return FastInterpolant(axs, resized, mode)
end

function Pyramid(data::AbstractMatrix; min_resolution = 1024, mode = FastInterpolations.LinearInterp())
    ranges(d) = (LinRange(1, size(data, 1), size(d, 1)), LinRange(1, size(data, 2), size(d, 2)))
    ET = ImageBase.restrict_eltype(first(data))
    resized = convert(Matrix{ET}, data)
    pyramid = [pyramid_level(ET, ranges(resized), resized, mode)]
    while any(x -> x > min_resolution, size(resized))
        resized = ImageBase.restrict(resized)
        push!(pyramid, pyramid_level(ET, ranges(resized), resized, mode))
    end
    return Pyramid(pyramid)
end

function (p::Pyramid)(x::LinRange, y::LinRange)
    xystep = step.((x, y))
    maxsize = size(p.data[1])
    val, idx = findmin(p.data) do data
        steps = step.(LinRange.(1, maxsize, size(data)))
        return norm(xystep .- steps)
    end
    level = p.data[idx]
    return level(x, y)
end

function Base.size(p::Pyramid)
    return size(p.data[1])
end
function Base.show(io::IO, ::MIME"text/plain", p::Pyramid)
    return show(io, p)
end
function Base.show(io::IO, p::Pyramid)
    return println(io, "Pyramid with levels: $(size.(p.data))")
end

export Resampler
