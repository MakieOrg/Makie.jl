const histogram_plot_types = (BarPlot, Heatmap, Voxels)

function convert_arguments(P::Type{<:AbstractPlot}, h::StatsBase.Histogram{<:Any, N}) where {N}
    ptype = plottype(P, histogram_plot_types[N])

    if N == 1
        widths = diff(h.edges[1])
        xs = h.edges[1][1:(end - 1)] .+ 0.5 .* widths
        return to_plotspec(ptype, (xs, h.weights); width = widths, gap = 0)
    elseif N == 2
        return to_plotspec(ptype, (h.edges..., h.weights))
    else # N == 3
        for i in 1:3
            length(h.edges[i]) > 1 || error("Dimension $(('x', 'y', 'z')[i]) needs at least 2 edges.")
            width = h.edges[i][2] - h.edges[i][1]
            if !all(≈(width), diff(h.edges[i]))
                error("3D Histograms must currently use uniform bin sizes for each dimension. Found sizes: $(diff(h.edges[i])) for $(('x', 'y', 'z')[i]).")
            end
        end
        return to_plotspec(ptype, (map(extrema, h.edges)..., h.weights))
    end
end
function convert_arguments(P::Type{Stairs}, h::StatsBase.Histogram{<:Any, 1})
    # Adding phantomedges, mapping 0 to eps() (for log-scale)
    xs = Float64.(h.edges[1])
    push!(xs, xs[end])
    ys = map(h.weights) do y
        y == 0 ? eps(Float64) : Float64(y)
    end
    pushfirst!(ys, eps())
    push!(ys, eps())
    return convert_arguments(P, xs, ys)
end

function _hist_center_weights(values, edges, normalization, scale_to, wgts)
    isempty(edges) && return float(eltype(edges))[], Float64[]
    w = wgts === automatic ? () : (StatsBase.weights(wgts),)
    h = StatsBase.fit(StatsBase.Histogram, values, w..., edges)
    h_norm = StatsBase.normalize(h; mode = normalization)
    weights = h_norm.weights
    centers = edges[1:(end - 1)] .+ (diff(edges) ./ 2)
    if scale_to === :flip
        weights .= -weights
    elseif !isnothing(scale_to)
        max = maximum(weights)
        weights .= weights ./ max .* scale_to
    end
    return centers, weights
end

"""
Plot a step histogram which shows the outline of the histogram.

## Arguments

* `values::AbstractVector{<:Real}` is the data to be histogrammed.
"""
@recipe StepHist (values::RealVector,) begin
    documented_attributes(Stairs)...

    """
    Sets the number of bins if set to an integer or the edges of bins if set to
    an sorted collection of real numbers.
    """
    bins = 15 # Int or iterable of edges
    """
    Sets the normalization applied to the histogram. Possible values are:

    * `:pdf`: Normalize by sum of weights and bin sizes. Resulting histogram
      has norm 1 and represents a probability density function.
    * `:density`: Normalize by bin sizes only. Resulting histogram represents
      count density of input and does not have norm 1. Will not modify the
      histogram if it already represents a density (`h.isdensity == 1`).
    * `:probability`: Normalize by sum of weights only. Resulting histogram
      represents the fraction of probability mass for each bin and does not have
      norm 1.
    * `:none`: Do not normalize.
    """
    normalization = :none
    "Sets optional statistical weights."
    weights = automatic
    "Scales the histogram by a common factor such that the largest bin reaches the given value."
    scale_to = nothing
end

argument_dims(::Type{<:StepHist}, vals) = (1,)

function plot!(plot::StepHist)

    map!(pick_hist_edges, plot, [:values, :bins], :edges)

    map!(plot, [:values, :edges, :normalization, :scale_to, :weights], :points) do values, edges, normalization, scale_to, wgts
        isempty(edges) && return Point2d[]
        _, weights = _hist_center_weights(values, edges, normalization, scale_to, wgts)
        phantomedge = edges[end] # to bring step back to baseline
        edges = vcat(edges, phantomedge)
        z = zero(eltype(weights))
        heights = vcat(z, weights, z)
        return Point2.(edges, heights)
    end

    map!(plot, [:points, :color], :computed_colors) do points, color
        return color === :values ? last.(points) : color
    end

    stairs!(plot, Attributes(plot), plot.points; color = plot.computed_colors)
    return plot
