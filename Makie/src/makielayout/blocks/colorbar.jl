function colorbar_check(keys, kwargs_keys)
    for key in keys
        if key in kwargs_keys
            error("You should not pass the `$key` attribute to the colorbar when constructing it using an existing plot object. This attribute is copied from the plot object, and setting it from the colorbar will make the plot object and the colorbar go out of sync.")
        end
    end
    return
end

"""
    extract_colormap(plot)

This function extracts plot attributes relevant for constructing a `Colorbar`.
It is meant to be extended for recipes with multiple child plots and when the
recipe handles colormapping by itself.

In the first case
`Makie.extract_colormap(plot::MyPlot) = Makie.extract_colormap(plot.plots[...])`
should simply select a child plot that contains the relevant colormapping
information.

For the second case a `Dict{Symbol, Any}` containing the relevant colormapping
attributes. These may include:
- `:colormap`: The colormap of the plot.
- `:color` or `dim_converted`: The color values that the colormap applies to,
    either before color dim conversion apply (color) or after (dim_converted).
- `:colorrange`: The colorrange of the plot, i.e. the extrema of `color`.
- `:colorscale`: The colorscale of plot.
- `:lowclip`: The lowclip of the plot.
- `:highclip`: The highclip of the plot.
- `:color_dim_convert`: The color dim convert of the plot.

If the returned dict is incomplete a parent plot may add missing attributes to
it. This may lead to Colorbar attributes not being synchronized with the
visuals of the plot, so a complete set of attributes is preferred. Note that
this is not relevant for `color_dim_convert` as it only appears when it is used.

To simplify this `Makie.add_default_colorbar_attributes!(dict, plot)` can be
used to fill out attributes that use the default names. (I.e. the names listed
as keys above.) Alternatively `Makie._extract_colormap(plot)` can be implemented
with an incomplete set of attributes instead of `extract_colormap()`. The default
`Makie.extract_colormap` method will then add the remaining defaults.

Note that attributes can also be set to constant values (as opposed to compute
nodes from `plot.attribute`). For example, adding `attr[:colorscale] = identity`
will prevent parent plot attributes getting connected. `Colorbar.colorscale`
will then be initialized with `identity` and remain as a changeable input.
"""
extract_colormap

# Example stairs:
# extract_colormap(plot)                     # 1. dispatch to _extract_colormap
#   _extract_colormap(plot)                  # 2. check and do step down to child plots
#       extract_colormap(plot.plots[1])      # 3. dispatch to _extract_colormap()
#           _extract_colormap(plot.plots[1]) # 4. add specialized inputs (none for lines)
#       extract_colormap(plot.plots[1])      # 5. Add missing default attributes (all)
# extract_colormap(plot)                     # 6. Add missing default attributes (none)
function extract_colormap(@nospecialize(plot::AbstractPlot))
    return add_default_colorbar_attributes(_extract_colormap(plot), plot)
end

struct MissingColormapError <: Exception
    message::String
end

Base.showerror(io::IO, err::MissingColormapError) = print(io, err.message)

function _extract_colormap(@nospecialize(plot::AbstractPlot))
    if isempty(plot.plots)
        throw(
            MissingColormapError(
                "$plot seems to be a native plot (no children) but does not " *
                    "implement an `extract_colormap` method."
            )
        )
    elseif length(plot.plots) != 1
        throw(
            MissingColormapError(
                "Plots with multiple child plots must implement a method " *
                    "`extract_colormap(plot::$(plotsym(typeof(plot)))) = extract_colormap(plot.plots[...])`" *
                    " to identify the sub plot from which colormap information should be extracted."
            )
        )
    end
    return extract_colormap(only(plot.plots))
end

# Primitive Plots (recursion endpoints)
_extract_colormap(@nospecialize(::ComputePlots)) = Dict{Symbol, Any}()
_extract_colormap(@nospecialize(plot::Voxels)) = Dict{Symbol, Any}(:color => plot.chunk, :colorrange => plot.value_limits)

# Recipe Overwrites

# Use _extract_colormap to autocomplete attributes
function _extract_colormap(@nospecialize(plot::Arrows2D))
    map!(plot, [:tailcolor, :shaftcolor, :tipcolor, :color], :raw_merged_color) do a, b, c, d
        return [default_automatic(a, d); default_automatic(b, d); default_automatic(c, d)]
    end
    return Dict{Symbol, Any}(:color => plot.raw_merged_color)
