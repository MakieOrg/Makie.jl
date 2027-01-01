"""
Draws the cells and the header of a `Table` block and computes its layout. The block
adds sorting, selection and scrolling, and draws the texts of the rows into a scene that clips them.

## Arguments

* `data` Any table that supports the Tables.jl interface, for example a `NamedTuple`
    of vectors, a vector of `NamedTuple`s or a `DataFrame`.
"""
@recipe TablePlot (data::Vector{Pair{Symbol, Any}},) begin
    # Data
    column_names = automatic
    column_widths = automatic  # automatic (equal), :fit (to content), a number, or a Vector of widths
    row_heights = automatic  # automatic (fits the font size), a number, or a Vector of heights

    # Selection & sorting (inputs that can change)
    selection = :row
    selected = TableSelection[]
    hovered_cell = (0, 0)    # Hovered cell as (visible row, col), (0, 0) = none
    sort_column = 0
    sort_direction = :ascending
    scroll_offset = 0.0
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

# Columns become `name => values` pairs in display order: one concrete type for
# all tables, so the recipe compiles once.
function convert_arguments(::Type{<:TablePlot}, data::Union{NamedTuple, AbstractDict{Symbol}})
    return (Pair{Symbol, Any}[name => column for (name, column) in pairs(data)],)
end
convert_arguments(::Type{<:TablePlot}, data::Vector{Pair{Symbol, Any}}) = (data,)
function convert_arguments(::Type{<:TablePlot}, data)
    Tables.istable(data) || error("The data of a `Table` must support the Tables.jl interface, which $(typeof(data)) does not.")
    columns = Tables.columns(data)
    return (Pair{Symbol, Any}[name => Tables.getcolumn(columns, name) for name in Tables.columnnames(columns)],)
end

"""
    TableRow

One row of a table's data. `row.name` returns the value in the column `name`.
"""
struct TableRow
    data::Vector{Pair{Symbol, Any}}
    index::Int
end

Base.propertynames(row::TableRow) = first.(getfield(row, :data))
function Base.getproperty(row::TableRow, name::Symbol)
    return table_column(getfield(row, :data), name)[getfield(row, :index)]
end

"""
    TableColumns

The columns of a table's data. `columns.name` returns all values in the column `name`, and `propertynames(columns)`
the names of all columns.
"""
struct TableColumns
    data::Vector{Pair{Symbol, Any}}
end

Base.propertynames(columns::TableColumns) = first.(getfield(columns, :data))
Base.getproperty(columns::TableColumns, name::Symbol) = table_column(getfield(columns, :data), name)

function table_column(data, name)
    column = findfirst(==(name) ∘ first, data)
    isnothing(column) && error("The table has no column `$name`, only $(join(first.(data), ", ")).")
    return last(data[column])
end

"""
    FromData(f)

A layer for the `style` or `header_style` of a `Table` that depends on the whole data, for example on the limits of a
column. `f` gets the [`TableColumns`](@ref) and returns a style function, a list of layers or `nothing`. It is called once
and again whenever the data changes.

```julia
function mark_maximum(columns)
    highest = maximum(columns.score)
    return (style, cell) -> cell.data.score == highest ? TableCellStyle(style; font = :bold) : style
end
Table(fig[1, 1]; data, style = FromData(mark_maximum))
```
"""
struct FromData
    f::Any
end

"""
    TableCellStyle(style::TableCellStyle; kwargs...)

The look of a `Table` cell. `style` functions return a copy of the style they get with some of its properties replaced:

- `color`, `textcolor`: anything that `to_color` accepts, stored as `RGBAf`
- `font`: a font or its name in the table's `fonts`, like `:bold`
- `fontsize`
- `align`: `:left`, `:center` or `:right`
"""
struct TableCellStyle
    color::RGBAf
    textcolor::RGBAf
    font::NativeFont
    fontsize::Float32
    align::Symbol
    fonts::Any
end

function TableCellStyle(
        style::TableCellStyle; color = style.color, textcolor = style.textcolor,
        font = style.font, fontsize = style.fontsize, align = style.align
    )
    new_font = to_font(style.fonts, font)::NativeFont
    return TableCellStyle(to_color(color), to_color(textcolor), new_font, fontsize, align, style.fonts)
end

"""
    TableColors

The colors of a `Table` by name, for example `cell.colors.accent` in a `style` function. Every color is an `RGBAf`.
"""
struct TableColors
    colors::Dict{Symbol, RGBAf}
end

Base.propertynames(colors::TableColors) = Tuple(sort!(collect(keys(getfield(colors, :colors)))))
function Base.getproperty(colors::TableColors, name::Symbol)
    available = getfield(colors, :colors)
    haskey(available, name) && return available[name]
    return error("The table has no color `$name`, only $(join(propertynames(colors), ", ")). Add it with `colors = ($name = ...,)`.")
end

