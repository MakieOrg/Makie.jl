# Converted per entry: the theme colors can be Symbols and RGB values mixed,
# which a `Vector{Any}` color attribute does not resolve.
function _option_text_colors(hovered, optionstrings, m, filtered_indices)
    return map(eachindex(optionstrings)) do idx
        global_idx = filtered_indices[][idx]
        color = if global_idx == m.i_selected[]
            m.textcolor_active[]
        elseif idx == hovered
            m.textcolor_hover[]
        else
            m.textcolor[]
        end
        return to_color(color)::RGBAf
    end
end

function _update_option_colors!(hovered, optionstrings, optionpolycolors, optiontexts, m, filtered_indices)
    n = length(optionstrings[])
    resize!(optionpolycolors.val, n)
    map!(optionpolycolors.val, 1:n) do idx
        global_idx = filtered_indices[][idx]
        color = if global_idx == m.i_selected[]
            m.cell_color_active[]
        elseif idx == hovered
            m.cell_color_hover[]
        elseif iseven(idx)
            m.cell_color_inactive_even[]
        else
            m.cell_color_inactive_odd[]
        end
        return to_color(color)
    end
    optiontexts.color = _option_text_colors(hovered, optionstrings[], m, filtered_indices)
    return notify(optionpolycolors)
end

function _pick_entry(y, menuscene, list_y_bounds)
    # determine which rectangle in the list the mouse is in
    # we do this geometrically and not by picking because it's hard to calculate the index
    # of the text from the picking value returned
    # translation due to scrolling has to be removed first
    ytrans = y - translation(menuscene)[][2]
    return argmin(
        i -> abs(ytrans - 0.5 * (list_y_bounds[][i + 1] + list_y_bounds[][i])),
        1:(length(list_y_bounds[]) - 1)
    )
end

function _mouse_up(butt, was_pressed)
    if butt.button == Mouse.left
        if butt.action == Mouse.press
            was_pressed[] = true
            return false
        elseif butt.action == Mouse.release && was_pressed[]
            was_pressed[] = false
            return true
        end
    end
    was_pressed[] = false
    return false
end
# A mouse move is no click and leaves a press as it is.
_mouse_up(::Nothing, was_pressed) = false

# TODO: Move to theme?
const MENU_ZINDEX = 200_000