end

# Step downs can be either method
function extract_colormap(@nospecialize(plot::VolumeSlices))
    attr = extract_colormap(plot.plots[1]) # complete set
    attr[:color] = plot[4] # replace view with full data
    return attr
end
extract_colormap(plot::StreamPlot) = extract_colormap(plot.plots[1])
extract_colormap(plot::Spy) = extract_colormap(plot.plots[1])
extract_colormap(plot::Dendrogram) = extract_colormap(plot.plots[1])
extract_colormap(plot::Density) = extract_colormap(plot.plots[1])
extract_colormap(plot::ScatterLines) = extract_colormap(plot.plots[1])
extract_colormap(plot::Band) = extract_colormap(plot.plots[1])
extract_colormap(plot::BarPlot) = extract_colormap(plot.plots[1])
extract_colormap(plot::Poly) = extract_colormap(plot.plots[1])
extract_colormap(plot::Errorbars) = extract_colormap(plot.plots[1])
extract_colormap(plot::Rangebars) = extract_colormap(plot.plots[1])
extract_colormap(plot::BoxPlot) = extract_colormap(plot.plots[3])
extract_colormap(plot::CrossBar) = extract_colormap(plot.plots[1])

# Autocomplete the result of this
function _extract_colormap(plot::Voronoiplot)
    if plot.plots[1] isa Voronoiplot
        return extract_colormap(plot.plots[1]) # child should be completed
    else
        return Dict{Symbol, Any}(:color => plot.color)
    end
end

function _extract_colormap(plot::Union{Contourf, Tricontourf})
    map!(inverse_transform, plot, :colorscale, :inverse_colorscale)
    if isnothing(plot.inverse_colorscale[])
        @warn "Colorbar for $(plotsym(typeof(plot))) with `colorscale = $(plot.colorscale[])` can not compute pre-colorscale color values because `Makie.inverse_transform($(plot.colorscale[]))` is missing. Showing transformed values in ticks instead." exception = (ErrorException(), Base.backtrace())
    end
    map!(apply_scale, plot, [:inverse_colorscale, :computed_levels], :cb_levels)
    map!(apply_scale, plot, [:inverse_colorscale, :computed_colorrange], :cb_limits)
    map!(c -> alpha(c) == 0 ? automatic : c, plot, :computed_lowcolor, :cb_lowclip)
    map!(c -> alpha(c) == 0 ? automatic : c, plot, :computed_highcolor, :cb_highclip)

    return Dict{Symbol, Any}(
        :dim_converted => plot.cb_levels,
        :colormap => plot.computed_colormap,
        :colorrange => plot.cb_limits,
        :lowclip => plot.cb_lowclip,
        :highclip => plot.cb_highclip,
    )
end

function _extract_colormap(plot::Tricontour)
    map!(inverse_transform, plot, :colorscale, :inverse_colorscale)
    if isnothing(plot.inverse_colorscale[])
        @warn "Colorbar for $(plotsym(typeof(plot))) with `colorscale = $(plot.colorscale[])` can not compute pre-colorscale color values because `Makie.inverse_transform($(plot.colorscale[]))` is missing. Showing transformed values in ticks instead." exception = (ErrorException(), Base.backtrace())
    end
    map!(apply_scale, plot, [:inverse_colorscale, :computed_levels], :cb_levels)
    map!(apply_scale, plot, [:inverse_colorscale, :computed_colorrange], :cb_colorrange)
    return Dict{Symbol, Any}(
        :dim_converted => plot.cb_levels,
        :colorrange => plot.cb_colorrange,
    )
end

# TODO: plot missing lowclip, highclip handling?
function _extract_colormap(plot::Union{Contour, Contour3d})
    return Dict{Symbol, Any}(:dim_converted => plot.zlevels, :colorrange => plot.computed_colorrange)
end

function _extract_colormap(plot::Contour{<:Tuple{X, Y, Z, Vol}}) where {X, Y, Z, Vol}
    # Users may use transparency to make layered isosurfaces visible. Because
    # 3D contours often accumulate the color of an isosurface over multiple
    # samples one typically needs very low alpha values for this, which would
    # make the colors in the colormap very faint. To keep the Colorbar useful,
    # we remove user alpha here. (The recipe also uses `alpha = 0` to remove
    # samples outside of isosurfaces. This is preserved here)
    map!(cm -> RGBAf.(Colors.color.(cm), Colors.alpha.(cm) .> 0.0f0), plot, :computed_colormap, :opaque_colormap)
    return Dict{Symbol, Any}(
        :color => plot.value_levels,
        :colormap => plot.opaque_colormap,
        :colorrange => plot.padded_colorrange,
    )