color_dict(colors::Dict{Symbol, RGBAf}) = colors
color_dict(colors) = Dict{Symbol, RGBAf}(name => to_color(to_value(color)) for (name, color) in pairs(colors))
# Every set of names is a new `NamedTuple` type, which must not compile anything.
function color_dict(@nospecialize(colors::NamedTuple))
    dict = Dict{Symbol, RGBAf}()
    for i in 1:nfields(colors)
        dict[fieldname(typeof(colors), i)] = to_color(to_value(getfield(colors, i)))
    end
    return dict
end

contrasting_text(color) = _relative_luminance(color) >= 0.5f0 ? RGBAf(0, 0, 0, 1) : RGBAf(1, 1, 1, 1)

# Theme colors that depend on other ones follow when only those are set.
function derived_table_colors(theme_colors, set_colors)
    background = get(set_colors, :background, theme_colors[:background])
    accent = get(set_colors, :accent, theme_colors[:accent])
    default_contrast = haskey(set_colors, :background) ? automatic : theme_colors[:text]
    contrast = get(set_colors, :text, default_contrast)
    derived = color_dict(derive_colors(; accent, contrast, background))

    (haskey(set_colors, :background) || haskey(set_colors, :text)) && return derived
    haskey(set_colors, :accent) && return filter(((name, _),) -> name in (:text_on_accent, :accent_subtle), derived)
    return Dict{Symbol, RGBAf}()
end

function table_colors(theme_colors, set_colors)
    base = merge(theme_colors, derived_table_colors(theme_colors, set_colors), set_colors)
    colors = Dict{Symbol, RGBAf}(
        :cell => base[:background], :cell_text => base[:text],
        :stripe => base[:surface_subtle], :hover => base[:accent_subtle],
        :selected => base[:accent], :selected_text => base[:text_on_accent],
        :header => base[:surface], :header_text => base[:text],
        :grid => base[:border],
        :scrollbar => to_color((base[:text], 0.3)), :scrollbar_active => to_color((base[:text], 0.5)),
    )
    for (fill, text) in (:selected => :selected_text, :header => :header_text)
        is_opaque = haskey(set_colors, fill) && alpha(set_colors[fill]) > 0.5
        is_opaque && (colors[text] = contrasting_text(set_colors[fill]))
    end
    return TableColors(merge(base, colors, set_colors))
end

"""
    TableContent

What the `format` function of a `Table` receives:

- `row`: index of the row in the data
- `column`, `column_index`: name and index of the column
- `value`: the value in the data
- `data`: the whole row, e.g. `data.name` for the value in the column `name`
"""
struct TableContent
    row::Int
    column::Symbol
    column_index::Int
    value::Any
    data::TableRow
end

"""
    TableCell

What the styling and selection functions of a `Table` receive:

- `row`: index of the row in the data
- `position`: index of the row in the displayed order, which differs from `row` when sorted
- `column`, `column_index`: name and index of the column
- `value`: the value in the data
- `data`: the whole row, e.g. `data.name` for the value in the column `name`
- `selected`: whether the cell is selected
- `highlighted`: whether the cell belongs to the hovered row or cell, depending on the table's `selection`
- `hover`: `(row, column_index)` of the cell under the mouse, or `(0, 0)`
- `hover_position`: the `position` of the row under the mouse, or `0`
- `colors`: the [`TableColors`](@ref) of the table
"""
struct TableCell
    row::Int
    position::Int
    column::Symbol
    column_index::Int
    value::Any
    data::TableRow
    selected::Bool
    highlighted::Bool
    hover::Tuple{Int, Int}
    hover_position::Int
    colors::TableColors
end

"""
    TableHeaderCell

What the styling functions for the header of a `Table` receive:

- `column`, `column_index`: name and index of the column
- `value`: the header text
- `sort_direction`: `:ascending`, `:descending` or `nothing` if the table is not sorted by this column
- `colors`: the [`TableColors`](@ref) of the table
"""
struct TableHeaderCell
    column::Symbol
    column_index::Int
    value::Any
    sort_direction::Union{Nothing, Symbol}
    colors::TableColors
end

function table_content(data, row, col)
    name, values = data[col]
    return TableContent(row, name, col, values[row], TableRow(data, row))
end

function table_cell(
        data, row, position, col, colors;
        selected = false, highlighted = false, hover = (0, 0), hover_position = 0
    )
    name, values = data[col]
    return TableCell(
        row, position, name, col, values[row], TableRow(data, row),
        selected, highlighted, hover, hover_position, colors
    )
end

column_align(align, values, col, default) = align
column_align(aligns::AbstractVector, values, col, default) = column_align(aligns[mod1(col, length(aligns))], values, col, default)
column_align(f::Function, values, col, default) = column_align(f(values), values, col, default)
column_align(::Automatic, values, col, default) = default

default_column_align(values) = is_number_column(eltype(values)) ? :right : :left

is_number_column(::Type{T}) where {T} = T <: Union{Missing, Number} && !(T <: Union{Missing, Bool})