block_kwargs(::Type{Menu}) = Set([:default])
function initialize_block!(m::Menu; default = 1)
    blockscene = m.blockscene
    m.selection = Observable{Any}(nothing)

    search_text = Observable("")

    listheight = Observable(0.0; ignore_equal_values = true)
    # the direction is auto-chosen as up if there is too little space below and if the space below
    # is smaller than above
    _direction = Observable{Symbol}(:none; ignore_equal_values = true)

    map!(blockscene, _direction, m.layoutobservables.computedbbox, m.direction) do bb, dir
        if dir == Makie.automatic
            pxa = viewport(blockscene)[]
            bottomspace = abs(bottom(pxa) - bottom(bb))
            topspace = abs(top(pxa) - top(bb))
            # slight preference for down
            if bottomspace >= listheight[] || bottomspace > topspace
                return :down
            else
                return :up
            end
        else
            return dir::Symbol
        end
    end

    scenearea = Observable(Rect2i(0, 0, 0, 0), ignore_equal_values = true)
    map!(
        blockscene, scenearea, m.layoutobservables.computedbbox, listheight, _direction, m.is_open;
        update = true
    ) do bbox, h, d, open
        if open
            return round_to_IRect2D(
                BBox(
                    left(bbox),
                    right(bbox),
                    d === :down ? max(0, bottom(bbox) - h) : top(bbox),
                    d === :down ? bottom(bbox) : min(top(bbox) + h, top(blockscene.viewport[]))
                )
            )
        else
            # If the scene is not visible the scene placement and size does not
            # matter for rendering. We still need to set the size to 0 for
            # interactions though.
            return Rect2i(0, 0, 0, 0)
        end
    end

    # The list lives next to the block scene, so it follows `hide!(menu)` explicitly
    menuvisible = lift(&, blockscene, m.is_open, blockscene.visible)
    # The list's own scene would clip the shadow
    m.shadowscene = shadowscene = Scene(
        blockscene.parent, lift(identity, blockscene, blockscene.parent.viewport), camera = s -> campixel!(s; absolute = true),
        clear = false, zindex = MENU_ZINDEX, visible = menuvisible
    )
    shadowplot!(shadowscene, lift(Rect2f, blockscene, scenearea); m.shadow, inspectable = false)
    m.menuscene = menuscene = Scene(
        blockscene.parent, scenearea, camera = campixel!,
        clear = true, zindex = MENU_ZINDEX, visible = menuvisible
    )

    onany(blockscene, scenearea, listheight) do area, listheight
        t = translation(menuscene)[]
        y = t[2]
        new_y = max(min(0, y), height(area) - listheight)
        translate!(menuscene, t[1], new_y, t[3])
    end

    # The options carry arbitrary user values, handed back as-is through `selection`.
    # Their observable must not deepcopy them: deepcopy fails for some values (a
    # `Module`) and would give listeners copies instead of the user's objects. Nothing
    # writes the options back from it, so the deepcopy loop guard isn't needed.
    options = ComputePipeline.get_observable!(m.options; use_deepcopy = false)
    optionstrings_all = lift(o -> optionlabel.(o), blockscene, options; ignore_equal_values = true)

    filtered_indices = lift(blockscene, optionstrings_all, search_text, m.filter; ignore_equal_values = true) do strings, query, filter_fn
        isempty(query) ? collect(eachindex(strings)) : findall(s -> filter_fn(query, s)::Bool, strings)
    end

    optionstrings = lift(blockscene, optionstrings_all, filtered_indices) do strings, idx
        strings[idx]
    end

    selected_text = lift(blockscene, m.prompt, m.i_selected; ignore_equal_values = true) do prompt, i_selected
        if i_selected == 0 || i_selected > length(optionstrings_all[])
            prompt
        else
            optionstrings_all[][i_selected]
        end
    end

    selectionarea = Observable(Rect2d(0, 0, 0, 0); ignore_equal_values = true)

    button_hovered = Observable(false)
    selectionpoly_color = lift(
        blockscene, button_hovered, m.is_open,
        m.selection_cell_color_inactive, m.cell_color_hover
    ) do hovered, is_open, inactive, hover
        return (hovered && !is_open) ? hover : inactive
    end
    selectionpoly = poly!(
        blockscene, selectionarea, color = selectionpoly_color;
        inspectable = false
    )
    selectiontextpos = Observable(Point2f(0, 0); ignore_equal_values = true)

    # State tracking for the in-place editor
    displayed_string = Observable("")
    selection_focused = Observable(false)

    # Show and size to the selection until the search editor takes focus.
    on(blockscene, selected_text; update = true) do st
        if !selection_focused[]
            displayed_string[] = st
        end
    end

    # Handle menu open/close transitions
    on(blockscene, m.is_open) do open
        if open
            if m.searchable[]
                selection_focused[] = true
                displayed_string[] = "" # Clear text so we start fresh with filtering
            end
        else
            selection_focused[] && (search_text[] = "")
            displayed_string[] = selected_text[]
            selection_focused[] = false
        end
    end

    # Pipe user keystrokes into search query
    on(blockscene, displayed_string) do s
        if selection_focused[] && m.is_open[] && m.searchable[]
            search_text[] = s
        end
    end

    # The in-place editable text plot
    selectiontext = editabletext!(
        blockscene, displayed_string;
        position = selectiontextpos,
        align = (:left, :center),
        focused = selection_focused,
        color = m.textcolor,
        fontsize = m.fontsize,
        cursor_color = m.textcolor,
        # Default (data) space: block content is laid out in the window-absolute
        # coordinates of the `campixel!(; absolute = true)` blockscene, which
        # `:pixel` space would offset again inside a ScrollArea or Modal.
        multiline = false,
        manage_focus = false,
        on_submit = (text) -> begin
            # Enter takes the top match of a search, as clicking it would.
            if m.searchable[] && !isempty(search_text[]) && !isempty(filtered_indices[])
                m.i_selected[] = first(filtered_indices[])
            end
            m.is_open[] = false
        end,
    )
    # Sync typing edits back to displayed_string
    on(blockscene, selectiontext[1]) do t
        if displayed_string[] != t
            displayed_string[] = t
        end
    end

    # A nice in-place placeholder for the search query
    placeholder_visible = lift(blockscene, selection_focused, displayed_string) do focused, s
        return focused && isempty(s)
    end

    placeholder_text = text!(
        blockscene, selectiontextpos, text = m.search_placeholder, align = (:left, :center),
        fontsize = m.fontsize,
        color = lift(c -> to_color((c, 0.4f0)), blockscene, m.textcolor),
        visible = placeholder_visible, inspectable = false
    )
    translate!(placeholder_text, 0, 0, 1)

    # Size from the laid-out label, independently of its position, and keep
    # the last size while the editor displays a search query.
    label_plot = only(p for p in selectiontext.plots if p isa Text)
    label_bounds = fast_string_boundingboxes_obs(label_plot)
    onany(blockscene, label_bounds, selection_focused, m.textpadding; update = true) do bounds, focused, (l, r, b, t)
        focused && return
        bb = only(bounds)
        m.layoutobservables.autosize[] = width(bb) + l + r, height(bb) + b + t
    end

    on(blockscene, m.layoutobservables.computedbbox) do cbb
        selectionarea[] = Rect2d(origin(cbb), widths(cbb))
        ch = height(cbb)
        selectiontextpos[] = cbb.origin + Point2f(m.textpadding[][1], ch / 2)
    end

    textpositions = Observable(zeros(Point2f, length(optionstrings[])); ignore_equal_values = true)

    optionrects = Observable([Rect2d(0, 0, 0, 0)]; ignore_equal_values = true)
    optionpolycolors = Observable(RGBAf[RGBAf(0.5, 0.5, 0.5, 1)]; ignore_equal_values = true)

    # the y boundaries of the list rectangles
    list_y_bounds = Ref(Float32[])

    optionpolys = poly!(menuscene, optionrects, color = optionpolycolors, inspectable = false)

    optiontexts = text!(
        menuscene, textpositions, text = optionstrings[], align = (:left, :center),
        fontsize = m.fontsize, color = _option_text_colors(0, optionstrings[], m, filtered_indices),
        inspectable = false
    )

    # band-aid fix for resizing before display. Texts and their colors have to be set in
    # one update because computing the glyphs errors while the two have different lengths
    on(optionstrings) do strings
        N = length(strings)
        if N != length(textpositions[])
            resize!(textpositions[], N)
            notify(textpositions)
        end
        update!(optiontexts, text = strings, color = _option_text_colors(0, strings, m, filtered_indices))
        return
    end

    # listheight needs to be up to date before showing the menuscene so that its
    # direction is correct
    gc_heights = map(blockscene, fast_string_boundingboxes_obs(optiontexts), m.textpadding) do bbs, pad
        heights = map(size -> size[2] + pad[3] + pad[4], widths.(bbs))
        h = sum(heights)
        listheight[] = h
        return (heights, h)
    end

    onany(blockscene, gc_heights, scenearea) do (heights, h), bbox
        # No need to update when the scene is hidden
        widths(bbox) == Vec2i(0) && return

        pad = m.textpadding[] # gc_heights triggers on padding, so we don't need to react to it
        # listheight[] = h

        heights_cumsum = [zero(eltype(heights)); cumsum(heights)]
        list_y_bounds[] = h .- heights_cumsum
        texts_y = @views h .- 0.5 .* (heights_cumsum[1:(end - 1)] .+ heights_cumsum[2:end])
        textpositions[] = Point2f.(pad[1], texts_y)
        w_bbox = width(bbox)
        # need to manipulate the vectors themselves, otherwise update errors when lengths change
        resize!(optionrects.val, length(heights))

        optionrects.val .= map(eachindex(heights)) do i
            BBox(0, w_bbox, h - heights_cumsum[i + 1], h - heights_cumsum[i])
        end

        _update_option_colors!(0, optionstrings, optionpolycolors, optiontexts, m, filtered_indices)
        notify(optionrects)
        return
    end
    notify(optionstrings)


    was_inside_options = Ref(false)
    was_inside_button = Ref(false)

    e = menuscene.events

    # Up events are notoriusly hard,
    # especially if we want to react only to presses that went down inside an element & went up inside
    # was pressed needs to be tracked per item, and also needs to be invalidated outside `mouse_up`
    # which makes the state handling especially annoying
    # TODO, move this back to mousestatemachine, which does exactly this
    was_pressed_options = Ref(false)
    was_pressed_button = Ref(false)

    # Updates hover and click state for the button event `butt`, or for a mouse
    # move if it is `nothing`. Returns whether the menu takes the event, and
    # whether the pointer is outside of the menu.
    function pointer_changed(position, butt)
        mp = screen_relative(menuscene, position)
        # track if we have been inside menu/options to clean up if we haven't been
        is_over_options = false
        is_over_button = false
        is_inside_menuscene = false
        consume = false

        if Makie.is_mouse_target(menuscene) # the whole scene containing all options
            is_inside_menuscene = true
            # Is inside the expanded menu selection (the polys cover the whole
            # selectable area and are in pixel space relative to menuscene)
            if any(r -> mp in r, optionpolys[1][])
                is_over_options = true
                was_inside_options[] = true
                # we either clicked on an item or hover it
                if _mouse_up(butt, was_pressed_options) # PRESSED
                    m.i_selected[] = filtered_indices[][_pick_entry(mp[2], menuscene, list_y_bounds)]
                    m.is_open[] = false
                else # HOVER
                    idx_hovered = _pick_entry(mp[2], menuscene, list_y_bounds)
                    _update_option_colors!(idx_hovered, optionstrings, optionpolycolors, optiontexts, m, filtered_indices)
                end
            else
                # If not inside anymore, invalidate was_pressed
                was_pressed_options[] = false
            end
            consume = true
        else
            # If not inside menuscene, we check the state for the menu button
            # (use position because selectionpoly is in blockscene). Like the
            # other blocks (`addmouseevents!`), only react where the events
            # reach blockscene: a Modal over the menu covers its button.
            if position in selectionpoly.converted[][1] && is_mouse_target(blockscene)
                # If over, we either click it to open/close the menu, or we just hover it
                is_over_button = true
                was_inside_button[] = true
                if _mouse_up(butt, was_pressed_button) # PRESSED
                    if m.is_open[]
                        # If searchable, clicking inside the box shouldn't close the menu,
                        # so that the user can click to reposition the cursor/select text.
                        if !m.searchable[]
                            m.is_open[] = false
                        end
                    else
                        m.is_open[] = true
                        t = translation(menuscene)[]
                        y_for_top_align = height(menuscene.viewport[]) - listheight[]
                        translate!(menuscene, t[1], y_for_top_align, t[3])
                    end
                    consume = true
                else # HOVER
                    button_hovered[] = true
                end
            else
                # If not inside anymore, invalidate was_pressed
                was_pressed_button[] = false
            end
        end
        # clean up hovers if we're outside
        if !is_over_options && was_inside_options[] # going from being inside to outside
            was_inside_options[] = false
            _update_option_colors!(0, optionstrings, optionpolycolors, optiontexts, m, filtered_indices)
        end
        if !is_over_button && was_inside_button[]
            was_inside_button[] = false
            button_hovered[] = false
        end
        return consume, !is_over_button && !is_inside_menuscene
    end

    on(blockscene, e.mouseposition; priority = 64) do position
        return Consume(first(pointer_changed(position, nothing)))
    end

    on(blockscene, e.mousebutton; priority = 64) do butt
        consume, outside = pointer_changed(e.mouseposition[], butt)
        # Make sure we clean up all was_pressed states, if mouse got released
        if butt.action == Mouse.release
            was_pressed_options[] = false
            was_pressed_button[] = false
        end
        # if mouse got pressed over anything else, we close the menu
        if outside && butt.button == Mouse.left && butt.action == Mouse.press
            m.is_open[] = false
        end
        return Consume(consume)
    end

    # Escape closes the list. The search editor leaves the focus to the menu.
    on(blockscene, e.keyboardbutton; priority = 60) do event
        escape = event.action == Keyboard.press && event.key == Keyboard.escape
        (escape && m.is_open[] && receives_events(blockscene)) || return Consume(false)
        m.is_open[] = false
        return Consume(true)
    end

    on(blockscene, menuscene.events.scroll; priority = 61) do (x, y)
        if is_mouse_target(menuscene)
            t = translation(menuscene)[]
            # Hack to differentiate mousewheel and trackpad scrolling
            step = m.scroll_speed[] * y
            new_y = max(min(t[2] - step, 0), height(menuscene.viewport[]) - listheight[])
            translate!(menuscene, t[1], new_y, t[3])
            return Consume(true)
        else
            return Consume(false)
        end
    end

    on(blockscene, options) do options
        # Make sure i_selected is on a valid index when the contentgrid updates
        old_selection = m.selection[]
        old_selected_text = selected_text[]
        should_search = m.i_selected[] > 0

        # if there is a current selection, check if it still exists in the new options
        if should_search
            new_i = 0 # default to nothing selected

            for (i, o) in enumerate(options)
                # if one of the new options is equivalent to the old options, we choose it for continuity
                if old_selection == optionvalue(o) && old_selected_text == optionlabel(o)
                    new_i = i
                    break
                end
            end

            # trigger eventual selection actions
            m.i_selected = new_i
        end
    end
    symbol_pos = lift(blockscene, selectionarea, m.textpadding) do sa, tp
        return mean(rightline(sa)) - Point2f(tp[2], 0)
    end
    dropdown_arrow = scatter!(
        blockscene, symbol_pos;
        marker = lift(iso -> iso ? :utriangle : :dtriangle, blockscene, m.is_open),
        markersize = m.dropdown_arrow_size,
        color = m.dropdown_arrow_color,
        strokecolor = :transparent,
        inspectable = false
    )

    translate!(dropdown_arrow, 0, 0, 1)

    on(blockscene, m.i_selected) do i
        if i == 0
            m.selection[] = nothing
        else
            # collect in case options is a zip or other generator without indexing
            option = collect(m.options[])[i]

            # only update the selection value if the new value is actually different
            # this is because i_selected can also be changed when the options themselves
            # are mutated, and there could still be the same option in the list
            # just at a different place, so that should not trigger a selection
            newvalue = optionvalue(option)
            if m.selection[] != newvalue
                m.selection[] = newvalue
            end
        end
    end

    if default === nothing
        m.i_selected[] = 0
    elseif default isa Integer
        Base.checkbounds(optionstrings[], default)
        m.i_selected[] = default
    else
        i = findfirst(x -> x == default, optionstrings[])
        if i === nothing
            error("Initial menu selection was set to $(default) but that was not found in the option names.")
        end
        m.i_selected[] = i
    end
    notify(ComputePipeline.get_observable!(m.is_open))

    # trigger bbox
    notify(m.layoutobservables.suggestedbbox)

    return
end

function optionlabel(option)
    return string(option)
end

function optionlabel(option::Tuple{Any, Any})
    return string(option[1])
end

function optionvalue(option)
    return option
end

function optionvalue(option::Tuple{Any, Any})
    return option[2]
end

function Base.delete!(menu::Menu)
    delete!(menu.menuscene)
    delete!(menu.shadowscene)
    default_delete_block!(menu)
    return
end
