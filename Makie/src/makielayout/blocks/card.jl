"""
Everything the card draws, in the order the layers stack: the card body's
rounded rect, the header bar on top of it, then the selection outline. Kept
together so `initialize_block!` reads as geometry-then-behaviour.
"""
struct CardVisuals
    card::Observable{Vector{Point2f}}
    header::Observable{Vector{Point2f}}
    outline::Observable{Vector{Point2f}}
end

"""
    Card(fig_or_scene; title = "Card", kwargs...)

A titled, foldable container: a header bar with a fold arrow, a title and an
accessory cell, over a body you fill like any layout — `Slider(card[1, 1];
...)`, `card[2, 1] = GridLayout()`, and so on. Put widgets in the header with
[`card_accessory`](@ref).

Two independent pieces of state, and the difference between them is the point
of this block:

  * `open` folds the BODY away. The header stays, so the card is still there to
    click on. This is disclosure.
  * `visible` takes the whole card out. Unlike `hide!`, which only stops a block
    from drawing and leaves its row sitting there at full height, a card with
    `visible = false` reports zero height to its parent layout, so the cards
    below it move up and close the hole. This is filtering.

The spacing BELOW a card is part of the card (`spacing`), not a gap in the
parent layout — so a hidden card takes its spacing with it and a filtered list
has no double gaps. Build the stack with `default_rowgap = 0` and let the cards
space themselves — `rowgap!(stack, 0)` only sets the gaps that exist when it is
called, so a card added later comes back with the default gap above it and one
hidden card's hole reopens.

```julia
fig = Figure()
stack = GridLayout(fig[1, 1]; valign = :top, default_rowgap = 0)
cards = [Card(stack[i, 1]; title = "Effect \$i") for i in 1:5]
Slider(cards[1][1, 1]; range = 0:0.01:1)
cards[3].visible = false     # rows 4 and 5 move up
cards[2].open = false        # header stays, body folds away
```

`headerclicks` counts presses on the header (after the fold arrow has had its
chance), which is what a list selects on.
"""
@Block Card begin
    scene::Scene                     # the whole card's scene — see `initialize_block!`
    bodyscene::Scene                 # nested under it, visible only while unfolded
    body::GridLayout                 # what `card[i, j]` indexes
    header::GridLayout               # the header's accessory cell
    headerclicks::Observable{Int}    # presses on the header bar, for selection
    userheight::Base.RefValue{Any}   # the `height` the user asked for, kept across a collapse
    @attributes begin
        "The card's title, drawn in the header bar."
        title = "Card"
        "Whether the body is unfolded. Folding leaves the header in place."
        open = true
        "Whether the card is shown AT ALL. `false` collapses it: no height, no spacing, no events."
        visible = true
        "Whether clicking the header folds and unfolds the card."
        foldable = true
        "Draw the card as selected — tinted header and an accent outline."
        selected = false
        "Background color of the card body."
        backgroundcolor = @inherit((:colors, :surface_subtle))
        "Background color of the header bar."
        headercolor = @inherit((:colors, :surface))
        "Background color of the header bar while selected."
        headercolor_selected = @inherit((:colors, :accent_subtle))
        "Color of the card's border."
        strokecolor = @inherit((:colors, :border))
        "Width of the card's border."
        strokewidth = 1
        "Color of the outline drawn when `selected`."
        selectioncolor = @inherit((:colors, :accent))
        "Width of the selection outline."
        selectionwidth = 2
        "Corner radius of the card and its header."
        cornerradius = 6
        "The `BoxShadow` around the card, or `nothing`."
        shadow = nothing
        "Height of the header bar in pixels."
        headerheight = 26
        "Color of the title text."
        titlecolor = @inherit((:colors, :text))
        "Font of the title text."
        titlefont = :bold
        "Size of the title text."
        titlesize = 13
        "Left inset of the fold arrow and title, in pixels."
        titleoffset = 9
        "Color of the fold arrow."
        arrowcolor = @inherit((:colors, :text_muted))
        "Padding inside the body, as a number or a (left, right, bottom, top) tuple."
        bodypadding = (10, 10, 10, 8)
        "Vertical space below the card. Part of the card, so hiding it removes the space too."
        spacing = 8
        "Controls if the parent layout can adjust to this element's width."
        tellwidth = false
        "Controls if the parent layout can adjust to this element's height."
        tellheight = true
        "The width setting of the card."
        width = nothing
        "The height setting of the card. `Auto()` sizes it to its content; a
        card that reported `nothing` here would tell its parent layout nothing
        at all, and the stack would have no height to give it."
        height = Auto()
    end
end

"""
    filter_cards!(predicate, stack::GridLayout, cards)

Set each card's `visible` to `predicate(card)` and update the layout once.

```julia
filter_cards!(stack, cards) do card
    occursin(query[], lowercase(card.title[]))
end
```
"""
function filter_cards!(predicate, stack::GridLayout, cards)
    GridLayoutBase.with_updates_suspended(stack) do
        for c in cards
            want = predicate(c)::Bool
            c.visible[] == want || (c.visible = want)
        end
    end
    return
