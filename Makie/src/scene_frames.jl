function connect_frame_attribute!(scene::Scene, target::Observable, value)
    if value isa Union{Observable, Computed}
        map!(identity, scene, target, value)
    else
        target[] = value
    end
    return target
end

################################################################################
### Frame transforms
################################################################################

frame_translation(v::VecTypes{2}) = Mat3f(1, 0, 0, 0, 1, 0, v[1], v[2], 1)

function frame_rotation(angle::Real, center::VecTypes{2} = Vec2f(0))
    s, c = sincos(Float32(angle))
    rotation = Mat3f(c, s, 0, -s, c, 0, 0, 0, 1)
    return frame_translation(center) * rotation * frame_translation(-center)
end

function frame_scaling(factor::VecTypes{2}, center::VecTypes{2} = Vec2f(0))
    return frame_translation(center) * Mat3f(factor[1], 0, 0, 0, factor[2], 0, 0, 0, 1) * frame_translation(-center)
end
frame_scaling(factor::Real, center::VecTypes{2} = Vec2f(0)) = frame_scaling(Vec2f(factor), center)

function cumulative_frame_transform(scene::Scene)
    transform = scene.frame_transform[]
    while !isroot(scene)
        scene = parent(scene)
        transform = scene.frame_transform[] * transform
    end
    return transform
end

function has_identity_frame(scene::Scene)
    while scene.frame_transform[] == Mat3f(I)
        isroot(scene) && return true
        scene = parent(scene)
    end
    return false
end

function viewport_to_figure_px(viewport::Rect2)
    origin = minimum(viewport)
    half = widths(viewport) ./ 2
    return Mat3f(half[1], 0, 0, 0, half[2], 0, origin[1] + half[1], origin[2] + half[2], 1)
end

function figure_px_to_ndc(screen_size)
    return Mat3f(2 / screen_size[1], 0, 0, 0, 2 / screen_size[2], 0, -1, -1, 1)
end

function affine2d_to_clipspace(G::Mat3f)
    return Mat4f(
        G[1, 1], G[2, 1], 0, 0,
        G[1, 2], G[2, 2], 0, 0,
        0, 0, 1, 0,
        G[1, 3], G[2, 3], 0, 1
    )
end

"""
    scene_frame_matrix(scene)

Maps the clip space of `scene` to the clip space of the root scene, including all
frame transforms of `scene` and its ancestors. Acting on homogeneous clip
coordinates keeps perspective projections and depth intact.
"""
function scene_frame_matrix(scene::Scene)
    screen_size = widths(viewport(root(scene))[])
    G = figure_px_to_ndc(screen_size) * cumulative_frame_transform(scene) *
        viewport_to_figure_px(Rect2f(viewport(scene)[]))
    return affine2d_to_clipspace(G)
end

transform_px(M::Mat3f, p::VecTypes{2}) = Vec2d((M * Vec3f(p[1], p[2], 1))[Vec(1, 2)])

"""
    figure_px_to_scene_px(scene, position)

Undoes the frame transforms of `scene` and its ancestors, so that the result can
be compared with `viewport(scene)[]`.
"""
function figure_px_to_scene_px(scene::Scene, p::VecTypes{2})
    M = cumulative_frame_transform(scene)
    return M == Mat3f(I) ? Vec2d(p) : transform_px(inv(M), p)
end

"""
    layout_mouseposition(scene)

The mouse position without the frame transforms of `scene` and its ancestors, so
that it can be compared with viewports and layout bounding boxes.
"""
layout_mouseposition(scene::Scene) = Point2d(figure_px_to_scene_px(scene, events(scene).mouseposition[]))

################################################################################
### Clip regions
################################################################################

"""
    AnnularSector(center, radii, angles)

A clip shape covering the ring between `radii = (rmin, rmax)` around `center`,
limited to the angular range `angles = (θmin, θmax)` (radians, counterclockwise
from +x). Coordinates are viewport-relative pixels. A full circle is
`AnnularSector(center, (0, r), (0, 2pi))`.
"""
struct AnnularSector
    center::Point2f
    radii::Vec2f
    angles::Vec2f
    AnnularSector(center, radii, angles) = new(Point2f(center), Vec2f(radii), Vec2f(angles))
end

to_clip_region(::Nothing, widths) = nothing
to_clip_region(::Automatic, widths) = Rect2f(Vec2f(0), widths)
to_clip_region(c::Circle, widths) = AnnularSector(origin(c), (0, radius(c)), (0, 2pi))
to_clip_region(points::AbstractVector{<:VecTypes{2}}, widths) = Polygon(Point2f.(points))
to_clip_region(shape, widths) = shape