stripes_layer(style, cell) = isodd(cell.position) ? TableCellStyle(style; color = cell.colors.stripe) : style
hover_layer(style, cell) = cell.highlighted ? TableCellStyle(style; color = cell.colors.hover) : style
function selected_layer(style, cell)
    cell.selected || return style
    return TableCellStyle(style; color = cell.colors.selected, textcolor = cell.colors.selected_text)
end

const TABLE_STYLE_LAYERS = (stripes = stripes_layer, hover = hover_layer, selected = selected_layer)

style_layer(f) = f
function style_layer(name::Symbol)
    haskey(TABLE_STYLE_LAYERS, name) && return TABLE_STYLE_LAYERS[name]
    return error("Unknown table style layer $(repr(name)). Use $(join(repr.(keys(TABLE_STYLE_LAYERS)), ", ")) or functions.")
end

add_style_layers!(functions, layer, data) = push!(functions, style_layer(layer))
add_style_layers!(functions, ::Nothing, data) = functions
add_style_layers!(functions, layer::FromData, data) = add_style_layers!(functions, layer.f(TableColumns(data)), data)
function add_style_layers!(functions, layers::Union{AbstractVector, Tuple}, data)
    foreach(layer -> add_style_layers!(functions, layer, data), layers)
    return functions
end

style_layers(layers, data) = add_style_layers!(Any[], layers, data)

cell_layers(layers::Union{Nothing, AbstractVector, Tuple}, data) = style_layers(layers, data)
cell_layers(layer, data) = style_layers([:stripes, layer, :hover, :selected], data)

returned_style(style::TableCellStyle) = style
returned_style(other) = error("A table style function must return a `TableCellStyle`, not $(repr(other)). Return the style it got for no change.")

function styled(style, layers, cell)
    for layer in layers
        style = returned_style(layer(style, cell))::TableCellStyle
    end
    return style
end

cell_text(content, digits) = string(content)
cell_text(content::AbstractFloat, ::Nothing) = string(content)
function cell_text(content::AbstractFloat, digits)
    isfinite(content) || return string(content)
    integer_digits = abs(content) < 1 ? 0 : floor(Int, log10(abs(content))) + 1
    rounded = round(content; sigdigits = max(digits, integer_digits))
    return chopsuffix(string(rounded), ".0")
end

formatted_text(::Nothing, digits, content) = cell_text(content.value, digits)
formatted_text(format, digits, content) = cell_text(format(content), digits)

function text_width(text, font, fontsize)
    return widths(layout_text(nothing, text, TextAttributes(; font, fontsize)).bbox)[1]
end

# Adds up glyph advances until the text is too wide, so long texts cost no more than what fits.
function shorten_to_width(text, available, font, fontsize)
    advance(char) = GlyphExtent(find_font_for_char(char, font), char).hadvance * fontsize
    ellipsis_width = advance('…')

    x = 0.0f0
    n_fitting = 0
    for (n, char) in enumerate(text)
        x = char == '\n' ? 0.0f0 : x + advance(char)
        if x > available
            return ellipsis_width <= available ? rstrip(first(text, n_fitting)) * "…" : ""
        end
        x + ellipsis_width <= available && (n_fitting = n)
    end
    return text
end

aligned_x(align, x, width, pad) = error("Table cells can be aligned :left, :center or :right, not $(repr(align)).")
function aligned_x(align::Symbol, x, width, pad)
    align === :left && return x + pad[1]
    align === :right && return x + width - pad[2]
    align === :center && return x + (pad[1] + width - pad[2]) / 2
    return error("Table cells can be aligned :left, :center or :right, not $(repr(align)).")
end

index_matches(::Colon, i) = true
index_matches(indices, i) = i in indices

is_selected(regions, row, col) = any(s -> index_matches(s.rows, row) && index_matches(s.columns, col), regions)

is_highlighted(selection, cell, hover) = cell == hover
function is_highlighted(selection::Symbol, cell, hover)
    selection in (:row, :multirow) && return first(cell) == first(hover)
    selection in (:cell, :multicell) && return cell == hover
    return false
end

toggle_only(region, selected) = selected == [region] ? TableSelection[] : [region]
toggle(region, selected) = region in selected ? filter(!=(region), selected) : [selected; region]

toggle_key_pressed(table) = ispressed(
    table.blockscene,
    Keyboard.left_control | Keyboard.right_control | Keyboard.left_super | Keyboard.right_super
)
range_key_pressed(table) = ispressed(table.blockscene, Keyboard.left_shift | Keyboard.right_shift)

function toggle_multiple(table, region)
    change = toggle_key_pressed(table) ? toggle : toggle_only
    return change(region, table.selected[])
end

function select_multiple_rows(table, cell)
    selected = table.selected[]
    if range_key_pressed(table) && !isempty(selected)
        range = rows_between(table.plot.sort_perm[], last(selected), cell.position)
        return [setdiff(selected, range); range]
    end
    return toggle_multiple(table, TableSelection(cell.row, :))
end

