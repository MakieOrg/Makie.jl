"""
    BoxShadow(; offset = (0, -4), blur = 16, color = (:black, 0.35))

The `shadow` of a block like `Box`, `Menu` or `Modal`, comparable to `box-shadow` in CSS.

- `offset` moves the shadow in pixels.
- `blur` is the approximate width in pixels over which the edge of the shadow fades out.
- `color` is the color of the shadow where it is not faded out.

```julia
Box(f[1, 1], cornerradius = 8, shadow = BoxShadow(blur = 24))
```
"""
struct BoxShadow
    offset::Vec2f
    blur::Float32
    color::RGBAf
    function BoxShadow(offset, blur, color)
        blur >= 0 || throw(ArgumentError("The blur of a BoxShadow must not be negative, but is $blur."))
        return new(Vec2f(offset), blur, to_color(color))
    end
end
BoxShadow(; offset = (0, -4), blur = 16, color = (:black, 0.35)) = BoxShadow(offset, blur, color)

# The Gaussian is negligible further out, in standard deviations
const SHADOW_REACH = 3

# How far the shadow continues below the body in pixels, whose antialiased edge would
# otherwise show a gap
const SHADOW_OVERLAP = 0.5

blur_sigma(shadow::BoxShadow) = max(shadow.blur / 2, 0.5)
shadow_reach(shadow::BoxShadow) = SHADOW_REACH * blur_sigma(shadow) + norm(shadow.offset)

# Corner radii go clockwise from the top right, like the `cornerradius` of `Box`
struct RoundedRect
    rect::Rect2d
    radii::NTuple{4, Float64}
    function RoundedRect(rect, radii::NTuple{4, Real})
        largest = max(0, minimum(widths(rect)) / 2)
        return new(rect, min.(radii, largest))
    end
end
RoundedRect(rect, radius::Real) = RoundedRect(rect, ntuple(_ -> radius, 4))

function inset(shape::RoundedRect, distance)
    rect = Rect2d(minimum(shape.rect) .+ distance, widths(shape.rect) .- 2distance)
    return RoundedRect(rect, max.(shape.radii .- distance, 0))
end

function corner_inset(y, r_top, r_bottom, rect)
    radius, depth = y > top(rect) - r_top ? (r_top, y - top(rect) + r_top) : (r_bottom, bottom(rect) + r_bottom - y)
    return depth > 0 ? radius - sqrt(max(0, radius^2 - depth^2)) : 0.0
end

"""
    blurred_coverage(shape::RoundedRect, position, sigma)

The value at `position` of `shape` convolved with a Gaussian. This is exact along x, and
integrated numerically along y.
"""
function blurred_coverage(shape::RoundedRect, position, sigma)
    (; rect, radii) = shape
    x, y = position
    y0, y1 = max(bottom(rect), y - 4sigma), min(top(rect), y + 4sigma)
    y0 < y1 || return 0.0
    n = 32
    step = (y1 - y0) / n
    return sum(1:n) do i
        yi = y0 + (i - 0.5) * step
        x0 = left(rect) + corner_inset(yi, radii[4], radii[3], rect)
        x1 = right(rect) - corner_inset(yi, radii[1], radii[2], rect)
        covered_x = normcdf((x1 - x) / sigma) - normcdf((x0 - x) / sigma)
        return covered_x * normpdf((yi - y) / sigma) * step / sigma
    end
end

casts_shadow(shape::RoundedRect) = minimum(widths(shape.rect)) > 2SHADOW_OVERLAP

function shadow_bounds(shape::RoundedRect, shadow::BoxShadow)
    reach = shadow_reach(shadow)
    return Rect2d(minimum(shape.rect) .- reach, widths(shape.rect) .+ 2reach)
end

function shadow_color(shape::RoundedRect, shadow::BoxShadow, position)
    coverage = blurred_coverage(shape, position - shadow.offset, blur_sigma(shadow))
    return RGBAf(Colors.color(shadow.color), coverage * alpha(shadow.color))
end

