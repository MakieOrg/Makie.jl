function initialize_block!(m::Modal)
    blockscene = m.blockscene

    # Modal floats above the whole figure; it is constructed as `Modal(fig)`
    # without a grid position, so the blockscene's viewport is the full figure.
    add_input!(m, :viewport, blockscene.viewport)

    # Overlay scene: full-figure, translucent backdrop drawn as a plot. The
    # default `zindex` renders it above regular content.
    # `captures_mouse = true` makes it the pointer cover for the whole window
    # while visible, so sibling scenes cannot receive pointer events.
    overlay = Scene(
        blockscene; clear = false,
        viewport = blockscene.viewport, visible = m.open
    )
    campixel!(overlay; absolute = true)
    overlay.captures_mouse = true
    m.overlay = overlay

    map!(Rect2f, m, :viewport, :backdrop_rect)
    backdrop = poly!(overlay, m.backdrop_rect; color = m.backdrop_color, strokewidth = 0)
    translate!(backdrop, 0, 0, -2)

    # Body sizing: content-driven (floored at min_size) unless width/height
    # are fixed numbers. The content size comes from the inner ScrollArea,
    # which is placed in the body and so only exists further down.
    add_input!(m, :content_autosize, Vec2f(0, 0))
    # place the body along a viewport axis by `halign`/`valign` (`:left`/`:center`/
    # `:right`, `:bottom`/`:center`/`:top`, or a 0..1 fraction), inset by `margin`.
    modaloffset(a::Symbol, avail, sz, margin) =
        a in (:left, :bottom) ? Float32(margin) :
        a in (:right, :top) ? max(avail - sz - margin, margin) :
        round((avail - sz) / 2)
    modaloffset(a::Real, avail, sz, margin) = clamp(round(Float32(a) * (avail - sz)), 0.0f0, max(avail - sz, 0.0f0))
    map!(
        m, [
            :viewport, :content_autosize, :width, :height, :min_size, :max_size,
            :contentpadding, :header_height, :halign, :valign,
        ], :body_rect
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

    map!(m, [:body_rect, :cornerradius, :cornersegments], :body_poly) do r, cr, cs
        return roundedrectvertices(r, min(Float32(cr), minimum(widths(r)) / 2), cs)
    end
    shadow = shadowplot!(overlay, m.body_rect; shadow = m.shadow, cornerradius = m.cornerradius, inspectable = false)
    translate!(shadow, 0, 0, -1.5)
    body = poly!(
        overlay, m.body_poly;
        color = m.color, strokecolor = m.strokecolor, strokewidth = m.strokewidth
    )
    translate!(body, 0, 0, -1)

    # Header: title, separator line, close ×
    map!(m, [:body_rect, :contentpadding, :header_height], :title_pos) do r, pad, hh
        return Point2f(left(r) + pad, top(r) - hh / 2)
    end
    titleplot = text!(
        overlay, m.title_pos; text = m.title, font = m.titlefont,
        fontsize = m.titlesize, color = m.titlecolor,
        align = (:left, :center)
    )
    translate!(titleplot, 0, 0, 2)

    map!(m, [:body_rect, :header_height], :separator) do r, hh
        y = top(r) - hh
        return Point2f[(left(r), y), (right(r), y)]
    end
    sep = lines!(overlay, m.separator; color = m.separator_color, linewidth = 1)
    translate!(sep, 0, 0, 2)

    map!(m, [:body_rect, :header_height], :close_rect) do r, hh
        inset = hh / 4
        sz = hh - 2inset
        return Rect2f(right(r) - hh + inset, top(r) - hh + inset, sz, sz)
    end
    map!(m, :close_rect, :close_segments) do r
        pad = widths(r)[1] / 4
        x0, y0 = minimum(r) .+ pad
        x1, y1 = maximum(r) .- pad
        return Point2f[(x0, y0), (x1, y1), (x0, y1), (x1, y0)]
    end
    add_input!(m, :close_hovered, false)
    map!(m, [:close_hovered, :closecolor, :closecolor_hover], :close_color) do h, c, ch
        return to_color(h ? ch : c)
    end
    closeplot = linesegments!(overlay, m.close_segments; color = m.close_color, linewidth = 1.5)
    translate!(closeplot, 0, 0, 2)

    # Content: a ScrollArea parented under the overlay, so it shares the cover's
    # subtree and keeps receiving events while the modal is open. `scrollable =
    # false` — the body clips to the dialog but doesn't scroll; nest a
    # `ScrollArea` in the content for a scrollable region.
    map!(m, [:body_rect, :contentpadding, :header_height], :content_bbox) do r, pad, hh
        return round_to_IRect2D(
            Rect2f(left(r) + pad, bottom(r) + pad, widths(r)[1] - 2pad, widths(r)[2] - hh - 2pad)
        )
    end
    content = ScrollArea(
        overlay; bbox = ComputePipeline.get_observable!(m.content_bbox),
        scrollable = false, visible = m.open, contentpadding = 0
    )
    m.content = content
    m.container = Container(content[1, 1]; halign = :left, valign = :top)
    # Forward `modal[row, col]` to the content layout.
    m.layout = m.container.layout
    on(blockscene, content.contentsize) do cs
        cs == m.content_autosize[] || update!(m; content_autosize = cs)
        return
    end

    # Interaction: close on ×, optionally close on backdrop click. Registered
    # on the shared events; inert while closed.
    e = events(blockscene)
    on(blockscene, e.mouseposition; priority = 90) do mp
        hovered = is_mouse_target(overlay) && Point2f(mp) in m.close_rect[]
        hovered == m.close_hovered[] || update!(m; close_hovered = hovered)
        return Consume(false)
    end
    on(blockscene, e.mousebutton; priority = 90) do ev
        (ev.button == Mouse.left && ev.action == Mouse.press && is_mouse_target(overlay)) || return Consume(false)
        mp = Point2f(e.mouseposition[])
        if mp in m.close_rect[]
            close!(m)
            return Consume(true)
        elseif m.dismiss_on_backdrop_click[] && !(mp in m.body_rect[])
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
free(m::Modal) = delete!(m.container)


"""
    replace_content!(f, m::Modal; reuse = false)

Clear the modal's content and rebuild it by calling `f(content)`, then
resize the modal to the new content.

With `reuse = true`, use the keyed rebuild and callback lifetime described by
[`replace_content!(f, container::Container)`](@ref).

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
    container = m.container
    if reuse
        replace_content!(f, container)
        return m
    end
    free(container)
    layout = container.layout
    for c in copy(contents(layout))
        delete_content!(c)
    end
    trim!(layout)
    f(container)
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