end

function add_default_colorbar_attributes(attr::Dict{Symbol, Any}, @nospecialize(plot))
    return add_default_colorbar_attributes(attr, attr, plot)
end
function add_default_colorbar_attributes(attr, @nospecialize(plot))
    return add_default_colorbar_attributes(Dict{Symbol, Any}(), attr, plot)
end
function add_default_colorbar_attributes(output, overwrites, @nospecialize(plot))
    for name in [:colormap, :colorrange, :colorscale, :lowclip, :highclip, :color_dim_convert]
        if haskey(overwrites, name)
            output[name] = overwrites[name]
        elseif haskey(plot, name)
            push!(output, name => plot[name])
        end
    end
    if !haskey(output, :dim_converted) && !haskey(output, :color)
        if haskey(plot, :raw_color)
            output[:dim_converted] = plot.raw_color
        elseif haskey(plot, :color)
            output[:color] = plot.color
        end
    end
    return output
end

function add_default_colorbar_attributes(cm::ColorMapping, @nospecialize(plot))
    return handle_colormapping_deprecation(cm, plot)
end

handle_colormapping_deprecation(cm::Dict, @nospecialize(plot)) = cm
function handle_colormapping_deprecation(cm::ColorMapping, @nospecialize(plot))
    Base.depwarn(
        "`extract_colormap(plot::$(typeof(plot)))` should no longer return a `Makie.ColorMapping`. " *
            "Instead it should return a `Dict{Symbol, Any}()` containing colormap related attributes. " *
            "See `?Makie.extract_colormap`", :extract_colormap
    )
    cmap = Dict{Symbol, Any}()
    cmap[:color] = cm.color
    cmap[:colormap] = cm.raw_colormap
    cmap[:colorrange] = cm.colorrange
    cmap[:colorscale] = cm.scale
    cmap[:lowclip] = cm.lowclip
    cmap[:highclip] = cm.highclip
    return cmap
end

function colorbar_attributes_complete(dictlike)
    # TODO: Should this be less strict?
    # Technically colorrange can be derived from colors, and colors are
    # unnecessary with colorrange unless the colormap is categorical.
    # lowclip, highclip and colorscale are generally more niche
    full = (:colormap, :colorrange, :colorscale, :lowclip, :highclip)
    return issubset(full, keys(dictlike)) && (haskey(dictlike, :color) || haskey(dictlike, :dim_converted))
end

function extract_and_process_colormap(plot::AbstractPlot, kwargs)
    cmap = try
        temp = extract_colormap(plot)
        # Autocomplete + ColorMapping deprecation
        add_default_colorbar_attributes(temp, plot)
    catch e
        @error("Failed to extract colormap from $(plotsym(typeof(plot))):")
        rethrow()
    end

    func = plotfunc(plot)
    if !colorbar_attributes_complete(cmap)
        error(
            "Could not extract a complete set of colormapping attributes from $func. \
            `extract_colormap(plot)` should produce: \n   \
            (:color, :colormap, :colorrange, :colorscale, :lowclip, :highclip). \n\
            Produced = $(keys(cmap))"
        )
    end

    haskey(cmap, :colorscale) && (cmap[:scale] = pop!(cmap, :colorscale))
    haskey(cmap, :color) && (cmap[:values] = pop!(cmap, :color))
    haskey(cmap, :color_dim_convert) && (cmap[:dim_conversion] = pop!(cmap, :color_dim_convert))

    cmap_keys = collect(keys(cmap))
    haskey(cmap, :colorrange) && push!(cmap_keys, :limits)
    colorbar_check(cmap_keys, keys(kwargs))

    if haskey(cmap, :values) && to_value(cmap[:values]) isa Union{AbstractArray{<:Colorant}, Colorant, ShaderAbstractions.Sampler, AbstractPattern}
        error(
            """Plot $(func)'s color attribute uses colors directly, so it can't be used to create a Colorbar, since no numbers are mapped to a color via the colormap.
                 Please create the colorbar manually e.g. via `Colorbar(f[1, 2], colorrange=the_range, colormap=the_colormap)`..
            """
        )
    end

    return cmap
