################################################################################
# TABLE PLOT RECIPE
################################################################################
# A recipe that renders tabular data efficiently with one scatter, one text, and one linesegments plot

"""
Draws tabular data as cells with a header row. This is the plot behind the
`Table` block, which adds sorting, selection and scrolling.

## Arguments

* `data` A `NamedTuple` or `Dict{Symbol}` mapping each column name to a vector
    with one value per row.
"""
@recipe TablePlot (data::Dict{Symbol, Any},) begin
    # Data
    column_names = automatic
    column_widths = :auto  # :auto (equal), :fit (auto-size), or Vector of widths
    row_heights = automatic  # automatic (uniform) or Vector of heights

    # Selection & sorting (inputs that can change)
    i_selected = 0           # Selected row (0 = none)
    i_selected_cell = (0, 0) # Selected cell as (row, col), (0,0) = none
    hovered_row = 0
    hovered_cell = (0, 0)    # Hovered cell as (row, col)
    sort_column = 0
    sort_direction = :ascending
    scroll_offset = 0
    "Whether the scrollbar thumb is hovered or dragged (set by the `Table` block)."
    scrollbar_active = false
    "Height that `max_visible_rows = automatic` fits rows into (the `Table` block's layout cell)."
    fit_height = 0.0

    # Geometry
    bbox = Rect2d(0, 0, 200, 200)
    max_visible_rows = nothing

    table_style_attributes()...
    mixin_generic_plot_attributes()...
end

# Convert any tabular data to Dict{Symbol, Any} for type stability
function convert_arguments(::Type{<:TablePlot}, data::NamedTuple)
    return (Dict{Symbol, Any}(pairs(data)),)
end

function convert_arguments(::Type{<:TablePlot}, data::Dict{Symbol})
    return (Dict{Symbol, Any}(data),)
end