"""
    clip_region(scene)

The clip shape of `scene` in viewport-relative pixels, or `nothing` if the scene
does not clip beyond its ancestors.
"""
clip_region(scene::Scene) = to_clip_region(scene.clip[], widths(viewport(scene)[]))

clip_triangles(shapes::MultiPolygon) = reduce(vcat, map(clip_triangles, shapes.polygons); init = Point2f[])
function clip_triangles(shape)
    mesh = GeometryBasics.triangle_mesh(shape)
    positions = decompose(Point2f, mesh)
    return [positions[i] for face in faces(mesh) for i in face]
end

clip_bounds(r::Rect2) = Rect2d(r)
clip_bounds(s::AnnularSector) = Rect2d(s.center .- s.radii[2], Vec2d(2 * s.radii[2]))
clip_bounds(shapes::MultiPolygon) = mapreduce(clip_bounds, union, shapes.polygons)
clip_bounds(shape) = Rect2d(coordinates(shape))

function in_clip_region(p, s::AnnularSector)
    offset = p .- s.center
    s.radii[1] <= norm(offset) <= s.radii[2] || return false
    θmin, θmax = extrema(s.angles)
    return mod(atan(offset[2], offset[1]) - θmin, 2pi) <= θmax - θmin
end
in_clip_region(p, r::Rect2) = p in r
function in_clip_region(p, shape)
    corners = clip_triangles(shape)
    return any(1:3:length(corners)) do i
        return Point2f(p) in Triangle(corners[i], corners[i + 1], corners[i + 2])
    end
end

function rounded_out(rect::Rect2, padding = 0)
    mini = floor.(Int, minimum(rect)) .- padding
    maxi = ceil.(Int, maximum(rect)) .+ padding
    return Rect2i(mini, maxi .- mini)
end

function bounds_in_figure_px(scene::Scene, bounds::Rect2, padding = 0)
    M = cumulative_frame_transform(scene)
    in_viewport = Rect2d(minimum(bounds) .+ minimum(viewport(scene)[]), widths(bounds))
    M == Mat3f(I) && return rounded_out(in_viewport, padding)
    corners = map(p -> Point2d(transform_px(M, p)), coordinates(in_viewport))
    return rounded_out(Rect2d(corners), 1)
end

function viewport_bounds_in_figure_px(scene::Scene)
    area = viewport(scene)[]
    (has_identity_frame(scene) || any(<(0), widths(area))) && return area
    return bounds_in_figure_px(scene, Rect2d(Vec2d(0), widths(area)))
end

function clip_bounds_in_figure_px(scene::Scene)::Rect2i
    scene.clip[] === automatic && return viewport_bounds_in_figure_px(scene)
    region = clip_region(scene)
    isnothing(region) && return viewport(root(scene))[]
    antialiasing_padding = region isa Rect2 ? 0 : 1
    return bounds_in_figure_px(scene, clip_bounds(region), antialiasing_padding)
end

"""
    visible_layout_area(scene)

The part of the figure in which `scene` can be visible, in the untransformed
pixels that viewports and layout bounding boxes are given in.
"""
function visible_layout_area(scene::Scene)
    corners = coordinates(Rect2d(effective_clip(scene)))
    return Rect2d([figure_px_to_scene_px(scene, corner) for corner in corners])
end

function is_inside_clip_regions(scene::Scene, position)
    while true
        region = clip_region(scene)
        in_viewport = figure_px_to_scene_px(scene, position) .- minimum(viewport(scene)[])
        isnothing(region) || in_clip_region(in_viewport, region) || return false
        isroot(scene) && return true
        scene = parent(scene)
    end
    return
end

################################################################################
### Rendering decisions
################################################################################

"""
    stays_in_viewport(scene)

Whether everything visible of `scene` is inside its untransformed viewport.
"""
function stays_in_viewport(scene::Scene)
    has_identity_frame(scene) || return false
    scene.clip[] === automatic && return true
    clip, area = effective_clip(scene), viewport(scene)[]
    return all(minimum(clip) .>= minimum(area)) && all(maximum(clip) .<= maximum(area))
end

"""
    clips_to_bounds(scene)

Whether `effective_clip` describes the clip region of `scene` exactly.
"""
function clips_to_bounds(scene::Scene)
    scene.clip[] === automatic && return has_identity_frame(scene)
    region = clip_region(scene)
    return isnothing(region) || (region isa Rect2 && region == rounded_out(region) && has_identity_frame(scene))
end

"""
    needs_group(scene)

Whether `scene` and its descendants have to be blended into the image as a group,
because of their `alpha` or a clip region that is not a pixel rectangle.
"""
needs_group(scene::Scene) = scene.alpha[] < 1 || !clips_to_bounds(scene)