end

function Colorbar(fig_or_scene, plot::AbstractPlot; kwargs...)
    cmap = extract_and_process_colormap(plot, kwargs)
    return Colorbar(fig_or_scene; cmap..., kwargs...)
end

block_kwargs(::Type{Colorbar}) = (:dim_converted,)

function initialize_block!(cb::Colorbar; kwargs...)
    blockscene = cb.blockscene

    # `margin` (l, r, b, t) insets the drawable colorbar from its layout cell,
    # so it also has to be added to the space the block requests.
    map!(cb, [:size, :vertical, :margin], :autosize) do sz, vertical, margin
        return vertical ? (sz + sum(margin[1:2]), nothing) : (nothing, sz + sum(margin[3:4]))
    end
    ComputePipeline.set_type!(cb.autosize, Any)
    map!(identity, blockscene, cb.layoutobservables.autosize, cb.autosize)

    add_input!(cb, :computedbbox, cb.layoutobservables.computedbbox)
    map!(cb, [:computedbbox, :margin], :framebox) do bbox, margin
        return round_to_IRect2D(enlarge(bbox, -margin[1], -margin[2], -margin[3], -margin[4]))
    end

    # Run the normal color(map) processing. This either uses the inputs given
    # to `Colorbar()` explicitly, or the inputs extracted from a plot.
    register_colormapping_without_color!(cb.attributes, :colormap_alpha)

    # Auto dim conversion
    cdc = cb.dim_conversion[]
    if hasinput(cb.attributes, :dim_conversion)
        # If :dim_conversion is a node rather than a ComputePipeline.Input it is
        # passed along from another source (typically a plot) that (most likely)
        # initialized the conversion.
        # If it is an Input the setup still needs to happen:
        on(_ -> notify(cb.dim_conversion), blockscene, cdc.update)
        update_dim_conversion!(cb.dim_conversion[], cb.values[])
    end
    # We need to pull the actual conversion in the computegraph either way
    map!(cdc -> cdc.dim_convert, cb, :dim_conversion, :resolved_cdc)

    if haskey(kwargs, :dim_converted)
        # If extract_colormap() extracted :dim_converted we use that directly
        # rather than applying dim converts here
        map!(to_color, cb, kwargs[:dim_converted], :dc_values)
        on(x -> @error("Colorbar values are controlled by a plot via :dc_values"), blockscene, cb.values)
    else
        # Otherwise we apply dim converts (if they do something)
        if cdc.dim_convert isa Union{Nothing, NoDimConversion}
            ComputePipeline.map!(to_color, cb, :values, :dc_values)
        else
            map!(cb, [:resolved_cdc, :values], :dc_values) do dc, color
                converted = convert_dim_value(dc, cb.attributes, color, nothing)
                return to_color(converted)
            end
        end
    end

    map!(cb, [:scale, :dc_values], :_derived_colorrange) do scale, values
        scalable_values = Iterators.filter(v -> isfinite(apply_scale(scale, v)), values)
        return Vec2d(distinct_extrema_nan(scalable_values)...)
    end

    map!(
        cb.attributes,
        [:resolved_cdc, :colorrange, :_derived_colorrange],
        :resolved_colorrange
    ) do dc, colorrange, _autorange
        autorange = dc isa CategoricalConversion ? distinct_extrema_nan(first.(dc.int_to_category)) : _autorange
        if colorrange === automatic || colorrange === nothing
            return Vec2d(autorange)
        else
            # colorscale is processed later
            low = process_color_value(dc, identity, first(colorrange), first(autorange))
            high = process_color_value(dc, identity, last(colorrange), last(autorange))
            if low > high
                e = ErrorException("The colorrange must be sorted, but $low > $high.")
                bt = Base.backtrace()
                @error "Colorbar failed to generated ordered colorrange. Falling back to ($low, $low)." exception = (e, bt)
            end
            return Vec2d(low, max(low, high))
        end
    end

    map!(cb, [:resolved_cdc, :color_mapping_type], :merged_color_mapping_type) do dc, cmt
        return (cmt === Makie.continuous) && isa(dc, CategoricalConversion) ? Makie.categorical : cmt
    end

    map!(cb, [:scale, :resolved_colorrange], [:scaled_colorrange, :is_inverted]) do scale, colorrange
        scaled = apply_scale(scale, colorrange)
        return scaled, scaled[1] > scaled[2]
    end

    map!(
        cb,
        [:color_mapping, :merged_color_mapping_type, :resolved_cdc, :dc_values, :resolved_colorrange],
        :cb_colors
    ) do mapping, mapping_type, dc, values, limits
        if mapping_type === Makie.continuous
            # output not used
            # return convert(Vector{Float64}, LinRange(limits..., n)) # previously used Colorbar.nsteps
        elseif mapping_type === Makie.banded
            if isnothing(mapping)
                error("Banded without a mapping is invalid. Please use colormap=cgrad(...; categorical=true)")
            else # PlotUtils.ColorGradient
                # output not used
                # low, high = scaled_limits
                # return limits[1] .+ mapping .* (high - low)
            end
        elseif mapping_type === Makie.categorical
            if isnothing(mapping)
                _vals = dc isa CategoricalConversion ? first.(dc.int_to_category) : unique(values)
                # First we find all unique values,
                # then we throw out NaNs that are rendered independently anyway
                # then we clamp the remaining values to the limits,
                # remove remaining duplicates and sort
                vals = sort(unique(clamp.(filter(!isnan, _vals), limits...)))
                return convert(Vector{Float64}, vals)
            else # PlotUtils.ColorGradient
                error("PlotUtils.ColorGradient should not be used for categorical colormaps")
            end
        else
            # unreachable
            error("Unknown mapping type $mapping_type")
        end
        # just for heatmap init
        return Float64[]
    end

    map!(x -> x !== automatic, cb, :lowclip, :lowclip_tri_visible)
    map!(x -> x !== automatic, cb, :highclip, :highclip_tri_visible)

    map!(
        cb, [:highclip_tri_visible, :lowclip_tri_visible, :framebox, :vertical], :tri_heights
    ) do hv, lv, box, vertical
        return (lv, hv) .* ifelse(vertical, width(box), height(box)) .* sin(pi / 3)
    end

    map!(cb, [:framebox, :vertical, :tri_heights], :barbox) do fbox, vertical, tri_heights
        if vertical
            return BBox(left(fbox), right(fbox), bottom(fbox) + tri_heights[1], top(fbox) - tri_heights[2])
        else
            return BBox(left(fbox) + tri_heights[1], right(fbox) - tri_heights[2], bottom(fbox), top(fbox))
        end
    end

    #=
    # Colormap visualization:

    Notes on plots:
    Regardless what color mapping type we have, plots always just sample the
    final colormap (cb.alpha_colormap) with scaled color values where the
    scaled colorrange defines the endpoints of sampling.

    Notes on the generated colormap:
    - continuous unfiormly samples the colormap, regardless of colorscale
    - categorical generates the same alpha_colormap as continuous
    - banded generates a banded colormap, i.e. specific colors repeat according
        to the edges defined in cgrad.mapping

    Ticks:
    Tick labels show pre-colorscale values but are aligned to post-colorscale
    coordinates.

    Continuous Colorbar visualization:
    Shows the colormap as is. Since ticks are placed based on post-colorscale
    positions, they will correctly point to where the color value would sample
    the colormap.

    Categorical Colorbar visualization:
    `Categorical` is really just a way to tell the Colorbar how to visualize the
    colormap. It should show one cell per color value, filled with the color
    the colormap returns for that sample. For this we generate edge based cell
    limits (x/yrange) and the corresponding scaled values (heatmap_cells) to
    sample the colormap.

    Banded Colorbar visualization:
    Banded is also a categorical-like colormap, so we also want to visualize
    cells. However the categories are directly encoded into the colormap, so we
    don't need to generate them here. Instead we can just treat the colormap
    like a continuous one.
    =#

    map!(colors -> isempty(colors) ? Float64[] : edges(colors), cb, :cb_colors, :color_edges)

    map!(cb, [:barbox, :vertical, :scale, :color_edges], [:xrange, :yrange]) do bb, vertical, scale, colors
        xmin, ymin = minimum(bb)
        xmax, ymax = maximum(bb)
        if isempty(colors)
            return [xmin, xmax], [ymin, ymax]
        end

        # colors are sorted. We want to preserve that order even if scale inverts
        # it. So use first and last values to get the post-transform values of
        # the pre-transform extrema.
        scaled = scale.(colors)
        mini = first(scaled)
        maxi = last(scaled)
        scaled = mini ≈ maxi ? fill(0.5f0, length(scaled)) : (scaled .- mini) ./ (maxi - mini)

        if vertical
            xrange = collect(LinRange(xmin, xmax, 2))
            yrange = scaled .* (ymax - ymin) .+ ymin
        else
            xrange = scaled .* (xmax - xmin) .+ xmin
            yrange = collect(LinRange(ymin, ymax, 2))
        end
        return xrange, yrange
    end

    map!(cb, [:vertical, :cb_colors], :heatmap_cells) do vertical, colors
        isempty(colors) && return fill(0.5f0, 1, 1)
        n = length(colors)
        return vertical ? reshape((colors), 1, n) : reshape((colors), n, 1)
    end

    map!(cb, :merged_color_mapping_type, [:show_heatmap, :show_image]) do type
        return (type === categorical, type !== categorical)
    end

    heatmap!(
        blockscene,
        cb.xrange, cb.yrange, cb.heatmap_cells;
        colormap = cb.alpha_colormap,
        colorrange = cb.resolved_colorrange,
        colorscale = cb.scale,
        visible = cb.show_heatmap,
    )

    map!(cb, :barbox, [:xlims, :ylims]) do bb
        xmin, ymin = minimum(bb)
        xmax, ymax = maximum(bb)
        return (xmin, xmax), (ymin, ymax)
    end

    # Image considers values/colors to represent the center of a cell/pixel.
    # Colormap sampling considers the first/last color as edge colors.
    # At low colormap resolutions (e.g. `[:black, :white]`) this results in
    # noticeable differences, so we resample to a "high enough" resolution.
    # TODO: Try using edge based interpolation, e.g. mesh/poly?
    map!(
        cb, [:alpha_colormap, :nsteps, :vertical, :is_inverted], :image_pixels
    ) do colors, N, vertical, rev
        colors = rev ? reverse(colors) : colors
        colors = resample_cmap(colors, N)
        return vertical ? reshape(colors, 1, N) : reshape(colors, N, 1)
    end

    image!(
        blockscene,
        cb.xlims, cb.ylims, cb.image_pixels;
        transpose = false,
        visible = cb.show_image,
    )

    map!(cb, [:barbox, :vertical], :clip_tris) do box, vertical
        if vertical
            lt, rt = topline(box)
            et = ((lt .+ rt) ./ 2) .+ Point2f(0, sqrt(sum((rt .- lt) .^ 2)) * sin(pi / 3))
            lb, rb = bottomline(box)
            eb = ((lb .+ rb) ./ 2) .- Point2f(0, sqrt(sum((rb .- lb) .^ 2)) * sin(pi / 3))
            return [Polygon([lt, rt, et]), Polygon([lb, rb, eb])]
        else
            br, tr = rightline(box)
            er = ((br .+ tr) ./ 2) .+ Point2f(sqrt(sum((tr .- br) .^ 2)) * sin(pi / 3), 0)
            bl, tl = leftline(box)
            el = ((bl .+ tl) ./ 2) .- Point2f(sqrt(sum((tl .- bl) .^ 2)) * sin(pi / 3), 0)
            return [Polygon([br, tr, er]), Polygon([bl, tl, el])]
        end
    end

    map!(cb, [:highclip, :lowclip], :clip_tri_colors) do hc, lc
        return [
            to_color(hc isa Automatic || isnothing(hc) ? :transparent : hc),
            to_color(lc isa Automatic || isnothing(lc) ? :transparent : lc),
        ]
    end

    poly!(
        blockscene, cb.clip_tris, color = cb.clip_tri_colors,
        strokecolor = :transparent
    )

    map!(
        cb,
        [:barbox, :highclip_tri_visible, :lowclip_tri_visible, :vertical, :clip_tris],
        :borderpoints
    ) do bb, hcv, lcv, vertical, clip_tris
        if vertical
            points = [bottomright(bb), topright(bb)]
            if hcv
                push!(points, clip_tris[1].exterior[3])
            end
            append!(points, [topleft(bb), bottomleft(bb)])
            if lcv
                push!(points, clip_tris[2].exterior[3])
            end
            push!(points, bottomright(bb))
            return points
        else
            points = [bottomleft(bb), bottomright(bb)]
            if hcv
                push!(points, clip_tris[1].exterior[3])
            end
            append!(points, [topright(bb), topleft(bb)])
            if lcv
                push!(points, clip_tris[2].exterior[3])
            end
            push!(points, bottomleft(bb))
            return points
        end
    end

    lines!(blockscene, cb.borderpoints, linewidth = cb.spinewidth, color = cb.topspinecolor)

    map!(cb, [:barbox, :vertical, :flipaxis], :axispoints) do scenearea, vertical, flipaxis
        if vertical
            if flipaxis
                return (bottomright(scenearea), topright(scenearea))
            else
                return (bottomleft(scenearea), topleft(scenearea))
            end
        else
            if flipaxis
                return (topleft(scenearea), topright(scenearea))
            else
                return (bottomleft(scenearea), bottomright(scenearea))
            end
        end
    end

    map!(
        cb,
        [:cb_colors, :merged_color_mapping_type, :ticks, :resolved_cdc, :tickformat],
        [:finalticks, :finaltickformat]
    ) do cs, type, ticks, dc, formatter
        # For categorical we just enumerate
        if dc isa CategoricalConversion
            # let dim convert generate categories (or use names of categories)
            return automatic, formatter
        elseif type === Makie.categorical
            if ticks !== automatic
                return ticks, formatter
            else
                # TODO: consider just letting automatic pass?
                labels = get_ticklabels(formatter, cs)
                return (cs, labels), automatic
            end
        else
            return ticks, formatter
        end
    end
    ComputePipeline.set_type!(cb.finalticks, Any)

    map!(cb, [:color_edges, :merged_color_mapping_type, :resolved_colorrange], :ticklimits) do borders, type, limits
        return type === Makie.categorical && !isempty(borders) ? (first(borders), last(borders)) : limits
    end

    axis = LineAxis(
        blockscene, ComputePipeline.ComputeGraphView(cb.attributes, :axis),
        endpoints = cb.axispoints, flipped = cb.flipaxis, reversed = cb.is_inverted,
        limits = cb.ticklimits, ticklabelalign = cb.ticklabelalign, label = cb.label,
        labelpadding = cb.labelpadding, labelvisible = cb.labelvisible, labelsize = cb.labelsize,
        labelcolor = cb.labelcolor, labelrotation = cb.labelrotation,
        labelfont = cb.labelfont, ticklabelfont = cb.ticklabelfont,
        dim_convert = cb.resolved_cdc,
        ticks = cb.finalticks, tickformat = cb.finaltickformat,
        ticklabelsize = cb.ticklabelsize, ticklabelsvisible = cb.ticklabelsvisible, ticksize = cb.ticksize,
        ticksvisible = cb.ticksvisible, ticklabelpad = cb.ticklabelpad, tickalign = cb.tickalign,
        ticklabelrotation = cb.ticklabelrotation,
        tickwidth = cb.tickwidth, tickcolor = cb.tickcolor, spinewidth = cb.spinewidth,
        ticklabelspace = cb.ticklabelspace, ticklabelcolor = cb.ticklabelcolor,
        spinecolor = :transparent, spinevisible = false, flip_vertical_label = cb.flip_vertical_label,
        minorticksvisible = cb.minorticksvisible, minortickalign = cb.minortickalign,
        minorticksize = cb.minorticksize, minortickwidth = cb.minortickwidth,
        minortickcolor = cb.minortickcolor, minorticks = cb.minorticks, scale = cb.scale,
        unit_in_ticklabel = cb.unit_in_ticklabel, unit_in_label = cb.unit_in_label,
        suffix_formatter = cb.label_suffix
    )

    cb.axis = axis

    map!(
        cb, [cb.attributes.axis.protrusion, :vertical, :flipaxis], :protrusions
    ) do axprotrusion, vertical, flipaxis
        left, right, top, bottom = 0.0f0, 0.0f0, 0.0f0, 0.0f0

        if vertical
            if flipaxis
                right += axprotrusion
            else
                left += axprotrusion
            end
        else
            if flipaxis
                top += axprotrusion
            else
                bottom += axprotrusion
            end
        end

        return GridLayoutBase.RectSides{Float32}(left, right, bottom, top)
    end
    map!(identity, cb.layoutobservables.protrusions, cb.protrusions)

    # trigger bbox
    notify(cb.layoutobservables.suggestedbbox)

    return
