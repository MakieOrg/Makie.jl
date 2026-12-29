# Cairo's y goes down, Makie's goes up
flip_y(height) = Mat3f(1, 0, 0, 0, -1, 0, 0, height, 1)

function apply_frame_transform(ctx, scene::Scene, root_height)
    M = scene.frame_transform[]
    M == Mat3f(I) && return
    C = flip_y(root_height) * M * flip_y(root_height)
    cairo_transform(ctx, Cairo.CairoMatrix(C[1, 1], C[2, 1], C[1, 2], C[2, 2], C[1, 3], C[2, 3]))
    return
end

# Clips to the scene's own clip region. Ancestors are drawn around their children,
# so that their clips and transforms are already active in `ctx`.
function clip_to_scene(ctx, scene::Scene, root_height)
    region = Makie.clip_region(scene)
    isnothing(region) && return
    x, y = minimum(viewport(scene)[])
    to_cairo(p) = Point2d(x + p[1], root_height - y - p[2])
    Cairo.new_path(ctx)
    clip_path(ctx, region, to_cairo)
    Cairo.set_fill_type(ctx, Cairo.CAIRO_FILL_RULE_EVEN_ODD)
    Cairo.clip(ctx)
    Cairo.set_fill_type(ctx, Cairo.CAIRO_FILL_RULE_WINDING)
    return
end

function clip_path(ctx, rect::Rect2, to_cairo)
    top_left = to_cairo(minimum(rect) .+ Vec2f(0, height(rect)))
    Cairo.rectangle(ctx, top_left..., widths(rect)...)
    return
end

function clip_path(ctx, sector::Makie.AnnularSector, to_cairo)
    center = to_cairo(sector.center)
    rmin, rmax = sector.radii
    θmin, θmax = extrema(sector.angles)
    if θmax - θmin >= 2pi - 1.0e-4
        Cairo.arc(ctx, center..., rmax, 0, 2pi)
        Cairo.new_sub_path(ctx)
        rmin > 0 && Cairo.arc(ctx, center..., rmin, 0, 2pi)
    else
        Cairo.arc_negative(ctx, center..., rmax, -θmin, -θmax)
        Cairo.arc(ctx, center..., max(rmin, 0), -θmax, -θmin)
        Cairo.close_path(ctx)
    end
    return
end

function clip_path(ctx, polygon::Polygon, to_cairo)
    clip_path(ctx, coordinates(polygon.exterior), to_cairo)
    foreach(hole -> clip_path(ctx, coordinates(hole), to_cairo), polygon.interiors)
    return
end

function clip_path(ctx, polygons::MultiPolygon, to_cairo)
    foreach(polygon -> clip_path(ctx, polygon, to_cairo), polygons.polygons)
    return
end

function clip_path(ctx, points::AbstractVector{<:VecTypes{2}}, to_cairo)
    isempty(points) && return
    Cairo.move_to(ctx, to_cairo(first(points))...)
    foreach(p -> Cairo.line_to(ctx, to_cairo(p)...), Iterators.drop(points, 1))
    Cairo.close_path(ctx)
    return
end

clip_path(ctx, shape, to_cairo) = clip_path(ctx, coordinates(shape), to_cairo)

"""
    draw_in_scene_frame(f, ctx, scene, root_height)

Calls `f` with the transform, clip and alpha of `scene` applied to everything it
draws. If the scene needs a group, the clip applies to the finished group. Clipping
each plot on its own would let covered plots shine through at antialiased edges.
"""
function draw_in_scene_frame(f, ctx, scene::Scene, root_height)
    Cairo.save(ctx)
    apply_frame_transform(ctx, scene, root_height)
    if Makie.needs_group(scene)
        Cairo.push_group(ctx)
        f()
        group = Cairo.pop_group(ctx)
        clip_to_scene(ctx, scene, root_height)
        Cairo.set_source(ctx, group)
        Cairo.paint_with_alpha(ctx, scene.alpha[])
        Cairo.destroy(group)
    else
        clip_to_scene(ctx, scene, root_height)
        f()
    end
    Cairo.restore(ctx)
    return
end

function draw_faded(f, ctx, alpha)
    alpha < 1 || return f()
    Cairo.push_group(ctx)
    f()
    group = Cairo.pop_group(ctx)
    Cairo.save(ctx)
    Cairo.set_source(ctx, group)
    Cairo.paint_with_alpha(ctx, alpha)
    Cairo.restore(ctx)
    Cairo.destroy(group)
    return
end

function draw_in_ancestor_frames(f, ctx, scene::Scene, root_height)
    Makie.isroot(scene) && return f()
    ancestor = parent(scene)
    draw_in_ancestor_frames(ctx, ancestor, root_height) do
        draw_in_scene_frame(f, ctx, ancestor, root_height)
    end
    return
end

"""
    drawable_area(scene)

The part of `scene` that can be visible, in viewport-relative pixels.
"""
function drawable_area(scene::Scene)
    area = viewport(scene)[]
    Makie.stays_in_viewport(scene) && return Rect2f(Vec2f(0), widths(area))
    M = inv(Makie.cumulative_frame_transform(scene))
    corners = map(p -> Point2f(Makie.transform_px(M, p)) .- minimum(area), coordinates(Rect2f(Makie.effective_clip(scene))))
    return Rect2f(corners)
end
