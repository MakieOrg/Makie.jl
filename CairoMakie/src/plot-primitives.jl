####################################################################################################
#                                          Infrastructure                                          #
####################################################################################################

########################################
#           Drawing pipeline           #
########################################

function cairo_zindex(@nospecialize(plot::Plot))
    if !haskey(plot.attributes, :depth_estimate)
        Makie.add_depth_estimate!(Makie.parent_scene(plot), plot)
    end
    if haskey(plot, :depth_estimate)
        depth = clamp(plot.depth_estimate[]::Float64, -1.0, 1.0)
        return -depth + plot.zorder_shift[]::Float64
    elseif !isempty(plot.plots)
        sum = mapreduce(cairo_zindex, +, plot.plots)::Float64
        return sum / length(plot.plots)
    else
        return 0.0
    end
end
cairo_zindex(p::Poly) = cairo_zindex(p.plots[1])

# The main entry point into the drawing pipeline
function cairo_draw(screen::Screen, root_scene::Scene)
    # So animations based on tick events can finish
    screen.last_render_time = Makie.next_tick!(
        events(root_scene).tick, Makie.OneTimeRenderTick, screen.creation_time, screen.last_render_time
    )

    # If the backend is not a vector surface (i.e., PNG/ARGB),
    # then there is no point in rasterizing twice.
    should_rasterize = is_vector_backend(screen.surface)

    root_height = widths(viewport(Makie.root(root_scene))[])[2]

    draw_in_ancestor_frames(screen.context, root_scene, root_height) do
        cairo_draw_rec(screen, root_scene, should_rasterize, root_height)
    end

    return
end

function cairo_draw_rec(screen::Screen, scene::Scene, should_rasterize::Bool, root_height)
    # Children are only reached through visible parents, so hiding a scene hides
    # its whole subtree while each child keeps its own `visible` state.
    scene.visible[] || return

    draw_in_scene_frame(screen.context, scene, root_height) do
        draw_scene_plots(screen, scene, should_rasterize, root_height)
        for child in scene.children
            cairo_draw_rec(screen, child, should_rasterize, root_height)
        end
    end

    return
end

function draw_scene_plots(screen::Screen, scene::Scene, should_rasterize::Bool, root_height)
    if scene.clear[]
        draw_background(screen, scene, root_height)
    end

    # Collect and depth sort all plots within the current scene group
    # (high depth = back, low depth = front)
    plots = Makie.collect_atomic_plots(scene.plots, is_atomic_plot = is_cairomakie_atomic_plot_or_rasterized)
    sort!(plots; by = cairo_zindex)

    # Note: Running this locally for a scene could cause synchronization issues
    # if dim converts are shared across multiple scenes but who would do that?
    prepare_plots!(plots)

    Cairo.save(screen.context)
    prepare_for_scene(screen, scene, root_height)

    filter!(plots) do p
        return check_parent_plots(plot -> to_value(get(plot, :visible, true)), p)
    end

    function draw(p)
        Cairo.save(screen.context)

        # When a plot is too large to save with a reasonable file size on a vector backend,
        # the user can choose to rasterize it when plotting to vector backends, by using the
        # `rasterize` keyword argument.  This can be set to a Bool or an Int which describes
        # the density of rasterization (in terms of a direct scaling factor.)
        # TODO: In future, this can also be set to a Tuple{Module, Int} which describes
        # the backend module which should be used to render the scene, and the pixel density
        # at which it should be rendered.
        # TODO: Should this work recursively, starting with non-CairoMakie-primitive recipes?
        rasterize = Int(p.rasterize[]::Integer)
        if should_rasterize && rasterize != 0
            draw_plot_as_image(scene, screen, p, rasterize)
        else # draw vector
            draw_plot(scene, screen, p)
        end
        Cairo.restore(screen.context)
        return
    end

    if any(Makie.has_alpha_layers, plots)
        Makie.draw_in_layers(draw, plots, Makie.alpha_layers) do draw_layer, alpha
            draw_faded(draw_layer, screen.context, alpha)
        end
    else
        foreach(draw, plots)
    end
    Cairo.restore(screen.context) # prepare_for_scene

    return
end

"""
    is_cairomakie_atomic_plot(plot::Plot)::Bool

Returns whether the plot is considered atomic for the CairoMakie backend.
This is overridden for `Poly`, `Band`, and `Tricontourf` so we can apply
CairoMakie can treat them as atomic plots and render them directly.

Plots with children are by default recursed into.  This can be overridden
by defining specific dispatches for `is_cairomakie_atomic_plot` for a given plot type.
"""
is_cairomakie_atomic_plot(plot::Plot) = Makie.is_atomic_plot(plot) || isempty(plot.plots)
is_cairomakie_atomic_plot_or_rasterized(plot::Plot) = is_cairomakie_atomic_plot(plot) || Int(plot.rasterize[]::Integer) > 0


"""
    check_parent_plots(f, plot::Plot)::Bool
Returns whether the plot's parent tree satisfies the predicate `f`.
`f` must return a `Bool` and take a plot as its only argument.
"""
function check_parent_plots(f, plot::Plot)
    if f(plot)
        check_parent_plots(f, parent(plot))
    else
        return false
    end
end

function check_parent_plots(f, scene::Scene)
    return true
end