end

"""
    space = tight_ticklabel_spacing!(cb::Colorbar)

Sets the space allocated for the ticklabels of the `Colorbar` to the minimum that is needed and returns that value.
"""
tight_ticklabel_spacing!(cb::Colorbar) = tight_ticklabel_spacing!(cb.axis)

function scaled_steps(steps, scale, lims)
    # scale with scaling function
    steps_scaled = scale.(steps)
    # normalize to lims range
    steps_lim_scaled = @. steps_scaled * (scale(lims[2]) - scale(lims[1])) + scale(lims[1])
    # then rescale to 0 to 1
    return @. (steps_lim_scaled - steps_lim_scaled[begin]) / (steps_lim_scaled[end] - steps_lim_scaled[begin])
end

"""
    Colorbar(ax::Axis, plot::AbstractPlot; position = :rt, kwargs...)
    Colorbar(ax::Axis; position = :rt, kwargs...)

Create a colorbar positioned inside an Axis's plot area.

This is a convenience constructor that automatically extracts the colormap from the plot
and positions the colorbar using the `position` argument.

## Arguments
- `ax`: The axis to place the colorbar in
- `plot`: The plot to extract colormap from (defaults to first plot in axis)

## Keyword Arguments
- `position`: Position symbol (`:rt`, `:lt`, `:rb`, `:lb`, `:ct`, `:cb`, `:lc`, `:rc`, `:cc`)
              or tuple `(halign, valign)`. Default: `:rt`
- `margin`: Margin around the colorbar. Default: `(6, 50, 6, 6)` for `(left, right, bottom, top)` to leave space for tick labels
- All other keyword arguments are passed to `Colorbar`

## Examples
```julia
fig, ax, pl = heatmap(rand(10, 10))
Colorbar(ax, pl)  # Creates colorbar at default position :rt

Colorbar(ax, pl; position=:lt, label="Temperature")
```
"""
function Colorbar(
        ax::AbstractAxis, plot::AbstractPlot;
        position = :rt, margin = (6, 50, 6, 6), kwargs...
    )
    pos_kw = legend_position_to_aligns(position)
    cmap = extract_and_process_colormap(plot, kwargs)
    return Colorbar(
        ax.parent;
        bbox = ax.scene.viewport,
        margin = margin,
        cmap...,
        pos_kw...,
        kwargs...
    )