# The anchor stays last, so that the next range starts from it again.
function rows_between(displayed_rows, anchor, position)
    anchor_position = something(findfirst(row -> index_matches(anchor.rows, row), displayed_rows), position)
    step = position < anchor_position ? -1 : 1
    return [TableSelection(displayed_rows[p], :) for p in position:-step:anchor_position]
end

const TABLE_SELECTION_PRESETS = (
    none = (table, cell) -> nothing,
    row = (table, cell) -> toggle_only(TableSelection(cell.row, :), table.selected[]),
    cell = (table, cell) -> toggle_only(TableSelection(cell.row, cell.column_index), table.selected[]),
    multirow = select_multiple_rows,
    multicell = (table, cell) -> toggle_multiple(table, TableSelection(cell.row, cell.column_index)),
)

click_function(f) = f
function click_function(name::Symbol)
    haskey(TABLE_SELECTION_PRESETS, name) && return TABLE_SELECTION_PRESETS[name]
    return error("Unknown table selection $(repr(name)). Use one of $(join(repr.(keys(TABLE_SELECTION_PRESETS)), ", ")) or a function.")
end

update_selection!(table, ::Nothing) = nothing
update_selection!(table, selected) = update!(table.attributes; selected = selected)

row_height(::Automatic, row, default) = default
row_height(height::Number, row, default) = height
row_height(heights::AbstractVector, row, default) = get(heights, row, default)

mean_row_height(heights, n_rows, default) = sum(row -> row_height(heights, row, default), 1:n_rows) / n_rows

"Heights of the visible parts of the displayed rows, where the first and last can be cut off. Rounding keeps them on whole pixels."
function visible_heights(heights, offset)
    fraction = Float32(offset - floor(offset))
    fraction == 0 && return heights
    cut_part(height) = min(height, round(fraction * height))
    visible = copy(heights)
    visible[1] -= cut_part(heights[1])
    visible[end] = cut_part(heights[end])
    return visible
end

function row_centers(heights, visible, bottoms)
    first_center = bottoms[1:min(1, end)] .+ heights[1:min(1, end)] ./ 2
    other_centers = bottoms[2:end] .+ visible[2:end] .- heights[2:end] ./ 2
    return [first_center; other_centers]
end

fitting_height(fontsize, padding) = round(1.2f0 * fontsize) + padding[3] + padding[4]

