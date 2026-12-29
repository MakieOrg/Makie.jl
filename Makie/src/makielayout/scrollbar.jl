# Scrollbar geometry shared by the blocks that scroll: `ScrollArea` (positions in
# pixels) and `Table` (positions in rows). Each block draws its thumb and routes
# the mouse itself; these functions place the thumb and turn pointer positions
# into scroll positions.

"""
    ScrollbarGeometry(vertical, track, total, visible, position)

One scrollbar in its block's pixel space: the `track` it runs along, and the
content's `total` extent, the `visible` part of it and the scroll `position`,
all in the block's own units. Positions run from 0 to `total - visible`;
a vertical bar scrolls down, a horizontal one right, as the position grows.
"""
struct ScrollbarGeometry
    vertical::Bool
    track::Rect2f
    total::Float32
    visible::Float32
    position::Float32
end

max_position(g::ScrollbarGeometry) = max(0.0f0, g.total - g.visible)
is_scrollable(g::ScrollbarGeometry) = max_position(g) > 0
track_length(g::ScrollbarGeometry) = Float32(widths(g.track)[g.vertical ? 2 : 1])

"Thumb length in pixels: the visible share of the track, at least `min_length`."
thumb_length(g::ScrollbarGeometry; min_length = 20.0f0) =
    min(track_length(g), max(Float32(min_length), track_length(g) * g.visible / max(g.total, g.visible)))

"Pixels the thumb can travel."
thumb_travel(g::ScrollbarGeometry) = track_length(g) - thumb_length(g)

"The thumb's rectangle: at the track's start for position 0, at its end for the last one."
function thumb_rect(g::ScrollbarGeometry)
    t, len = g.track, thumb_length(g)
    maxpos = max_position(g)
    offset = maxpos > 0 ? clamp(g.position / maxpos, 0.0f0, 1.0f0) * thumb_travel(g) : 0.0f0
    return g.vertical ? Rect2f((left(t), top(t) - offset - len), (width(t), len)) :
        Rect2f((left(t) + offset, bottom(t)), (len, height(t)))
end

"The thumb as a capsule, for `poly!`."
thumb_capsule(g::ScrollbarGeometry) = thumb_capsule(thumb_rect(g))
thumb_capsule(r::Rect2) = roundedrectvertices(r, min(widths(r)...) / 2, 8)

"The pointer's coordinate along `g`, growing in the scrolling direction."
along(g::ScrollbarGeometry, pos) = g.vertical ? -Float32(pos[2]) : Float32(pos[1])

"`:thumb` or `:track` for a pointer at `pos` on a scrollable bar, else `:none`."
function scrollbar_part(g::ScrollbarGeometry, pos)
    is_scrollable(g) || return :none
    p = Point2f(pos)
    p in thumb_rect(g) && return :thumb
    p in g.track && return :track
    return :none
end

"""
Position after dragging the thumb from `anchor` (the pointer's [`along`](@ref)
coordinate when the drag started, at position `anchor_position`) to `pos`.
"""
function dragged_position(g::ScrollbarGeometry, anchor, anchor_position, pos)
    travel = thumb_travel(g)
    travel > 0 || return anchor_position
    moved = (along(g, pos) - anchor) * max_position(g) / travel
    return clamp(anchor_position + moved, 0.0f0, max_position(g))
end

"Position after a click on the track at `pos`: one page towards the click."
function paged_position(g::ScrollbarGeometry, pos)
    r = thumb_rect(g)
    middle = along(g, (r.origin .+ r.widths ./ 2))
    direction = along(g, pos) > middle ? 1 : -1
    return clamp(g.position + direction * g.visible, 0.0f0, max_position(g))
end