end

# Version that uses the first plot in the axis
function Colorbar(ax::AbstractAxis; kwargs...)
    plots = ax.scene.plots
    isempty(plots) && error("No plots in axis to extract colormap from")
    return Colorbar(ax, first(plots); kwargs...)
end

# convenience constructor for axis colorbar (analogous to axislegend)
axiscolorbar(ax = current_axis(); kwargs...) = Colorbar(ax; kwargs...)

axiscolorbar(ax, plot::AbstractPlot; kwargs...) = Colorbar(ax, plot; kwargs...)

"""
    axiscolorbar(ax, plot::AbstractPlot; position = :rt, kwargs...)
    axiscolorbar(ax = current_axis(); kwargs...)

Create a colorbar that sits inside an Axis's plot area.

The position can be a Symbol where the first letter controls the horizontal
alignment and can be l, r or c, and the second letter controls the vertical
alignment and can be t, b or c. Or it can be a tuple where the first
element is set as the Colorbar's halign and the second element as its valign.

## Arguments
- `ax`: The axis to place the colorbar in
- `plot`: The plot to extract colormap from (defaults to first plot in axis)

## Keyword Arguments
- `position`: Position symbol (`:rt`, `:lt`, etc.) or tuple `(halign, valign)`. Default: `:rt`
- `margin`: Margin around the colorbar. Default: `(6, 50, 6, 6)` for `(left, right, bottom, top)` to leave space for tick labels
- All other keyword arguments are passed to `Colorbar`

Note: This is equivalent to `Colorbar(ax, plot; position, kwargs...)`.

## Examples
```julia
fig, ax, pl = heatmap(rand(10, 10))
axiscolorbar(ax, pl, position = :rt)

# Or with the current axis
heatmap!(rand(10, 10))
axiscolorbar(position = :lt)
```
"""
axiscolorbar