end

"""
Plot a histogram which draws bars whose height corresponds to the number of values that fall into certain ranges.

## Arguments

* `values::AbstractVector{<:Real}` is the data to be histogrammed.
"""
@recipe Hist (values::Union{RealVector, Vector{<:RealVector}},) begin
    """
    Sets the number of bins if set to an integer or the edges of bins if set to
    an sorted collection of real numbers.
    """
    bins = 15
    """
    Sets the normalization applied to the histogram. Possible values are:

    *  `:pdf`: Normalize by sum of weights and bin sizes. Resulting histogram
       has norm 1 and represents a probability density function.
    * `:density`: Normalize by bin sizes only. Resulting histogram represents
       count density of input and does not have norm 1. Will not modify the
       histogram if it already represents a density (`h.isdensity == 1`).
    * `:probability`: Normalize by sum of weights only. Resulting histogram
       represents the fraction of probability mass for each bin and does not have
       norm 1.
    *  `:none`: Do not normalize.
    """
    normalization = :none
    "Sets optional statistical weights."
    weights = automatic
    """
    Scales the histogram by a common factor such that the largest bin reaches the
    given value. This can also be set to `:flip` to flip the direction of histogram
    bars without scaling them.
    """
    scale_to = nothing

    filtered_attributes(
        BarPlot, exclude = (
            :width,
            :color_over_background, :color_over_bar, # renamed here :(
        )
    )...
    "Sets the gap between bars relative to their width. The new width is `w * (1 - gap)`."
    gap = 0
    "Sets the color of labels that are drawn outside of bars. Defaults to `label_color`"
    over_background_color = automatic
    "Sets the color of labels that are drawn inside of/over bars. Defaults to `label_color`"
    over_bar_color = automatic
    """
    Sets the color of histogram bars.
    Can be a single color, `:values` to use the bar heights as values for colormapping,
    `:stack` or `:dodge` to use the stack/dodge integers as values for colormapping,
    or a vector of colors indexed by stack or dodge (whichever is defined).
    """
    color = @inherit patchcolor
end

function attribute_groups(::Type{<:Hist})
    groups = attribute_groups(BarPlot)
    idx = findfirst(entry -> entry[1] == "Label Attributes", groups)
    group = groups[idx][2]
    push!(group, :over_background_color, :over_bar_color)
    return groups
end

argument_dim_kwargs(::Type{<:Hist}) = (:direction,)
argument_dims(::Type{<:Hist}, vals; direction) = (ifelse(direction === :y, 1, 2),)

_no_edges(::Type) = 1.0:0.0
_no_edges(::Type{T}) where {T <: Real} = one(float(T)):zero(float(T))

function pick_hist_edges(vals, bins)
    if bins isa Int
        isempty(vals) && return _no_edges(eltype(vals))
        mi, ma = float.(extrema_nan(Iterators.flatten(vals)))
        if mi == ma
            half = oftype(mi, 0.5)
            return (mi - half):(ma + half)
        end
        # hist is right-open, so to include the upper data point, make the last bin a tiny bit bigger
        ma = nextfloat(ma)
        return range(mi, ma, length = bins + 1)
    else
        if !issorted(bins)
            error("Histogram bins are not sorted: $bins")
        end
        return bins
    end
end