function plot!(plot::TablePlot)
    # Basic dimensions from data
    map!(plot, :data, :n_cols) do data
        length(keys(data))
    end

    map!(plot, :data, :n_rows) do data
        cols = values(data)
        isempty(cols) ? 0 : length(first(cols))
    end

    # Column keys (for consistent ordering with Dict)
    map!(plot, [:data, :column_names], :col_keys) do data, names
        names === automatic ? collect(keys(data)) : collect(Symbol.(names))
    end

    # Column names for display
    map!(plot, :col_keys, :col_names) do col_keys
        String.(col_keys)
    end

    # Sort permutation - recomputed when sort settings or data change
    map!(plot, [:sort_column, :sort_direction, :data, :n_rows, :col_keys], :sort_perm) do col, dir, data, nr, col_keys
        if col == 0 || nr == 0 || col > length(col_keys)
            collect(1:nr)
        else
            col_data = data[col_keys[col]]
            sortperm(col_data; rev = (dir == :descending))
        end
    end

    # Visible rows: all, at most `max_visible_rows`, or (`automatic`) as many as
    # fit below the header in `fit_height`.
    map!(
        plot, [:n_rows, :max_visible_rows, :fit_height, (:header, :height), (:cell, :height), :row_heights],
        :visible_rows
    ) do nr, mvr, fit_height, hh, default_rh, rh
        mvr === nothing && return nr
        mvr === automatic || return min(nr, mvr)
        row_height = rh isa Number ? rh : default_rh
        return min(nr, max(1, floor(Int, (fit_height - hh) / row_height)))
    end

    # Column widths - computed from bbox and settings
    # Note: :fit mode requires calling auto_fit_columns! after first render
    map!(plot, [:bbox, :n_cols, :column_widths], :col_widths) do bbox, nc, cw
        w = width(bbox)
        if nc == 0
            Float32[]
        elseif cw === :auto || cw === :fit
            # :auto and :fit both start with equal widths
            # :fit is updated by auto_fit_columns! after text is rendered
            fill(Float32(w / nc), nc)
        elseif cw isa Number
            fill(Float32(cw), nc)
        else
            Float32.(cw)
        end
    end

    # Row heights - can be uniform or per-row
    map!(plot, [:visible_rows, (:cell, :height), :row_heights], :row_height_vec) do vr, default_rh, rh
        if rh === automatic
            fill(Float32(default_rh), vr)
        elseif rh isa Number
            fill(Float32(rh), vr)
        else
            # Vector provided - pad or truncate to visible rows
            n = length(rh)
            if n >= vr
                Float32.(rh[1:vr])
            else
                vcat(Float32.(rh), fill(Float32(default_rh), vr - n))
            end
        end
    end

    # Table dimensions (for layout feedback)
    map!(plot, [:visible_rows, (:header, :height), :col_widths, :row_height_vec], [:table_width, :table_height]) do vr, hh, cw, rhv
        w = isempty(cw) ? 200.0f0 : sum(cw)
        h = Float32(hh + (isempty(rhv) ? 0.0f0 : sum(rhv)))
        (w, h)
    end

    # The scrollbar runs down the right edge of the rows, in units of rows. It
    # shows only when the rows do not all fit.
    map!(
        plot, [
            :bbox, :table_width, :table_height, (:header, :height), :n_rows, :visible_rows,
            :scroll_offset, (:scrollbar, :visible), (:scrollbar, :size),
        ], [:scrollbar_geometry, :scrollbar_shown]
    ) do bbox, tw, th, hh, nr, vr, offset, visible, sbsize
        track = Rect2f((left(bbox) + tw - sbsize - 2, top(bbox) - th), (sbsize, th - hh))
        geometry = ScrollbarGeometry(true, track, nr, vr, offset)
        return (geometry, visible && is_scrollable(geometry))
    end
    map!(thumb_capsule, plot, :scrollbar_geometry, :scrollbar_thumb)
    map!(plot, [:scrollbar_active, (:scrollbar, :color), (:scrollbar, :color_active)], :scrollbar_color) do active, c, c_active
        return to_color(active ? c_active : c)
    end

    # Geometry - single computation for all positions
    # Using scatter with BezierPath rectangle marker is more efficient than poly for many rects
    map!(
        plot, [
            :bbox, :data, :col_widths, :col_names, :col_keys, :sort_perm,
            :n_cols, :n_rows, :visible_rows, :scroll_offset,
            :row_height_vec, (:header, :height), (:cell, :padding),
            (:grid, :visible), (:grid, :show_horizontal_lines), (:grid, :show_vertical_lines),
            :sort_column, :sort_direction, (:header, :show_sort_indicator),
        ], [:cell_positions, :cell_sizes, :text_positions, :text_strings, :line_points]
    ) do bbox, data, cw, col_names, col_keys, perm, nc, nr, vr, offset, rhv, hh, pad, show_grid, show_h, show_v, sort_col, sort_dir, show_indicator

        # Empty table
        (nc == 0 || isempty(cw)) && return (Point2f[], Vec2f[], Point2f[], String[], Point2f[])

        n_rects = nc + nc * vr
        cell_pos = Vector{Point2f}(undef, n_rects)  # top-left corner positions
        cell_sz = Vector{Vec2f}(undef, n_rects)     # (width, height) for markersize
        text_pos = Vector{Point2f}(undef, n_rects)
        text_str = Vector{String}(undef, n_rects)

        x0, y_top = left(bbox), top(bbox)

        # Column x positions (cumulative)
        col_x = zeros(Float32, nc)
        nc > 1 && cumsum!(@view(col_x[2:end]), @view(cw[1:(end - 1)]))

        # Row y positions (cumulative from top, going down)
        row_y = zeros(Float32, vr + 1)
        row_y[1] = y_top - hh
        for i in 1:vr
            row_y[i + 1] = row_y[i] - rhv[i]
        end

        # Header - position at top-left of each header cell
        for col in 1:nc
            x, w = x0 + col_x[col], cw[col]
            cell_pos[col] = Point2f(x, y_top)  # top-left
            cell_sz[col] = Vec2f(w, hh)
            text_pos[col] = Point2f(x + pad[1], y_top - hh / 2)
            hdr = col_names[col]
            show_indicator && sort_col == col && (hdr *= sort_dir == :ascending ? " ↑" : " ↓")
            text_str[col] = hdr
        end

        # Cells - use col_keys to access data consistently
        for row in 1:vr
            actual_row = row + offset <= length(perm) ? perm[row + offset] : row + offset
            rh = rhv[row]
            y_cell_top = row_y[row]  # top of this row
            for col in 1:nc
                idx = nc + (row - 1) * nc + col
                x, w = x0 + col_x[col], cw[col]
                cell_pos[idx] = Point2f(x, y_cell_top)  # top-left
                cell_sz[idx] = Vec2f(w, rh)
                text_pos[idx] = Point2f(x + pad[1], y_cell_top - rh / 2)
                text_str[idx] = actual_row <= nr ? string(data[col_keys[col]][actual_row]) : ""
            end
        end

        # Grid lines
        lines = Point2f[]
        if show_grid
            total_w = sum(cw)
            total_h = hh + sum(rhv)
            if show_h
                # Header bottom line
                push!(lines, Point2f(x0, y_top - hh), Point2f(x0 + total_w, y_top - hh))
                # Row bottom lines
                for row in 1:vr
                    y = row_y[row + 1]
                    push!(lines, Point2f(x0, y), Point2f(x0 + total_w, y))
                end
            end
            if show_v
                for col in 1:(nc + 1)
                    x = x0 + (col <= nc ? col_x[col] : total_w)
                    push!(lines, Point2f(x, y_top), Point2f(x, y_top - total_h))
                end
            end
        end

        (cell_pos, cell_sz, text_pos, text_str, lines)
    end

    # Colors - separate from geometry for efficient hover/selection updates
    # Supports both row-level and cell-level selection/hover
    map!(
        plot, [
            :n_cols, :visible_rows, :scroll_offset, :sort_perm,
            :i_selected, :i_selected_cell, :hovered_row, :hovered_cell,
            (:header, :color), (:cell, :color), (:cell, :color_even), (:cell, :color_odd), (:cell, :color_hover), (:cell, :color_selected),
        ], :rect_colors
    ) do nc, vr, offset, perm, selected_row, selected_cell, hovered_row, hovered_cell, hdr_c, cell_c, even_c, odd_c, hover_c, sel_c

        n_rects = nc + nc * vr
        colors = Vector{RGBAf}(undef, n_rects)
        nc == 0 && return colors

        fill!(@view(colors[1:nc]), to_color(hdr_c))

        use_matrix = cell_c isa AbstractMatrix
        uniform_color = cell_c === automatic || use_matrix ? nothing : to_color(cell_c)
        even_color, odd_color = to_color(even_c), to_color(odd_c)
        hover_color, selected_color = to_color(hover_c), to_color(sel_c)
        sel_cell_row, sel_cell_col = selected_cell
        hov_cell_row, hov_cell_col = hovered_cell

        for row in 1:vr
            actual_row = row + offset <= length(perm) ? perm[row + offset] : row + offset
            for col in 1:nc
                idx = nc + (row - 1) * nc + col
                # Priority: cell selection > row selection > cell hover > row hover > matrix color > alternating
                colors[idx] = if sel_cell_row == actual_row && sel_cell_col == col
                    # Cell-level selection (highest priority)
                    selected_color
                elseif actual_row == selected_row
                    # Row-level selection
                    selected_color
                elseif hov_cell_row == row && hov_cell_col == col
                    # Cell-level hover
                    hover_color
                elseif row == hovered_row
                    # Row-level hover
                    hover_color
                elseif use_matrix && actual_row <= size(cell_c, 1) && col <= size(cell_c, 2)
                    to_color(cell_c[actual_row, col])
                elseif uniform_color !== nothing
                    uniform_color
                else
                    iseven(row) ? even_color : odd_color
                end
            end
        end
        colors
    end

    # Text styling - supports per-cell text colors via matrix
    map!(
        plot, [
            :n_cols, :visible_rows, :scroll_offset, :sort_perm,
            (:header, :textcolor), (:cell, :textcolor), (:header, :fontsize), (:cell, :fontsize),
        ],
        [:text_colors, :text_fontsizes]
    ) do nc, vr, offset, perm, hdr_tc, cell_tc, hdr_fs, cell_fs

        n = nc + nc * vr
        colors = Vector{RGBAf}(undef, n)
        sizes = Vector{Float32}(undef, n)

        hdr_c = to_color(hdr_tc)
        for i in 1:nc
            colors[i], sizes[i] = hdr_c, hdr_fs
        end

        # Check if cell_textcolor is a matrix
        use_matrix = cell_tc isa AbstractMatrix
        default_cell_c = use_matrix ? to_color(:black) : to_color(cell_tc)

        for row in 1:vr
            actual_row = row + offset <= length(perm) ? perm[row + offset] : row + offset
            for col in 1:nc
                idx = nc + (row - 1) * nc + col
                sizes[idx] = cell_fs
                if use_matrix && actual_row <= size(cell_tc, 1) && col <= size(cell_tc, 2)
                    colors[idx] = to_color(cell_tc[actual_row, col])
                else
                    colors[idx] = default_cell_c
                end
            end
        end
        (colors, sizes)
    end

    # Child plots - pass computed nodes directly

    map!(plot, :cell_sizes, :marker_offsets) do sizes
        return [Vec2f(0.5 * v[1], -0.5 * v[2]) for v in sizes]
    end

    # Single scatter for all cell rectangles (more efficient than poly for many rects)
    scatter!(
        plot, plot[:cell_positions];
        marker = Rect,
        markersize = plot[:cell_sizes],
        marker_offset = plot.marker_offsets,
        color = plot[:rect_colors],
        markerspace = :data,
        inspectable = false
    )

    # Single text for all labels
    tp = text!(
        plot, plot[:text_positions];
        text = plot[:text_strings],
        color = plot[:text_colors],
        fontsize = plot[:text_fontsizes],
        align = (:left, :center),
        inspectable = false
    )
    translate!(tp, 0, 0, 1)

    # Single linesegments for grid
    lp = linesegments!(
        plot, plot[:line_points];
        color = plot.attributes.grid.color,
        linewidth = plot.attributes.grid.linewidth,
        inspectable = false
    )
    translate!(lp, 0, 0, 0.5)

    sp = poly!(
        plot, plot.scrollbar_thumb; color = plot.scrollbar_color, visible = plot.scrollbar_shown,
        inspectable = false
    )
    translate!(sp, 0, 0, 2)

    return plot
