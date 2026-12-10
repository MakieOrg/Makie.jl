function initialize_block!(m::Modal)
    blockscene = m.blockscene

    # Modal floats above the whole figure; it is constructed as `Modal(fig)`
    # without a grid position, so the blockscene's viewport is the full figure.
    is_open = lift(identity, blockscene, m.open)

    # Overlay scene: full-figure, translucent backdrop drawn as a plot. The
    # default `zindex` renders it above regular content.
    # `captures_mouse = true` makes it the pointer cover for the whole window
    # while visible, so sibling scenes cannot receive pointer events.
    overlay = Scene(
        blockscene; clear = false,
        viewport = blockscene.viewport, visible = is_open
    )
    campixel!(overlay; absolute = true)
    overlay.captures_mouse = true
    m.overlay = overlay

    backdrop_rect = lift(vp -> Rect2f(vp), blockscene, blockscene.viewport)
    backdrop = poly!(overlay, backdrop_rect; color = m.backdrop_color, strokewidth = 0, inspectable = false)
    translate!(backdrop, 0, 0, -2)

    # Body sizing: content-driven (floored at min_size) unless width/height
    # are fixed numbers. The content autosize comes from the inner ScrollArea.
    content_autosize = Observable(Vec2f(0, 0); ignore_equal_values = true)
    # place the body along a viewport axis by `halign`/`valign` (`:left`/`:center`/
    # `:right`, `:bottom`/`:center`/`:top`, or a 0..1 fraction), inset by `margin`.
    modaloffset(a::Symbol, avail, sz, margin) =
        a in (:left, :bottom) ? Float32(margin) :
        a in (:right, :top) ? max(avail - sz - margin, margin) :
        round((avail - sz) / 2)
    modaloffset(a::Real, avail, sz, margin) = clamp(round(Float32(a) * (avail - sz)), 0.0f0, max(avail - sz, 0.0f0))
    body_rect = lift(
        blockscene, blockscene.viewport, content_autosize,
        m.width, m.height, m.min_size, m.max_size, m.contentpadding, m.header_height,
        m.halign, m.valign
    ) do vp, asz, w, h, msz, xsz, pad, hh, ha, va
        bw = w isa Number ? Float32(w) : max(Float32(msz[1]), asz[1] + 2pad)
        bh = h isa Number ? Float32(h) : max(Float32(msz[2]), asz[2] + hh + 2pad)
        bw = min(bw, Float32(xsz[1]))
        bh = min(bh, Float32(xsz[2]))
        bw = min(bw, Float32(widths(vp)[1]))
        bh = min(bh, Float32(widths(vp)[2]))
        x = vp.origin[1] + modaloffset(ha, widths(vp)[1], bw, 2pad)
        y = vp.origin[2] + modaloffset(va, widths(vp)[2], bh, 2pad)
        return Rect2f(x, y, bw, bh)
    end

    body_poly = lift(blockscene, body_rect, m.cornerradius, m.cornersegments) do r, cr, cs
        return roundedrectvertices(r, min(Float32(cr), minimum(widths(r)) / 2), cs)
    end
    body = poly!(
        overlay, body_poly;
        color = m.color, strokecolor = m.strokecolor, strokewidth = m.strokewidth,
        inspectable = false
    )
    translate!(body, 0, 0, -1)

    # Header: title, separator line, close ×
    title_pos = lift(blockscene, body_rect, m.contentpadding, m.header_height) do r, pad, hh
        return Point2f(left(r) + pad, top(r) - hh / 2)
    end
    titleplot = text!(
        overlay, title_pos; text = m.title, font = m.titlefont,
        fontsize = m.titlesize, color = m.titlecolor,
        align = (:left, :center), inspectable = false
    )
    translate!(titleplot, 0, 0, 2)

    separator = lift(blockscene, body_rect, m.header_height) do r, hh
        y = top(r) - hh
        return Point2f[(left(r), y), (right(r), y)]
    end
    sep = lines!(overlay, separator; color = m.separator_color, linewidth = 1, inspectable = false)
    translate!(sep, 0, 0, 2)

    close_rect = lift(blockscene, body_rect, m.header_height) do r, hh
        inset = hh / 4
        sz = hh - 2inset
        return Rect2f(right(r) - hh + inset, top(r) - hh + inset, sz, sz)
    end
    close_segments = lift(blockscene, close_rect) do r
        pad = widths(r)[1] / 4
        x0, y0 = minimum(r) .+ pad
        x1, y1 = maximum(r) .- pad
        return Point2f[(x0, y0), (x1, y1), (x0, y1), (x1, y0)]
    end
    close_hovered = Observable(false; ignore_equal_values = true)
    close_color = lift(blockscene, close_hovered, m.closecolor, m.closecolor_hover) do h, c, ch
        return to_color(h ? ch : c)
    end
    closeplot = linesegments!(overlay, close_segments; color = close_color, linewidth = 1.5, inspectable = false)
    translate!(closeplot, 0, 0, 2)

    # Content: a ScrollArea parented under the overlay, so it shares the cover's
    # subtree and keeps receiving events while the modal is open. `scrollable =
    # false` — the body clips to the dialog but doesn't scroll; nest a
    # `ScrollArea` in the content for a scrollable region.
    content_bbox = lift(blockscene, body_rect, m.contentpadding, m.header_height) do r, pad, hh
        return round_to_IRect2D(
            Rect2f(left(r) + pad, bottom(r) + pad, widths(r)[1] - 2pad, widths(r)[2] - hh - 2pad)
        )
    end
    content = ScrollArea(overlay; bbox = content_bbox, scrollable = false, visible = is_open, contentpadding = 0)
    m.content = content
    # Forward `modal[row, col]` to the content layout.
    m.layout = content.layout
    on(blockscene, content.contentsize) do cs
        content_autosize[] = cs
        return
    end

    # Interaction: close on ×, optionally close on backdrop click. Registered
    # on the shared events; inert while closed.
    e = events(blockscene)
    on(blockscene, e.mouseposition; priority = 90) do mp
        close_hovered[] = is_mouseinside(overlay; interactive = true) && Point2f(mp) in close_rect[]
        return Consume(false)
    end
    on(blockscene, e.mousebutton; priority = 90) do ev
        (ev.button == Mouse.left && ev.action == Mouse.press && is_mouseinside(overlay; interactive = true)) || return Consume(false)
        mp = Point2f(e.mouseposition[])
        if mp in close_rect[]
            close!(m)
            return Consume(true)
        elseif m.dismiss_on_backdrop_click[] && !(mp in body_rect[])
            close!(m)
            return Consume(true)
        end
        return Consume(false)
    end
    # Escape closes the topmost open modal: the one whose backdrop covers the
    # others. Below text editing (priority 60), which takes the Escape that
    # leaves a focused text field, so a second Escape closes the modal.
    on(blockscene, e.keyboardbutton; priority = 50) do ev
        (ev.key == Keyboard.escape && ev.action == Keyboard.press && m.open[] && m.dismiss_on_escape[]) ||
            return Consume(false)
        vp = overlay.viewport[]
        top = find_topmost_cover(root(overlay), origin(vp) .+ widths(vp) ./ 2)
        (isnothing(top) || !is_ancestor_or_equal(overlay, top)) && return Consume(false)
        close!(m)
        return Consume(true)
    end

    return