function plot!(plot::Hist)

    map!(pick_hist_edges, plot, [:values, :bins], :edges)

    map!(plot, [:stack, :dodge], [:groupmap, :groups]) do stack, dodge
        if (stack === automatic) && (dodge === automatic)
            return nothing, nothing
        else
            stack = stack === automatic ? fill(1, length(dodge)) : stack
            dodge = dodge === automatic ? fill(1, length(stack)) : dodge

            groupmap = Dict{Tuple{Int, Int}, Int}()
            groups = Vector{UInt32}[]
            for (i, stack_dodge) in enumerate(zip(stack, dodge))
                if haskey(groupmap, stack_dodge)
                    group = groupmap[stack_dodge]
                else
                    group = length(groupmap) + 1
                    groupmap[stack_dodge] = group
                    push!(groups, UInt32[])
                end
                push!(groups[group], i)
            end
            inv_groupmap = Vector{Tuple{Int, Int}}(undef, length(groupmap))
            foreach(kv -> inv_groupmap[kv[2]] = kv[1], groupmap)
            return inv_groupmap, groups
        end
    end

    map!(
        plot,
        [:values, :edges, :normalization, :scale_to, :weights, :groups],
        [:points, :grouplengths]
    ) do values, edges, normalization, scale_to, wgts, groups
        get_group(x, idx, range) = x
        get_group(x::AbstractVector{<:AbstractVector}, group, indices) = x[group]
        get_group(x::AbstractVector, group, indices) = view(x, indices)

        if isnothing(groups) # ungrouped data
            centers, weights = _hist_center_weights(values, edges, normalization, scale_to, wgts)
            return Point2.(centers, weights), nothing
        else
            points = Point2d[]
            grouplengths = Vector{Int}(undef, length(groups))
            for (group, indices) in enumerate(groups)
                vals = get_group(values, group, indices)
                ws = get_group(wgts, group, indices)
                centers, weights = _hist_center_weights(vals, edges, normalization, scale_to, ws)
                # Without filtering 0-height bars draw outlines when stroke is set
                # With filtering we can't set color per bin
                # ps = [Point2d(x, y) for (x, y) in zip(centers, weights) if y > 0]
                ps = [Point2d(x, y) for (x, y) in zip(centers, weights)]
                append!(points, ps)
                grouplengths[group] = length(ps)
            end
            return points, grouplengths
        end
    end

    map!(plot, [:groupmap, :grouplengths], [:bar_stack, :bar_dodge]) do groupmap, lengths
        if isnothing(groupmap)
            return automatic, automatic
        else
            stack = Int[]
            dodge = Int[]
            for (N, (stack_val, dodge_val)) in zip(lengths, groupmap)
                append!(stack, fill(stack_val, N))
                append!(dodge, fill(dodge_val, N))
            end
            return stack, dodge
        end
    end

    map!(plot, [:grouplengths, :edges], :widths) do grouplengths, edges
        widths = diff(edges)

        # empty input compat || no stacking/dodging
        if isempty(widths) || isnothing(grouplengths)
            return widths
        end

        # Without filtering each group is the same size, with one element/position
        # per bin. To allow widths to work with stack/dodge groups, we just need
        # to copy the widths for each group.
        # With filtering we'd need to match the correct widths and positions
        N = first(grouplengths)
        resize!(widths, length(grouplengths) * N)
        for i in 1:(length(grouplengths) - 1)
            @views copyto!(widths[(N * i + 1):(N * (i + 1))], widths[1:N])
        end
        return widths
    end

    map!(plot, [:points, :color, :groupmap, :grouplengths], :computed_colors) do points, color, groupmap, lengths
        if color === :values
            return last.(points)
        elseif color === :stack
            return [stack for (i, (stack, dodge)) in enumerate(groupmap) for _ in 1:lengths[i]]
        elseif color === :dodge
            return [dodge for (i, (stack, dodge)) in enumerate(groupmap) for _ in 1:lengths[i]]
        elseif (color isa AbstractVector) && !isnothing(lengths) && (length(color) == length(groupmap))
            # assume either stack or dodge is given and there is one color per stack/dodge index
            groups = [max(stack, dodge) for (stack, dodge) in groupmap]
            return [color[group] for (i, group) in enumerate(groups) for _ in 1:lengths[i]]
        else
            return color
        end
    end

    map!(plot, :bar_labels, :computed_bar_labels) do x
        return x === :values ? :y : x
    end

    # plot the values, not the observables, to be in control of updating
    barplot!(
        plot, Attributes(plot), plot.points; width = plot.widths,
        bar_labels = plot.computed_bar_labels, color = plot.computed_colors,
        stack = plot.bar_stack, dodge = plot.bar_dodge
    )

    return plot
end