end

################################################################################
# HELPER FUNCTIONS FOR INTERACTION
################################################################################
# These work with the plot's ComputeGraph

function table_row_at_position(p::TablePlot, mp::Point2f)
    attr = p.attributes
    bbox = attr[:bbox][]
    hh = attr.header.height[]
    y_top = top(bbox)

    mp[2] > y_top - hh && return :header

    y_offset = y_top - hh - mp[2]
    for (row, height) in enumerate(attr[:row_height_vec][])
        0 <= y_offset < height && return row
        y_offset -= height
    end
    return 0
end

function table_col_at_position(p::TablePlot, mp::Point2f)
    attr = p.attributes
    cw = attr[:col_widths][]
    isempty(cw) && return 0

    x_offset = mp[1] - left(attr[:bbox][])
    for (col, width) in enumerate(cw)
        0 <= x_offset <= width && return col
        x_offset -= width
    end
    return 0
end

function is_inside_table(p::TablePlot, mp::Point2f)
    attr = p.attributes
    bbox = attr[:bbox][]
    th = attr[:table_height][]
    return mp[1] >= left(bbox) && mp[1] <= right(bbox) && mp[2] <= top(bbox) && mp[2] >= top(bbox) - th
end

# Get actual data row from visual row (accounting for sort and scroll)
function get_actual_row(p::TablePlot, visual_row::Int)
    attr = p.attributes
    perm = attr[:sort_perm][]
    offset = attr[:scroll_offset][]
    idx = visual_row + offset
    return idx <= length(perm) ? perm[idx] : 0