function prepare_for_scene(screen::Screen, scene::Scene, root_area_height)
    # get the root area to correct for its size when translating
    scene_area = viewport(scene)[]
    scene_height = widths(scene_area)[2]
    scene_x_origin, scene_y_origin = scene_area.origin

    # we need to translate x by the origin, so distance from the left
    # but y by the distance from the top, which is not the origin, but can
    # be calculated using the parent's height, the scene's height and the y origin
    # this is because y goes downwards in Cairo and upwards in Makie

    top_offset = root_area_height - scene_height - scene_y_origin
    Cairo.translate(screen.context, scene_x_origin, top_offset)

    return
end

function draw_background(screen::Screen, scene::Scene, root_h)
    cr = screen.context
    Cairo.save(cr)
    if scene.clear[]
        bg = scene.backgroundcolor[]
        Cairo.set_source_rgba(cr, red(bg), green(bg), blue(bg), alpha(bg))
        area = drawable_area(scene)
        # Makie has (0,0) at bottom left, Cairo at top left. Makie extends up,
        # Cairo down. Negative height breaks other backgrounds
        x, y = minimum(viewport(scene)[]) .+ minimum(area); w, h = widths(area)
        Cairo.rectangle(cr, x, root_h - y - h, w, h) # background
        fill(cr)
    end
    Cairo.restore(cr)
    return
end

function draw_plot(scene::Scene, screen::Screen, primitive::Plot)
    if to_value(get(primitive, :visible, true))
        if is_cairomakie_atomic_plot(primitive)
            Cairo.save(screen.context)
            draw_atomic(scene, screen, primitive)
            Cairo.restore(screen.context)
        end
        if !isempty(primitive.plots)
            zvals = cairo_zindex.(primitive.plots)
            children = primitive.plots[sortperm(zvals)]
            draw_child(child) = draw_plot(scene, screen, child)
            if any(Makie.has_own_alpha_layer, children)
                Makie.draw_in_layers(draw_child, children, Makie.own_alpha_layers) do draw_layer, alpha
                    draw_faded(draw_layer, screen.context, alpha)
                end
            else
                foreach(draw_child, children)
            end
        end
    end
    return
end

# Possible improvements for this function:
# - Obtain the bbox of the plot and draw an image which tightly fits that bbox
#   instead of the whole Scene
# - Recognize when a screen is an image surface, and set scale to render the plot
#   at the scale of the device pixel
function draw_plot_as_image(scene::Scene, screen::Screen{RT}, primitive::Plot, scale::Number = 1) where {RT}
    # you can provide `p.rasterize = scale::Int` or `p.rasterize = true`, both of which are numbers

    # Extract scene width in device independent units
    w, h = size(scene)
    # Create a new Screen which renders directly to an image surface,
    # specifically for the plot's parent scene.
    scr = Screen(scene; px_per_unit = scale)
    # Draw the plot to the screen, in the normal way
    draw_plot(scene, scr, primitive)

    # Now, we draw the rasterized plot to the main screen.
    # Since it has already been prepared by `prepare_for_scene`,
    # we can draw directly to the Screen.
    Cairo.rectangle(screen.context, 0, 0, w, h)
    Cairo.save(screen.context)
    Cairo.translate(screen.context, 0, 0)
    # Cairo.scale(screen.context, w / scr.surface.width, h / scr.surface.height)
    Cairo.set_source_surface(screen.context, scr.surface, 0, 0)
    p = Cairo.get_source(scr.context)
    if RT !== SVG
        # this is needed to avoid blurry edges in png renderings, however since Cairo 1.18 this
        # setting seems to create broken SVGs
        Cairo.pattern_set_extend(p, Cairo.EXTEND_PAD)
    end
    # Set filter doesn't work!?
    Cairo.pattern_set_filter(p, Cairo.FILTER_BILINEAR)
    Cairo.fill(screen.context)
    Cairo.restore(screen.context)

    return
end

function draw_atomic(::Scene, ::Screen, x::PlotList)
    return nothing # PlotLists are special, and empty plots
end

function draw_atomic(::Scene, ::Screen, x)
    return @warn "$(typeof(x)) is not supported by cairo right now"
end

# CategoricalConversions that involve multiple plots may need a synchronization
# pass to bring all Categories into the conversion. E.g.:
# plot 1 adds :A, :C - Conversion knows about :A, :C
# plot 2 adds :A, :B - Conversion knows about :A, :B, :C
# If we render immediately plot 1 may render without knowledge of :B, resulting
# in incorrect categories. (With color dim converts this happens immediately.
# With positions Axis triggers an early resolve which causes the plots to render
# correctly but Axis limits being behind.)
function prepare_plots!(plots)
    for plot in plots
        #=
        This would fix:
            scene = Scene(camera = cam2d!)
            update_cam!(scene, Rect2f(0, 0, 4, 4))
            p = scatter!(scene, [1, 1], Categorical(["A", "A"]));
            p2 = scatter!(scene, [2, 2], Categorical(["A", "A"]))
            p.arg2 = Categorical(["A", "C"])
            p2.arg2 = Categorical(["A", "B"])
            scene
        which is pretty unusual so probably not worth fixing?
        =#
        # if haskey(plot, :dim_convert_1) || haskey(plot, :dim_convert_2) || haskey(plot, :dim_convert_3)
        #     if haskey(plot, :dim_converted)
        #         plot.dim_converted[]
        #     end
        # end

        # This fixes Categorical ColorDimConvert synchronization
        if haskey(plot, :resolved_cdc) && isa(plot.resolved_cdc[], Makie.CategoricalConversion)
            # Could be either
            haskey(plot, :dc_color) && plot.dc_color[]
            haskey(plot, :dim_converted) && plot.dim_converted[]
        end
        # TODO: Do we need to resolve child plots too? For overrides?
    end
    return
end