end

content_scene(m::Modal) = content_scene(m.content)
free(m::Modal) = free(m.content)


# `delete_layoutable!(::GridLayout)` only detaches the grid from its parent,
# because SpecApi reuses the layoutables inside it. Rebuilding content has to
# delete them, or the blocks of a nested grid keep their scenes and survive
# every rebuild, drawing on top of the new ones.
delete_content!(block::Block) = delete!(block)
function delete_content!(grid::GridLayout)
    for c in copy(contents(grid))
        delete_content!(c)
    end
    return delete_layoutable!(grid)
end

"""
    replace_content!(f, m::Modal; reuse = false)

Clear the modal's content and rebuild it by calling `f(content)`, then
resize the modal to the new content.

With `reuse = true`, use the keyed rebuild and callback lifetime described by
[`replace_content!(f, area::ScrollArea)`](@ref).

Deleting blocks leaves their rows and columns behind, so rebuilding
content in place accumulates empty tracks that push the remaining content
around. This removes the old content, trims those tracks, and refreshes
the size that `width`/`height = Auto()` depends on.

```julia
replace_content!(modal) do content
    for (i, name) in enumerate(names)
        Button(content[i, 1]; label = name)
    end
end
```
"""
function replace_content!(f, m::Modal; reuse = false)
    sf = m.content
    if reuse
        replace_content!(f, sf)
        return m
    end
    free(sf)
    layout = sf.layout
    for c in copy(contents(layout))
        delete_content!(c)
    end
    trim!(layout)
    f(sf)
    refresh_contentsize!(sf)
    # Blocks built by `f` were measured for culling before the layout placed
    # them, so re-check now that they have their final bboxes.
    clip_content!(sf)
    return m
end

"Show the modal."
open!(m::Modal) = (m.open = true; nothing)
"Hide the modal."
close!(m::Modal) = (m.open = false; nothing)
"Whether the modal is currently shown."
Base.isopen(m::Modal) = m.open[]

function update_state_before_display!(m::Modal)
    return update_state_before_display!(m.content)
end