function plot!(plot::TablePlot)
    # Basic dimensions from data
    map!(length, plot, :data, :n_cols)
    map!(plot, :data, :n_rows) do data
        return isempty(data) ? 0 : length(last(first(data)))
    end

    # Header texts: the column names, or `column_names` in the same order.
    map!(plot, [:data, :column_names], :col_names) do data, names
        names === automatic && return String[string(first(column)) for column in data]
        length(names) == length(data) ||
            error("`column_names` has $(length(names)) names for $(length(data)) columns.")
        return String[string(name) for name in names]
    end

    # Sort permutation - recomputed when sort settings or data change
    map!(plot, [:sort_column, :sort_direction, :data, :n_rows], :sort_perm) do col, dir, data, nr
        if col == 0 || nr == 0 || col > length(data)
            return collect(1:nr)
        end
        return sortperm(last(data[col]); rev = (dir == :descending))
    end

    map!(fitting_height, plot, [:fontsize, :padding], :default_row_height)
    map!(default_automatic, plot, [(:header, :fontsize), :fontsize], :header_fontsize)
    map!(plot, [(:header, :height), :header_fontsize, :padding], :header_height) do height, fontsize, padding
        return default_automatic(height, round(1.2f0 * fitting_height(fontsize, padding)))
    end

    # Visible rows: all, at most `max_visible_rows`, or (`automatic`) as many as
    # fit below the header in `fit_height`.
    map!(
        plot, [:n_rows, :max_visible_rows, :fit_height, :header_height, :default_row_height, :row_heights],
        :visible_rows
    ) do nr, mvr, fit_height, hh, default_rh, rh
        mvr === nothing && return nr
        mvr === automatic || return min(nr, mvr)
        nr == 0 && return 0
        return min(nr, max(1, floor(Int, (fit_height - hh) / mean_row_height(rh, nr, default_rh))))
    end

    # The displayed rows: `positions` in the sorted order and the data rows there.
    map!(plot, [:n_rows, :visible_rows, :scroll_offset], :row_offset) do nr, vr, offset
        return clamp(Float64(offset), 0.0, Float64(nr - vr))
    end
    map!(plot, [:sort_perm, :visible_rows, :row_offset], [:positions, :data_rows]) do perm, vr, offset
        positions = (floor(Int, offset) + 1):(ceil(Int, offset) + vr)
        return (positions, perm[positions])
    end

    theme_colors = merge(color_dict(DEFAULT_COLORS), color_dict(theme(parent_scene(plot), :colors; default = (;))))
    map!(set_colors -> table_colors(theme_colors, color_dict(set_colors)), plot, :colors, :table_colors)

    map!(
        plot, [:data, :table_colors, :font, :fontsize, :align, :fonts], :column_styles
    ) do data, colors, cell_font, fontsize, align, fonts
        font = to_font(fonts, cell_font)
        return map(eachindex(data)) do col
            values = last(data[col])
            column_alignment = column_align(align, values, col, default_column_align(values))
            return TableCellStyle(colors.cell, colors.cell_text, font, fontsize, column_alignment, fonts)
        end
    end
    map!(cell_layers, plot, [:style, :data], :layers)

    map!(
        plot, [
            :data, :col_names, :sort_column, :sort_direction, :table_colors, :header_style, :column_styles,
            (:header, :font), :header_fontsize, (:header, :align), :font, :fonts,
        ], :header_styles
    ) do data, names, sort_col, sort_dir, colors, header_style, column_styles, header_font, fontsize, align, default_font, fonts
        layers = style_layers(header_style, data)
        font = to_font(fonts, default_automatic(header_font, default_font))
        return map(eachindex(data)) do col
            name, values = data[col]
            column_alignment = column_align(align, values, col, column_styles[col].align)
            style = TableCellStyle(colors.header, colors.header_text, font, fontsize, column_alignment, fonts)
            sort_direction = col == sort_col ? sort_dir : nothing
            return styled(style, layers, TableHeaderCell(name, col, names[col], sort_direction, colors))
        end
    end

    # Widths for `column_widths = :fit`: the widest text of each column plus the
    # cell padding. All rows count in their unselected look, so the widths stay
    # put while scrolling, sorting and selecting, and headers leave room for the
    # sort indicator.
    map!(
        plot, [
            :column_widths, :data, :col_names, :n_rows, :format, :round_digits, :table_colors, :column_styles, :layers,
            :header_styles, (:header, :show_sort_indicator), :padding,
        ], :fit_widths
    ) do cw, data, names, nr, format, digits, colors, column_styles, layers, header_styles, indicator, pad
        cw === :fit || return Float32[]
        return map(eachindex(data)) do col
            label = indicator ? names[col] * " ↓" : names[col]
            w = text_width(label, header_styles[col].font, header_styles[col].fontsize)
            for row in 1:nr
                text = formatted_text(format, digits, table_content(data, row, col))
                style = styled(column_styles[col], layers, table_cell(data, row, row, col, colors))
                w = max(w, text_width(text, style.font, style.fontsize))
            end
            return Float32(w + pad[1] + pad[2])
        end
    end

    map!(plot, [:bbox, :n_cols, :column_widths, :fit_widths], :col_widths) do bbox, nc, cw, fit
        nc == 0 && return Float32[]
        cw === :fit && return fit
        cw === automatic && return fill(Float32(width(bbox) / nc), nc)
        cw isa Number && return fill(Float32(cw), nc)
        return Float32.(cw)
    end

    map!(plot, [:data_rows, :default_row_height, :row_heights], :row_height_vec) do rows, default_height, heights
        return Float32[row_height(heights, row, default_height) for row in rows]
    end
    map!(visible_heights, plot, [:row_height_vec, :row_offset], :visible_row_heights)

    # Table dimensions (for layout feedback)
    map!(plot, [:visible_rows, :header_height, :col_widths, :visible_row_heights], [:table_width, :table_height]) do vr, hh, cw, rhv
        w = isempty(cw) ? 200.0f0 : sum(cw)
        h = Float32(hh + (isempty(rhv) ? 0.0f0 : sum(rhv)))
        return (w, h)
    end

    # The scrollbar runs down the right edge of the rows, in units of rows. It
    # shows only when the rows do not all fit.
    map!(
        plot, [
            :bbox, :table_width, :table_height, :header_height, :n_rows, :visible_rows,
            :row_offset, (:scrollbar, :visible), (:scrollbar, :size),
        ], [:scrollbar_geometry, :scrollbar_shown]
    ) do bbox, tw, th, hh, nr, vr, offset, visible, sbsize
        track = Rect2f((left(bbox) + tw - sbsize - 2, top(bbox) - th), (sbsize, th - hh))
        geometry = ScrollbarGeometry(true, track, nr, vr, offset)
        return (geometry, visible && is_scrollable(geometry))
    end
    map!(thumb_capsule, plot, :scrollbar_geometry, :scrollbar_thumb)
    map!(plot, [:scrollbar_active, :table_colors], :scrollbar_color) do active, colors
        return active ? colors.scrollbar_active : colors.scrollbar
    end
    map!(colors -> colors.grid, plot, :table_colors, :grid_color)

    # Rectangles of the header cells, followed by the visible cells row by row.
    # Using scatter with BezierPath rectangle marker is more efficient than poly for many rects
    map!(
        plot, [
            :bbox, :col_widths, :n_cols, :row_height_vec, :visible_row_heights, :header_height,
            (:grid, :visible), (:grid, :show_horizontal_lines), (:grid, :show_vertical_lines),
        ], [:cell_positions, :cell_sizes, :cell_centers, :line_points]
    ) do bbox, cw, nc, full_heights, visible, hh, show_grid, show_h, show_v
        (nc == 0 || isempty(cw)) && return (Point2f[], Vec2f[], Float32[], Point2f[])

        heights = Float32[hh; visible]
        n_rows = length(heights)
        col_x = left(bbox) .+ cumsum(Float32[0; cw])
        row_y = top(bbox) .- cumsum(Float32[0; heights])

        cell_pos = Point2f[(col_x[col], row_y[row]) for row in 1:n_rows for col in 1:nc]
        cell_sz = Vec2f[(cw[col], heights[row]) for row in 1:n_rows for col in 1:nc]
        centers = Float32[row_y[1] - hh / 2; row_centers(full_heights, visible, row_y[3:end])]
        cell_centers = repeat(centers; inner = nc)

        lines = Point2f[]
        if show_grid && show_h
            for y in row_y
                push!(lines, Point2f(first(col_x), y), Point2f(last(col_x), y))
            end
        end
        if show_grid && show_v
            for x in col_x
                push!(lines, Point2f(x, first(row_y)), Point2f(x, last(row_y)))
            end
        end
        return (cell_pos, cell_sz, cell_centers, lines)
    end

    map!(plot, [:data, :data_rows, :col_names, :format, :round_digits], :full_texts) do data, rows, names, format, digits
        texts = copy(names)
        for row in rows, col in eachindex(data)
            push!(texts, formatted_text(format, digits, table_content(data, row, col)))
        end
        return texts
    end

    map!(table_selections, plot, :selected, :selected_regions)

    map!(plot, [:hovered_cell, :data, :data_rows, :positions], [:hover, :hover_position]) do (i, col), data, rows, positions
        (i in eachindex(rows) && col in eachindex(data)) || return ((0, 0), 0)
        return ((rows[i], col), positions[i])
    end

    map!(
        plot, [
            :data, :data_rows, :positions, :selection, :selected_regions, :hover, :hover_position,
            :table_colors, :column_styles, :layers, :header_styles,
        ], :cell_styles
    ) do data, rows, positions, selection, selected_regions, hover, hover_position, colors, column_styles, layers, header_styles
        styles = copy(header_styles)
        for (row, position) in zip(rows, positions), col in eachindex(data)
            selected = is_selected(selected_regions, row, col)
            highlighted = is_highlighted(selection, (row, col), hover)
            cell = table_cell(data, row, position, col, colors; selected, highlighted, hover, hover_position)
            push!(styles, styled(column_styles[col], layers, cell))
        end
        return styles
    end

    map!(plot, :cell_styles, [:rect_colors, :text_colors, :text_fonts, :text_fontsizes, :text_aligns]) do styles
        rect_colors = RGBAf[style.color for style in styles]
        text_colors = RGBAf[style.textcolor for style in styles]
        fonts = NativeFont[style.font for style in styles]
        fontsizes = Float32[style.fontsize for style in styles]
        aligns = Tuple{Symbol, Symbol}[(style.align, :center) for style in styles]
        return (rect_colors, text_colors, fonts, fontsizes, aligns)
    end

    map!(
        plot, [:cell_positions, :cell_sizes, :cell_centers, :cell_styles, :padding], :text_positions
    ) do positions, sizes, centers, styles, pad
        return Point2f[
            (aligned_x(style.align, x, w, pad), center + (pad[3] - pad[4]) / 2)
                for ((x, _), (w, _), center, style) in zip(positions, sizes, centers, styles)
        ]
    end

    map!(
        plot, [
            :full_texts, :cell_sizes, :text_fonts, :text_fontsizes, :padding,
            :sort_column, :sort_direction, (:header, :show_sort_indicator),
        ], :text_strings
    ) do texts, sizes, cell_fonts, fontsizes, pad, sort_col, sort_dir, show_indicator
        rounding_tolerance = 0.01
        return map(eachindex(texts)) do i
            font, fontsize = cell_fonts[i], fontsizes[i]
            available = sizes[i][1] - pad[1] - pad[2] + rounding_tolerance
            show_indicator && i == sort_col || return shorten_to_width(texts[i], available, font, fontsize)

            indicator = sort_dir == :ascending ? " ↑" : " ↓"
            available -= text_width(indicator, font, fontsize)
            return shorten_to_width(texts[i], available, font, fontsize) * indicator
        end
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
        inspectable = plot.inspectable
    )

    map!(
        plot, [:bbox, :header_height, :table_width, :table_height], :rows_area
    ) do bbox, header_height, table_width, table_height
        lower_left = (left(bbox), top(bbox) - table_height)
        return round_to_IRect2D(Rect2f(lower_left, (table_width, table_height - header_height)))
    end

    map!(plot, [:n_cols; TABLE_TEXT_NODES], Symbol.(:header_, TABLE_TEXT_NODES)) do n_cols, values...
        return map(x -> x[1:min(n_cols, end)], values)
    end
    map!(plot, [:n_cols; TABLE_TEXT_NODES], Symbol.(:row_, TABLE_TEXT_NODES)) do n_cols, values...
        return map(x -> x[(n_cols + 1):end], values)
    end

    draw_table_texts!(plot, plot, :header_)

    # Single linesegments for grid
    lp = linesegments!(
        plot, plot[:line_points];
        color = plot.grid_color,
        linewidth = plot.attributes.grid.linewidth,
        inspectable = plot.inspectable
    )
    translate!(lp, 0, 0, 0.5)

    return plot