end

"""
    card_accessory(card) -> GridPosition

Where a header widget goes: `Button(card_accessory(card); label = "×")`. The
accessory cell is right-aligned in the header bar and grows to the left, so a
row of them stays clear of the title.
"""
card_accessory(c::Card) = c.header[1, 1]

function initialize_block!(card::Card)
    blockscene = card.blockscene

    layout = init_layout!(card)
    card.body = GridLayout(layout[2, 1])
    card.headerclicks = Observable(0)
    card.userheight = Base.RefValue{Any}(card.height[])

    # The header is a Fixed row so the bar has the same height whether or not
    # anything is in its accessory cell. The card's bottom margin is padding on
    # the card's own layout rather than a gap in the parent's — that is what
    # makes the spacing travel with the card when it is hidden.
    on(blockscene, card.headerheight, update = true) do h
        rowsize!(layout, 1, Fixed(h))
        return
    end

    on(blockscene, card.spacing; update = true) do s
        layout.alignmode[] = Outside(0.0f0, 0.0f0, Float32(s), 0.0f0)
        GridLayoutBase.update!(layout)
        return
    end

    rowgap!(layout, 0)
    colsize!(layout, 1, Relative(1.0))

    # Header and body both inherit the card's visibility. Folding hides the body.
    add_input!(card, :computedbbox, card.layoutobservables.computedbbox)

    # The card's rect is its bbox minus the spacing row at the bottom: the
    # spacing is layout, not paint.
    map!(card, [:computedbbox, :spacing], :cardrect) do bb, sp
        s = min(Float32(sp), bb.widths[2])
        # y grows upward, so the spacing below the card is at the bottom of the
        # bbox and the paint starts above it.
        return Rect2f(Point2f(bb.origin[1], bb.origin[2] + s), Vec2f(bb.widths[1], bb.widths[2] - s))
    end

    map!(round_to_IRect2D, card, :cardrect, :contentarea)
    card.scene = Scene(
        blockscene; camera = campixel!, viewport = card.contentarea,
        visible = card.visible, clear = false
    )

    map!(card, [:contentarea, :headerheight], :bodyarea) do ca, hh
        h = max(Float32(ca.widths[2]) - Float32(hh), 0.0f0)
        return round_to_IRect2D(Rect2f(Point2f(ca.origin), Vec2f(ca.widths[1], h)))
    end
    card.bodyscene = Scene(
        card.scene; camera = campixel!, viewport = card.bodyarea,
        visible = lift(identity, blockscene, card.open), clear = false
    )
    card.body.parent = card.bodyscene

    # The header's own grid: [ arrow | title | accessory ]. The arrow and title
    # are drawn as text (they are decoration, and a Label here would fight the
    # header's fixed height), so the layout only has to hold the accessory cell
    # out of the title's way.
    headergl = GridLayout(layout[1, 1])
    Box(headergl[1, 1]; color = (:transparent, 0.0), strokewidth = 0, width = Auto(), height = 1, tellheight = false)

    # inset from the rounded corner, so an accessory button is not flush with it
    card.header = GridLayout(
        headergl[1, 2]; halign = :right, valign = :center,
        alignmode = Outside(0.0f0, 6.0f0, 0.0f0, 0.0f0)
    )
    card.header.parent = card.scene
    colsize!(headergl, 1, Auto(true, 1.0f0))
    colgap!(headergl, 0)

    # ---------------------------------------------------------------- geometry

    map!(card, [:cardrect, :headerheight], :headerrect) do r, hh
        h = min(Float32(hh), widths(r)[2])
        return Rect2f(Point2f(origin(r)[1], origin(r)[2] + widths(r)[2] - h), Vec2f(widths(r)[1], h))
    end

    map!(card, [:cardrect, :cornerradius], :cardpoly) do r, cr
        return roundedrectvertices(r, min(Float32(cr), min(widths(r)...) / 2), 12)
    end

    # The header shares the card's top corners and is SQUARE at the bottom, so
    # it meets the body without a seam — which `roundedrectvertices` cannot do,
    # its corners being all or nothing.
    map!(card, [:headerrect, :cardrect, :cornerradius], :headerpoly) do r, cardrect, cr
        rr = min(Float32(cr), min(widths(r)...) / 2)
        # A folded card is all header, so the header takes all four corners.
        widths(r)[2] >= widths(cardrect)[2] && return roundedrectvertices(r, rr, 12)
        x0, y0 = Float32.(origin(r))
        x1, y1 = x0 + Float32(widths(r)[1]), y0 + Float32(widths(r)[2])
        pts = [Point2f(x0, y0)]
        for t in LinRange(Float32(pi), Float32(pi / 2), 12)     # top-left arc
            push!(pts, Point2f(x0 + rr + rr * cos(t), y1 - rr + rr * sin(t)))
        end
        for t in LinRange(Float32(pi / 2), 0.0f0, 12)           # top-right arc
            push!(pts, Point2f(x1 - rr + rr * cos(t), y1 - rr + rr * sin(t)))
        end
        push!(pts, Point2f(x1, y0))
        return pts
    end

    shadowplot!(
        blockscene, card.cardrect; card.shadow, card.cornerradius, card.visible,
        inspectable = false
    )
    poly!(
        blockscene, card.cardpoly; color = card.backgroundcolor, strokecolor = card.strokecolor,
        strokewidth = card.strokewidth, visible = card.visible
    )

    map!(card, [:selected, :headercolor, :headercolor_selected], :headerfill) do sel, plain, chosen
        return to_color(sel ? chosen : plain)
    end
    poly!(
        blockscene, card.headerpoly; color = card.headerfill, strokewidth = 0,
        visible = card.visible
    )

    # The selection outline is drawn last so it sits over both fills. `lines`
    # does not close a polygon, so the outline repeats its first point.
    map!((s, w) -> s ? Float32(w) : 0.0f0, card, [:selected, :selectionwidth], :cardstrokwidth)
    map!(points -> [points; points[1:1]], card, :cardpoly, :cardoutline)
    lines!(
        blockscene, card.cardoutline; color = card.selectioncolor,
        linewidth = card.cardstrokwidth, visible = card.visible
    )

    map!(card, [:headerrect, :titleoffset], :arrowpos) do r, off
        return Point2f(origin(r)[1] + off, origin(r)[2] + widths(r)[2] / 2)
    end
    map!(o -> o ? "▾" : "▸", card, :open, :arrowtext)
    map!(&, card, [:visible, :foldable], :arrowvis)

    text!(
        blockscene, card.arrowpos; text = card.arrowtext, align = (:left, :center),
        color = card.arrowcolor, fontsize = card.titlesize, visible = card.arrowvis
    )

    map!(card, [:headerrect, :titleoffset, :foldable], :titlepos) do r, off, fold
        return Point2f(origin(r)[1] + off + (fold ? 15 : 0), origin(r)[2] + widths(r)[2] / 2)
    end
    text!(
        blockscene, card.titlepos; text = card.title, align = (:left, :center), color = card.titlecolor,
        font = card.titlefont, fontsize = card.titlesize, visible = card.visible
    )

    # ---------------------------------------------------------------- folding
    on(blockscene, card.bodypadding; update = true) do pad
        sides = pad isa Number ? (pad, pad, pad, pad) : pad
        card.body.alignmode[] = Outside(to_rectsides(sides))
        GridLayoutBase.update!(card.body)
        return
    end

    function apply_open!(isopen::Bool)
        card.body.height[] = isopen ? Auto(true, 1.0f0) : Fixed(0)
        return
    end
    on(blockscene, card.open) do isopen
        apply_open!(isopen)
        return
    end

    # ------------------------------------------------------------- collapsing
    # `visible = false` is not `hide!`: the card reports zero height, which is
    # what makes a filtered list close up instead of showing gaps. The user's
    # own `height` is remembered so restoring does not clobber it.
    function apply_visible!(vis::Bool)
        if vis
            card.height = card.userheight[]
        else
            card.userheight[] = card.height[]
            card.height = 0
        end
        return
    end
    on(blockscene, card.visible) do vis
        apply_visible!(vis)
        return
    end

    # ------------------------------------------------------------ interaction
    on(blockscene, events(blockscene).mousebutton; priority = 55) do ev
        (ev.button === Mouse.left && ev.action === Mouse.press) || return Consume(false)
        card.visible[] || return Consume(false)
        is_mouse_target(blockscene) || return Consume(false)
        pos = Point2f(events(blockscene).mouseposition[])
        pos in card.headerrect[] || return Consume(false)
        # The accessory cell belongs to whatever the user put there — a press
        # over it is that widget's, not the card's. An EMPTY layout reports the
        # default 0..100 box, which would swallow presses on the whole header.
        if !isempty(card.header.content)
            pos in card.header.layoutobservables.computedbbox[] && return Consume(false)
        end
        card.headerclicks[] = card.headerclicks[] + 1
        card.foldable[] && (card.open = !card.open[])
        return Consume(true)
    end

    apply_open!(card.open[])
    card.visible[] || apply_visible!(false)
    return
end

# `card[i, j]` is the BODY — the header has its own accessory cell, reached
# through `card_accessory`.
function Base.getindex(
        c::Card, i::Union{Integer, Colon, AbstractRange},
        j::Union{Integer, Colon, AbstractRange}, side = GridLayoutBase.Inner()
    )
    return c.body[i, j, side]
end
Base.firstindex(c::Card, dim) = firstindex(c.body, dim)
Base.lastindex(c::Card, dim) = lastindex(c.body, dim)

function update_state_before_display!(c::Card)
    return update_state_before_display!(c.layout)
end