# The shadow only varies along an edge within `reach` of its ends
function edge_positions(len, reach, spacing)
    steps(distance) = clamp(ceil(Int, distance / spacing), 1, 64)
    len <= 2reach && return collect(range(0, len, steps(len) + 1))
    near_start = range(0, reach, steps(reach) + 1)
    return [near_start; len .- reverse(near_start)]
end

"""
    outline(shape::RoundedRect, reach, spacing)

Points along the edge of `shape` and the normals there, counterclockwise. Corners are fans
of normals, also if their radius is 0.
"""
function outline(shape::RoundedRect, reach, spacing)
    (; rect, radii) = shape
    corners = (topright(rect), topleft(rect), bottomleft(rect), bottomright(rect))
    radii = radii[[1, 4, 3, 2]]
    points, normals = Point2d[], Vec2d[]
    for i in 1:4
        next = mod1(i + 1, 4)
        inwards(k) = radii[k] * Vec2d(k in (1, 4) ? -1 : 1, k in (1, 2) ? -1 : 1)
        for angle in range((i - 1) * pi / 2, i * pi / 2, 12)
            normal = Vec2d(reverse(sincos(angle)))
            push!(points, corners[i] + inwards(i) + radii[i] * normal)
            push!(normals, normal)
        end
        normal = last(normals)
        edge_start = last(points)
        edge = corners[next] + inwards(next) + radii[next] * normal - edge_start
        len = norm(edge)
        len > 0 || continue
        for position in edge_positions(len, reach, spacing)[2:(end - 1)]
            push!(points, edge_start + position / len * edge)
            push!(normals, normal)
        end
    end
    return points, normals
end

"""
    shadow_mesh(shape::RoundedRect, shadow::BoxShadow)

Rings of triangles around `shape`, which leave out the shape itself so that the shadow
doesn't show through it. Returns the vertices, faces and vertex colors.
"""
function shadow_mesh(shape::RoundedRect, shadow::BoxShadow)
    vertices, triangles, colors = Point2f[], GLTriangleFace[], RGBAf[]
    casts_shadow(shape) || return vertices, triangles, colors

    spacing = blur_sigma(shadow) / 2
    reach = shadow_reach(shadow)
    points, normals = outline(inset(shape, SHADOW_OVERLAP), reach + maximum(shape.radii), spacing)
    distances = range(0, reach, clamp(ceil(Int, reach / spacing), 2, 64) + 1)
    for distance in distances, (point, normal) in zip(points, normals)
        position = point + distance * normal
        push!(vertices, position)
        push!(colors, shadow_color(shape, shadow, position))
    end

    n = length(points)
    for ring in 0:(length(distances) - 2), i in 1:n
        inner, inner_next = ring * n + i, ring * n + mod1(i + 1, n)
        push!(triangles, (inner, inner + n, inner_next + n), (inner, inner_next + n, inner_next))
    end
    return vertices, triangles, colors
end
shadow_mesh(::RoundedRect, ::Nothing) = (Point2f[], GLTriangleFace[], RGBAf[])

"""
Plots the shadow that a block casts around its body.

## Arguments

* `rect` A `Rect2` with the area of the body in pixels.
"""
@recipe_internal ShadowPlot (rect::Rect2,) begin
    "The `BoxShadow`, or `nothing`."
    shadow = BoxShadow()
    "The radius of the corners of `rect`. One number is for all four corners, four numbers for going clockwise from top-right."
    cornerradius = 0
    mixin_generic_plot_attributes()...
end

function plot!(plot::ShadowPlot)
    map!(plot, [:rect, :cornerradius, :shadow], [:vertices, :triangles, :colors]) do rect, cornerradius, shadow
        return shadow_mesh(RoundedRect(rect, cornerradius), shadow)
    end
    return mesh!(
        plot, plot.vertices, plot.triangles;
        color = plot.colors, shading = NoShading, generic_plot_attributes(plot)...
    )
end

"""
    is_pickable(plot)

Whether a primitive plot can be picked. Otherwise, `pick` finds what is below it.
"""
is_pickable(plot::Plot) = !(parent(plot) isa ShadowPlot)