end

const TABLE_TEXT_NODES = [:text_positions, :text_strings, :text_colors, :text_fontsizes, :text_fonts, :text_aligns]

function draw_table_texts!(target, plot::TablePlot, prefix::Symbol)
    positions, text, color, fontsize, font, align = [plot[Symbol(prefix, node)] for node in TABLE_TEXT_NODES]
    texts = text!(
        target, positions;
        text, color, fontsize, font, align, fonts = plot.fonts, inspectable = plot.inspectable
    )
    translate!(texts, 0, 0, 1)
    return texts
end

"Scene with the texts of the rows and the scrollbar, which clips the texts of rows that are partly scrolled out."
function table_row_scene(blockscene, plot::TablePlot)
    rows_area = lift(identity, blockscene, plot.rows_area)
    scene = Scene(blockscene; viewport = rows_area, clear = false)
    campixel!(scene; absolute = true)

    draw_table_texts!(scene, plot, :row_)
    scrollbar = poly!(
        scene, plot.scrollbar_thumb; color = plot.scrollbar_color, visible = plot.scrollbar_shown,
        inspectable = plot.inspectable
    )
    translate!(scrollbar, 0, 0, 2)
    return scene
end

################################################################################
# HELPER FUNCTIONS FOR INTERACTION
################################################################################

