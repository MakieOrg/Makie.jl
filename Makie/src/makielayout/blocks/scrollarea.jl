"""
    refresh_contentsize!(sa::ScrollArea)

Recompute `sa.contentsize` from the content layout's intrinsic size and
return it. Normally driven by the layout's `computedbbox`; call it
directly to resynchronise after rebuilding content in place.
"""
function refresh_contentsize!(sa::ScrollArea)
    layout = sa.layout
    dw = GridLayoutBase.determinedirsize(layout, GridLayoutBase.Col())
    dh = GridLayoutBase.determinedirsize(layout, GridLayoutBase.Row())
    cw = dw === nothing ? 0.0f0 : Float32(dw)
    ch = dh === nothing ? 0.0f0 : Float32(dh)
    sa.contentsize[] = Vec2f(cw, ch)
    return sa.contentsize[]
end

"""
    clip_content!(sa::ScrollArea)

Hide blocks outside the scroll viewport. Call this after replacing the layout
content, once the new blocks have been positioned.
"""
function clip_content!(sa::ScrollArea)
    sa.visible[] || return
    vp = sa.scene.viewport[]
    (widths(vp)[1] <= 0 || widths(vp)[2] <= 0) && return
    stack = flatten_layout_content(sa.layout)
    while !isempty(stack)
        block = pop!(stack)
        append!(stack, flatten_layout_content(block))
        bb = block.layoutobservables.computedbbox[]
        all(isfinite, bb.origin) && all(isfinite, bb.widths) || continue
        outside = bb.origin[1] + bb.widths[1] < left(vp) || bb.origin[1] > right(vp) ||
            bb.origin[2] + bb.widths[2] < bottom(vp) || bb.origin[2] > top(vp)
        outside ? hide!(block) : unhide!(block)
    end
    return
end

