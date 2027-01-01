using Makie: left, top, topleft, bottomright

is_cairomakie_atomic_plot(::Makie.ShadowPlot) = true
cairo_zindex(plot::Makie.ShadowPlot) = cairo_zindex(only(plot.plots))

# Cairo's mesh gradients have visible seams where vertices are on whole pixels, which is
# common for blocks. A bilinearly interpolated image of something blurred has none.
function draw_plot(scene::Scene, screen::Screen{RT}, plot::Makie.ShadowPlot) where {RT}
    shape = Makie.RoundedRect(plot.rect[], plot.cornerradius[])
    shadow = plot.shadow[]
    (plot.visible[] && !isnothing(shadow) && Makie.casts_shadow(shape)) || return

    ctx = screen.context
    to_screen(p) = project_position(plot, :data, Point2f(p), plot.model[])
    area = Makie.shadow_bounds(shape, shadow)
    # PDF and SVG viewers may show the pixels of an image without interpolating
    max_spacing = is_vector_backend(ctx) ? 1 : Inf
    spacing = min(Makie.blur_sigma(shadow) / 4, max_spacing)
    image = shadow_image(shape, shadow, area, spacing)
    x0, y0 = to_screen(topleft(area))
    x1, y1 = to_screen(bottomright(area))

    Cairo.save(ctx)
    clip_out_body(ctx, to_screen, area, Makie.inset(shape, Makie.SHADOW_OVERLAP))
    Cairo.translate(ctx, x0, y0)
    Cairo.scale(ctx, (x1 - x0) / size(image, 1), (y1 - y0) / size(image, 2))
    Cairo.set_source_surface(ctx, to_cairo_image(image), 0, 0)
    pattern = Cairo.get_source(ctx)
    Cairo.pattern_set_filter(pattern, Cairo.FILTER_BILINEAR)
    Cairo.paint(ctx)
    Cairo.pattern_set_filter(pattern, Cairo.FILTER_FAST)
    Cairo.restore(ctx)
    return
end

function clip_out_body(ctx, to_screen, area, body)
    Cairo.new_path(ctx)
    for corners in (coordinates(area), first(Makie.outline(body, 0, 1)))
        Cairo.move_to(ctx, to_screen(first(corners))...)
        foreach(p -> Cairo.line_to(ctx, to_screen(p)...), corners[2:end])
        Cairo.close_path(ctx)
    end
    Cairo.set_fill_type(ctx, Cairo.CAIRO_FILL_RULE_EVEN_ODD)
    Cairo.clip(ctx)
    Cairo.set_fill_type(ctx, Cairo.CAIRO_FILL_RULE_WINDING)
    return
end

function shadow_image(shape, shadow, area, spacing)
    nx, ny = ceil.(Int, widths(area) ./ spacing)
    dx, dy = widths(area) ./ (nx, ny)
    hidden = Rect2d(Makie.inset(shape, maximum(shape.radii) + 2spacing).rect)
    return map(Iterators.product(1:nx, 1:ny)) do (i, j)
        p = Point2d(left(area) + (i - 0.5) * dx, top(area) - (j - 0.5) * dy)
        color = p in hidden ? RGBAf(0, 0, 0, 0) : Makie.shadow_color(shape, shadow, p)
        return to_uint32_color(color)
    end
end