function table_row_at_position(y_top, header_height, row_heights, y)
    y_offset = y_top - header_height - y
    y_offset < 0 && return :header
    for (row, height) in enumerate(row_heights)
        0 <= y_offset < height && return row
        y_offset -= height
    end
    return 0
end

function table_col_at_position(x_left, col_widths, x)
    x_offset = x - x_left
    for (col, width) in enumerate(col_widths)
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
get_actual_row(p::TablePlot, visual_row::Int) = p.data_rows[][visual_row]

# Get row data as NamedTuple
function get_row_data(p::TablePlot, row_idx::Int)
    data = p.data[]
    row_idx <= p.n_rows[] || return nothing
    return NamedTuple{Tuple(first.(data))}(Tuple(last(column)[row_idx] for column in data))
end

# Get cell data at (row, col)
function get_cell_data(p::TablePlot, row_idx::Int, col_idx::Int)
    data = p.data[]
    return (row_idx <= p.n_rows[] && col_idx <= length(data)) ? last(data[col_idx])[row_idx] : nothing
end

################################################################################
# TABLE BLOCK INITIALIZATION
################################################################################

function initialize_block!(t::Table)
    scene = t.blockscene
    t.row_click = Observable{Union{Nothing, NamedTuple}}(nothing)
    t.row_doubleclick = Observable{Union{Nothing, NamedTuple}}(nothing)
    t.cell_click = Observable{Union{Nothing, NamedTuple}}(nothing)
    t.cell_rightclick = Observable{Union{Nothing, NamedTuple}}(nothing)
    t.sort_change = Observable{Union{Nothing, NamedTuple}}(nothing)

    # Seed the plot's ComputeGraph straight from the block's attributes: the
    # recipe picks up every key it defines (reactively linked, so later
    # `update!(t.attributes; ...)` propagates) and ignores block-only ones
    # (selection, sortable, layout attrs, …). `t.data` is the positional arg.
    plot = tableplot!(scene, t.attributes, t.data)
    t.plot = plot
    t.rowscene = table_row_scene(scene, plot)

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
    e = events(scene)
    # Click times come from the tick clock, like the mouse state machine's
    # double clicks, so replayed and recorded events time them consistently.
    last_click_time = Ref(-Inf)
    last_click_cell = Ref((0, 0))
    was_inside = Ref(false)
    # While the scrollbar thumb is dragged: the pointer's coordinate along the
    # bar and the scroll offset when the drag started.
    drag = Ref{Union{Nothing, Tuple{Float32, Float32}}}(nothing)

    scroll_rows!(position) = set_scroll_offset!(t, t.snap_to_rows[] ? round(position) : position)
    function set_scrollbar_active!(active)
        attr[:scrollbar_active][] == active || update!(attr; scrollbar_active = active)
        return
    end
    function cancel_drag!()
        isnothing(drag[]) && return
        drag[] = nothing
        set_scrollbar_active!(false)
        return
    end
    on(scene, e.mousegesture) do _
        receives_events(scene) || cancel_drag!()
        return
    end

    function handle_pointer(position, butt)
        mp = Point2f(position)
        geometry = attr[:scrollbar_geometry][]

        # A drag can leave the viewport while its scene still receives input.
        if !isnothing(drag[])
            if !receives_events(scene) || (butt === nothing && !ispressed(e, Mouse.left))
                cancel_drag!()
            elseif butt === nothing
                scroll_rows!(dragged_position(geometry, drag[]..., mp))
                return Consume(true)
            elseif butt.button == Mouse.left && butt.action == Mouse.release
                drag[] = nothing
                set_scrollbar_active!(is_mouse_target(scene) && scrollbar_part(geometry, mp) !== :none)
                return Consume(true)
            else
                return Consume(true)
            end
        end

        if !is_inside_table(plot, mp) || !is_mouse_target(scene)
            if was_inside[]
                was_inside[] = false
                update!(attr; hovered_cell = (0, 0))
                set_scrollbar_active!(false)
            end
            return Consume(false)
        end

        was_inside[] = true
        # The scrollbar lies over the rows' right edge and takes the pointer there.
        part = attr[:scrollbar_shown][] ? scrollbar_part(geometry, mp) : :none
        set_scrollbar_active!(part !== :none)
        if part !== :none
            update!(attr; hovered_cell = (0, 0))
            if butt !== nothing && butt.button == Mouse.left && butt.action == Mouse.press
                part === :thumb ? (drag[] = (along(geometry, mp), geometry.position)) :
                    scroll_rows!(paged_position(geometry, mp))
                return Consume(true)
            end
            return Consume(false)
        end

        bbox = attr[:bbox][]
        row = table_row_at_position(top(bbox), attr[:header_height][], attr[:visible_row_heights][], mp[2])
        col = table_col_at_position(left(bbox), attr[:col_widths][], mp[1])

        over_cell = row isa Int && row > 0 && col > 0
        update!(attr; hovered_cell = over_cell ? (row, col) : (0, 0))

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

                t.sort_change[] = (column = col, direction = attr[:sort_direction][])
                return Consume(true)

            elseif row isa Int && row > 0 && col > 0
                actual_row = get_actual_row(plot, row)
                current_time = e.tick[].time

                # Double click check (same cell)
                if current_time - last_click_time[] < 0.3 && last_click_cell[] == (actual_row, col)
                    t.row_doubleclick[] = (row = actual_row, data = get_row_data(plot, actual_row))
                else
                    hover = (actual_row, col)
                    hover_position = plot.positions[][row]
                    cell = table_cell(
                        plot.data[], actual_row, hover_position, col, plot.table_colors[];
                        selected = is_selected(t.selected[], actual_row, col),
                        highlighted = is_highlighted(t.selection[], hover, hover), hover, hover_position
                    )
                    update_selection!(t, click_function(t.selection[])(t, cell))
                    row_data = get_row_data(plot, actual_row)
                    cell_value = get_cell_data(plot, actual_row, col)
                    t.row_click[] = (row = actual_row, data = row_data)
                    t.cell_click[] = (row = actual_row, column = col, value = cell_value)
                end

                last_click_time[] = current_time
                last_click_cell[] = (actual_row, col)
                return Consume(true)
            end

            # Handle right clicks
        elseif butt.button == Mouse.right && butt.action == Mouse.press
            if row isa Int && row > 0 && col > 0
                actual_row = get_actual_row(plot, row)
                t.cell_rightclick[] = (row = actual_row, column = col, value = get_cell_data(plot, actual_row, col))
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

    # Touchpads scroll in small steps, which add up here with `snap_to_rows`.
    # At either end the scroll is left to whatever lies beneath.
    wheel = Ref(0.0)
    on(scene, e.scroll; priority = 62) do (_, y)
        (is_mouse_target(scene) && is_inside_table(plot, Point2f(e.mouseposition[]))) ||
            return Consume(false)
        if !t.snap_to_rows[]
            has_moved = set_scroll_offset!(t, plot.row_offset[] - t.scroll_speed[] * y)
            has_moved && handle_pointer(e.mouseposition[], nothing)
            return Consume(has_moved)
        end
        sign(wheel[]) == -sign(y) && (wheel[] = 0.0)
        wheel[] += t.scroll_speed[] * y
        rows = trunc(Int, wheel[])
        wheel[] -= rows
        rows == 0 && return Consume(max_scroll_offset(plot) > 0)
        if !set_scroll_offset!(t, round(plot.row_offset[]) - rows)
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

"Scroll `t` past `offset` rows, within its range. Returns whether it moved."
function set_scroll_offset!(t::Table, offset::Real)
    offset = clamp(offset, 0, max_scroll_offset(t.plot))
    offset == t.plot.scroll_offset[] && return false
    update!(t.attributes; scroll_offset = offset)
    return true
end

"""
    scroll_to!(t::Table, row)

Scroll `t` as little as needed to show data row `row` (an index into the data,
like in `selected`), wherever sorting placed it.
"""
function scroll_to!(t::Table, row::Integer)
    p = t.plot
    position = findfirst(==(row), p.sort_perm[])
    isnothing(position) && return t
    offset, rows = p.scroll_offset[], p.visible_rows[]
    position - 1 < offset ? set_scroll_offset!(t, position - 1) :
        position > offset + rows ? set_scroll_offset!(t, position - rows) : nothing
    return t
end