function initialize_block!(sa::ScrollArea)
    blockscene = sa.blockscene

    content_area = lift(round_to_IRect2D, blockscene, sa.layoutobservables.computedbbox)

    # Unwrap the Compute graph node into a plain Observable{Bool} for the
    # parts of the API that expect one (Scene's `visible`).
    is_visible = lift(identity, blockscene, sa.visible)

    # Share the parent's `Events`: the scene-stacking event router
    # (`receives_events`, honored by `mouse_over_scene`/`addmouseevents!`) keeps
    # hidden subtrees inert, so no separate `Events`/event forwarding is needed.
    scene = Scene(blockscene; camera = campixel!, viewport = content_area, visible = is_visible, clear = false)
    sa.scene = scene

    poly!(
        blockscene, content_area;
        color = sa.backgroundcolor, visible = is_visible
    )

    sa.scroll = Observable(Vec2f(0, 0); ignore_equal_values = true)
    sa.contentsize = Observable(Vec2f(0, 0); ignore_equal_values = true)

    layout_bbox = Observable(Rect2f(0, 0, 1, 1); ignore_equal_values = true)
    # TOP-LEFT, not centred. A GridLayout defaults to `valign = :center`, so
    # content that does not fill a scroll region floated in the middle of it —
    # and the taller the region, the further from where the user is reading. When
    # content DOES overflow, the alignment makes no difference, so this only ever
    # affects the short case, where centring was never the intent.
    layout = GridLayout(; bbox = layout_bbox, valign = :top, halign = :left)
    layout.parent = scene
    sa.layout = layout

    on(blockscene, sa.contentpadding; update = true) do pad
        sides = pad isa Number ? (pad, pad, pad, pad) : pad
        layout.alignmode[] = Outside(to_rectsides(sides))
        GridLayoutBase.update!(layout)
        return
    end

    # Scrollbars: each bar's geometry (see `ScrollbarGeometry`), set in
    # `update_scrollbars!`. The track rectangles are drawn in
    # `sa.scrollbar_color`, transparent by default; the thumbs are capsules.
    vbar = Observable(ScrollbarGeometry(true, Rect2f(0, 0, 0, 0), 0, 0, 0))
    hbar = Observable(ScrollbarGeometry(false, Rect2f(0, 0, 0, 0), 0, 0, 0))
    vvis = Observable(false; ignore_equal_values = true)
    hvis = Observable(false; ignore_equal_values = true)
    vthumb_color = Observable(to_color(sa.scrollbar_thumb_color[]))
    hthumb_color = Observable(to_color(sa.scrollbar_thumb_color[]))
    for (bar, vis, thumb_color) in ((vbar, vvis, vthumb_color), (hbar, hvis, hthumb_color))
        shown = lift(&, is_visible, vis)
        poly!(blockscene, lift(g -> g.track, blockscene, bar); color = sa.scrollbar_color, visible = shown)
        poly!(blockscene, lift(thumb_capsule, blockscene, bar); color = thumb_color, visible = shown)
    end

    function update_scrollbars!()
        ca = scene.viewport[]
        cs = sa.contentsize[]
        sc = sa.scroll[]
        sbsize = Float32(sa.scrollbar_size[])
        vw, vh = Float32.(widths(ca))
        cw, ch = max(cs[1], vw), max(cs[2], vh)
        vbar[] = ScrollbarGeometry(true, Rect2f((right(ca) - sbsize, bottom(ca)), (sbsize, vh)), ch, vh, sc[2])
        hbar[] = ScrollbarGeometry(false, Rect2f((left(ca), bottom(ca)), (vw, sbsize)), cw, vw, sc[1])
        # With `scrollable = false` the area still clips its content, but shows
        # no scrollbars and takes no scroll input — a plain clipped panel.
        vvis[] = sa.scrollable[] && is_scrollable(vbar[])
        hvis[] = sa.scrollable[] && is_scrollable(hbar[])
        return
    end

    onany(blockscene, content_area, sa.scroll, sa.contentsize, sa.scrollable) do ca, sc, cs, _scrollable
        vw, vh = Float32.(widths(ca))
        cw, ch = max(cs[1], vw), max(cs[2], vh)
        max_sx, max_sy = max(0.0f0, cw - vw), max(0.0f0, ch - vh)
        sx = clamp(sc[1], 0.0f0, max_sx)
        sy = clamp(sc[2], 0.0f0, max_sy)
        if sx != sc[1] || sy != sc[2]
            sa.scroll[] = Vec2f(sx, sy)
            return
        end
        top_edge = top(ca) + sy
        left_edge = left(ca) - sx
        layout_bbox[] = Rect2f(Point2f(left_edge, top_edge - ch), Vec2f(cw, ch))
        update_scrollbars!()
        return
    end

    on(blockscene, layout.layoutobservables.computedbbox) do _
        refresh_contentsize!(sa)
        return
    end

    # Wheel scrolling runs below the default priority so an inner block (e.g.
    # an Axis zoom-on-scroll handler at priority 0) gets the event first; the
    # area only scrolls when nothing else consumed. Since the events are shared
    # with the parent, it also checks `mouse_over_scene(scene)` so stacked areas
    # don't all scroll on every wheel event.
    on(blockscene, scene.events.scroll; priority = -1) do (dx, dy)
        sa.scrollable[] || return Consume(false)
        mouse_over_scene(scene) || return Consume(false)
        cs = sa.contentsize[]
        ca = scene.viewport[]
        vw, vh = Float32.(widths(ca))
        cw, ch = max(cs[1], vw), max(cs[2], vh)
        (cw <= vw && ch <= vh) && return Consume(false)
        step = Float32(sa.scroll_speed[])
        sa.scroll[] = Vec2f(sa.scroll[][1] + step * dx, sa.scroll[][2] - step * dy)
        return Consume(true)
    end

    # The bar being dragged, with the pointer's coordinate along it and the
    # scroll position when the drag started.
    drag_state = Ref{Union{Nothing, Tuple{Observable{ScrollbarGeometry}, Float32, Float32}}}(nothing)
    # If the area becomes invisible mid-drag (e.g. a Tab switch), or the backend
    # ever drops the mouse-release, the drag must be cleared so the next
    # mouse-move doesn't keep scrolling.
    on(blockscene, is_visible) do v
        v || (drag_state[] = nothing)
        return
    end
    # Keep child blocks' visibility in sync with the scroll area — RECURSIVELY
    # (nested ScrollAreas/blocks carry their own layouts). Show: unhide any child
    # whose `scene.visible` was kept `false` because `unhide!` saw the parent
    # scene as invisible during block construction. Hide: `hide!` every child,
    # because a block's mouse machinery gates on its OWN blockscene.visible —
    # without this, widgets of a hidden scroll area keep consuming clicks meant
    # for whatever is shown in the same place (e.g. two panels sharing a dock
    # slot: the hidden panel's buttons steal the visible panel's clicks).
    on(blockscene, is_visible) do v
        stack = flatten_layout_content(sa.layout)
        while !isempty(stack)
            block = pop!(stack)
            append!(stack, flatten_layout_content(block))
            v ? unhide!(block) : hide!(block)
        end
        v && clip_content!(sa)
        return
    end

    # Cull whole blocks even on backends that only scissor to each scene's viewport.
    onany(blockscene, layout_bbox, scene.viewport) do _, _
        clip_content!(sa)
        return
    end
    on(blockscene, blockscene.events.mousebutton) do ev
        ev.action == Mouse.release && (drag_state[] = nothing)
        return Consume(false)
    end
    # The part of a shown bar under `pos` (`:thumb`, `:track` or `:none`) and that bar.
    function bar_at(pos)
        (is_visible[] && sa.scrollable[]) || return (:none, nothing)
        for (bar, vis) in ((vbar, vvis), (hbar, hvis))
            vis[] || continue
            part = scrollbar_part(bar[], pos)
            part === :none || return (part, bar)
        end
        return (:none, nothing)
    end
    scroll_along!(bar, p) =
        (sa.scroll[] = bar[].vertical ? Vec2f(sa.scroll[][1], p) : Vec2f(p, sa.scroll[][2]))

    on(blockscene, blockscene.events.mouseposition; priority = 60) do pos
        is_visible[] || return Consume(false)
        _, hovered = mouse_over_scene(scene) ? bar_at(pos) : (:none, nothing)
        dragged = isnothing(drag_state[]) ? nothing : drag_state[][1]
        for (bar, thumb_color) in ((vbar, vthumb_color), (hbar, hthumb_color))
            active = bar === hovered || bar === dragged
            thumb_color[] = to_color(active ? sa.scrollbar_thumb_color_active[] : sa.scrollbar_thumb_color[])
        end
        isnothing(dragged) && return Consume(false)
        _, anchor, anchor_position = drag_state[]
        scroll_along!(dragged, dragged_position(dragged[], anchor, anchor_position, pos))
        return Consume(true)
    end

    on(blockscene, blockscene.events.mousebutton; priority = 60) do ev
        is_visible[] || return Consume(false)
        if ev.button == Mouse.left && ev.action == Mouse.press && mouse_over_scene(scene)
            pos = blockscene.events.mouseposition[]
            part, bar = bar_at(pos)
            if part === :thumb
                drag_state[] = (bar, along(bar[], pos), bar[].position)
                return Consume(true)
            elseif part === :track
                scroll_along!(bar, paged_position(bar[], pos))
                return Consume(true)
            end
        elseif ev.button == Mouse.left && ev.action == Mouse.release
            drag_state[] = nothing
        end
        return Consume(false)
    end

    notify(sa.layoutobservables.suggestedbbox)
    return
end

content_scene(sa::ScrollArea) = sa.scene

# The generic `hide!` (e.g. a parent ScrollArea's child walk hiding a NESTED
# scroll area) force-sets `sa.scene.visible[] = false`, overriding the reactive
# binding from `sa.visible` — and nothing re-fires that binding on re-show, so
# the content scene would stay invisible forever and every child `unhide!`
# early-returns on the invisible parent. Re-SYNC the scene with its bound state
# here instead of blindly forcing `true`: a nested scroll area whose own
# `visible` is false stays hidden, one that should show gets its scene back
# BEFORE the walk reaches its children (the walk is parent-first).
function unhide!(sa::ScrollArea)
    sa.blockscene.visible[] || (sa.blockscene.visible[] = true)
    want = sa.visible[]
    sa.scene.visible[] == want || (sa.scene.visible[] = want)
    return
end

# Recurse into the area's layout so blocks placed inside get their pre-display
# updates (auto axis limits etc.).
function update_state_before_display!(sa::ScrollArea)
    return update_state_before_display!(sa.layout)
end