end

# Get row data as NamedTuple
function get_row_data(p::TablePlot, row_idx::Int)
    attr = p.attributes
    data = attr[:data][]
    nr = attr[:n_rows][]
    col_keys = attr[:col_keys][]
    return row_idx <= nr ? NamedTuple{Tuple(col_keys)}(Tuple(data[k][row_idx] for k in col_keys)) : nothing
end

# Get cell data at (row, col)
function get_cell_data(p::TablePlot, row_idx::Int, col_idx::Int)
    attr = p.attributes
    data = attr[:data][]
    nr = attr[:n_rows][]
    col_keys = attr[:col_keys][]
    return (row_idx <= nr && col_idx <= length(col_keys)) ? data[col_keys[col_idx]][row_idx] : nothing
end

"""
    auto_fit_columns!(p::TablePlot)

Automatically resize columns to fit their content based on text bounding boxes.
Call this after the table has been rendered at least once.
"""
function auto_fit_columns!(p::TablePlot)
    text_plot = p.plots[2]::Text

    attr = p.attributes
    nc = attr[:n_cols][]
    vr = attr[:visible_rows][]
    pad = attr.cell.padding[]

    nc == 0 && return p

    # Get bounding boxes of all text elements
    bbs = string_boundingboxes(text_plot)

    # Compute max width per column (including header)
    max_widths = zeros(Float32, nc)

    # Header widths (first nc entries)
    for col in 1:nc
        if col <= length(bbs)
            max_widths[col] = max(max_widths[col], bbs[col].widths[1])
        end
    end

    # Cell widths
    for row in 1:vr
        for col in 1:nc
            idx = nc + (row - 1) * nc + col
            if idx <= length(bbs)
                max_widths[col] = max(max_widths[col], bbs[idx].widths[1])
            end
        end
    end

    # Add padding
    max_widths .+= pad[1] + pad[2]

    # Update column widths
    update!(attr; column_widths = max_widths)

    return p
end

"""
    auto_fit_rows!(p::TablePlot)

Automatically resize rows to fit their content based on text bounding boxes.
Call this after the table has been rendered at least once.
"""
function auto_fit_rows!(p::TablePlot)
    text_plot = p.plots[2]::Text

    attr = p.attributes
    nc = attr[:n_cols][]
    vr = attr[:visible_rows][]
    pad = attr.cell.padding[]

    vr == 0 && return p

    # Get bounding boxes
    bbs = string_boundingboxes(text_plot)

    # Compute max height per row
    max_heights = zeros(Float32, vr)

    for row in 1:vr
        for col in 1:nc
            idx = nc + (row - 1) * nc + col
            if idx <= length(bbs)
                max_heights[row] = max(max_heights[row], bbs[idx].widths[2])
            end
        end
    end

    # Add padding
    max_heights .+= pad[3] + pad[4]

    # Update row heights
    update!(attr; row_heights = max_heights)

    return p
end


################################################################################
# TABLE BLOCK INITIALIZATION
################################################################################

function initialize_block!(t::Table)
    scene = t.blockscene

    # Seed the plot's ComputeGraph straight from the block's attributes: the
    # recipe picks up every key it defines (reactively linked, so later
    # `update!(t.attributes; ...)` propagates) and ignores block-only ones
    # (selection, sortable, layout attrs, …). `t.data` is the positional arg.
    plot = tableplot!(scene, t.attributes, t.data; inspectable = false)
    t.plot = plot

    attr = plot.attributes
    last_autosize = Ref((0.0f0, 0.0f0))

    # `max_visible_rows = automatic` fits the rows into the cell the layout
    # offers, not into the table's own box, which follows the row count.
    on(scene, t.layoutobservables.suggestedbbox; update = true) do bb
        h = Float64(height(bb))
        h == attr[:fit_height][] || update!(attr; fit_height = h)
        return
    end

    # Sync bbox from layout → plot's ComputeGraph (update existing input)
    on(scene, t.layoutobservables.computedbbox) do cbb
        update!(attr; bbox = Rect2d(origin(cbb), widths(cbb)))
        # Sync autosize back to layout, but only if changed (prevents infinite loop)
        w = attr[:table_width][]
        h = attr[:table_height][]
        new_size = (w, h)
        if new_size != last_autosize[]
            last_autosize[] = new_size
            t.layoutobservables.autosize[] = new_size
        end
    end

    # Event handling
    e = scene.events
    # Click times come from the tick clock, like the mouse state machine's
    # double clicks, so replayed and recorded events time them consistently.
    last_click_time = Ref(-Inf)
    last_click_cell = Ref((0, 0))
    was_inside = Ref(false)
    # While the scrollbar thumb is dragged: the pointer's coordinate along the
    # bar and the scroll offset when the drag started.
    drag = Ref{Union{Nothing, Tuple{Float32, Float32}}}(nothing)

    scroll_rows!(position) = set_scroll_offset!(t, round(Int, position))
    function set_scrollbar_active!(active)
        attr[:scrollbar_active][] == active || update!(attr; scrollbar_active = active)
        return
    end

    function handle_pointer(position, butt)
        mp = Point2f(position)
        geometry = attr[:scrollbar_geometry][]

        # A drag follows the pointer anywhere, until the button is released.
        if !isnothing(drag[])
            if butt === nothing
                scroll_rows!(dragged_position(geometry, drag[]..., mp))
            elseif butt.button == Mouse.left && butt.action == Mouse.release
                drag[] = nothing
                set_scrollbar_active!(scrollbar_part(geometry, mp) !== :none)
            end
            return Consume(true)
        end

        if !is_inside_table(plot, mp) || !is_mouseinside(scene; interactive = true)
            if was_inside[]
                was_inside[] = false
                update!(attr; hovered_row = 0, hovered_cell = (0, 0))
                set_scrollbar_active!(false)
            end
            return Consume(false)
        end

        was_inside[] = true
        # The scrollbar lies over the rows' right edge and takes the pointer there.
        part = attr[:scrollbar_shown][] ? scrollbar_part(geometry, mp) : :none
        set_scrollbar_active!(part !== :none)
        if part !== :none
            update!(attr; hovered_row = 0, hovered_cell = (0, 0))
            if butt !== nothing && butt.button == Mouse.left && butt.action == Mouse.press
                part === :thumb ? (drag[] = (along(geometry, mp), geometry.position)) :
                    scroll_rows!(paged_position(geometry, mp))
                return Consume(true)
            end
            return Consume(false)
        end

        row = table_row_at_position(plot, mp)
        col = table_col_at_position(plot, mp)

        # Update hover state (both row and cell level)
        if row isa Int && row > 0 && col > 0
            update!(attr; hovered_row = row, hovered_cell = (row, col))
        else
            update!(attr; hovered_row = row isa Int ? row : 0, hovered_cell = (0, 0))
        end

        butt === nothing && return Consume(false)
        if butt.button == Mouse.left && butt.action == Mouse.press
            if row == :header && col > 0 && t.sortable[]
                # Sort by column
                current_col = attr[:sort_column][]
                if current_col == col
                    new_dir = attr[:sort_direction][] == :ascending ? :descending : :ascending
                    # sort_column/sort_direction are inputs of the block, linked
                    # into the plot — update them on the block so the change
                    # propagates (updating the plot graph directly errors).
                    update!(t.attributes; sort_direction = new_dir)
                else
                    update!(t.attributes; sort_column = col, sort_direction = :ascending)
                end

                cb = t.on_sort_change[]
                cb !== nothing && cb(t, col, attr[:sort_direction][])
                return Consume(true)

            elseif row isa Int && row > 0 && col > 0
                actual_row = get_actual_row(plot, row)
                current_time = e.tick[].time

                # Double click check (same cell)
                if current_time - last_click_time[] < 0.3 && last_click_cell[] == (actual_row, col)
                    cb = t.on_row_doubleclick[]
                    cb !== nothing && cb(t, actual_row, get_row_data(plot, actual_row))
                else
                    # Single click - select row and cell (block inputs -> update
                    # on the block so the selection propagates into the plot)
                    update!(t.attributes; i_selected = actual_row, i_selected_cell = (actual_row, col))
                    t.selection[] = get_row_data(plot, actual_row)
                    t.cell_selection[] = get_cell_data(plot, actual_row, col)

                    # Row click callback
                    cb = t.on_row_click[]
                    cb !== nothing && cb(t, actual_row, t.selection[])

                    # Cell click callback
                    cb_cell = t.on_cell_click[]
                    cb_cell !== nothing && cb_cell(t, actual_row, col, t.cell_selection[])
                end

                last_click_time[] = current_time
                last_click_cell[] = (actual_row, col)
                return Consume(true)
            end

            # Handle right clicks
        elseif butt.button == Mouse.right && butt.action == Mouse.press
            if row isa Int && row > 0 && col > 0
                actual_row = get_actual_row(plot, row)
                cell_data = get_cell_data(plot, actual_row, col)

                cb = t.on_cell_rightclick[]
                cb !== nothing && cb(t, actual_row, col, cell_data)
                return Consume(true)
            end
        end

        return Consume(false)
    end

    on(scene, e.mouseposition; priority = 63) do pos
        handle_pointer(pos, nothing)
    end
    on(scene, e.mousebutton; priority = 63) do event
        handle_pointer(e.mouseposition[], event)
    end

    # Touchpads scroll in small steps: they add up here, and the table moves by
    # whole rows. At either end the scroll is left to whatever lies beneath.
    wheel = Ref(0.0)
    on(scene, e.scroll; priority = 62) do (_, y)
        (is_mouseinside(scene; interactive = true) && is_inside_table(plot, Point2f(e.mouseposition[]))) ||
            return Consume(false)
        sign(wheel[]) == -sign(y) && (wheel[] = 0.0)
        wheel[] += t.scroll_speed[] * y
        rows = trunc(Int, wheel[])
        wheel[] -= rows
        rows == 0 && return Consume(max_scroll_offset(plot) > 0)
        if !set_scroll_offset!(t, attr[:scroll_offset][] - rows)
            wheel[] = 0.0
            return Consume(false)
        end
        return Consume(true)
    end

    # Fewer rows, or more room for them: keep the last rows at the bottom.
    onany(attr.n_rows, attr.visible_rows) do _, _
        attr[:scroll_offset][] > max_scroll_offset(plot) && set_scroll_offset!(t, max_scroll_offset(plot))
        return
    end

    return nothing
end

"Largest scroll offset of a table plot: the one that shows the last rows at the bottom."
max_scroll_offset(p::TablePlot) = max(0, p.n_rows[] - p.visible_rows[])

"Scroll `t` to show rows from `offset + 1`, within its range. Returns whether it moved."
function set_scroll_offset!(t::Table, offset::Integer)
    offset = clamp(offset, 0, max_scroll_offset(t.plot))
    offset == t.plot.scroll_offset[] && return false
    update!(t.attributes; scroll_offset = offset)
    return true
end

"""
    scroll_to!(t::Table, row)

Scroll `t` as little as needed to show data row `row` (an index into the data,
like `i_selected`), wherever sorting placed it.
"""
function scroll_to!(t::Table, row::Integer)
    p = t.plot
    position = findfirst(==(row), p.sort_perm[])
    isnothing(position) && return t
    offset, rows = p.scroll_offset[], p.visible_rows[]
    position <= offset ? set_scroll_offset!(t, position - 1) :
        position > offset + rows ? set_scroll_offset!(t, position - rows) : nothing
    return t
end
