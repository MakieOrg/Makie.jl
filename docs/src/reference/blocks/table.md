# Table

The `Table` block displays tabular data with interactive features like row selection, column sorting, and scrolling.

`data` can be any table that supports the [Tables.jl](https://github.com/JuliaData/Tables.jl) interface, for example a `DataFrame`.

Clicking a cell selects its row. `t.selected[]` holds the selected items, see [Selection](@ref table-selection).

```@figure
fig = Figure(size = (600, 200))

# Sample data
data = (
    name = ["Alice", "Bob", "Charlie", "Diana", "Eve"],
    age = [28, 35, 42, 31, 25],
    city = ["New York", "Los Angeles", "Chicago", "Houston", "Phoenix"]
)

t = Table(fig[1, 1]; data = data)

# Listen to selection changes
on(t.selected) do items
    println("Selected: ", items)
end

fig
```

## Styling

You can customize the appearance of the table with various styling attributes:

```@figure
fig = Figure()

data = (
    id = 1:10,
    name = ["Item $i" for i in 1:10],
    value = rand(10) .* 100
)

t = Table(fig[1, 1];
    data = data,
    colors = (
        header = RGBf(0.2, 0.4, 0.6),
        cell = RGBf(0.95, 0.95, 1.0),
        stripe = RGBf(0.9, 0.9, 0.95),
        selected = RGBf(0.7, 0.85, 1.0),
    ),
    header = (height = 35,),
    row_heights = 30
)

# Select row 3 by default
t.selected = 3

fig
```

## Scrolling

When `max_visible_rows` is set, the table becomes scrollable. Rows can be cut off at the top and bottom while scrolling,
set `snap_to_rows = true` to always move by whole rows.

Only the visible rows are styled and drawn, so set `max_visible_rows` for tables with many rows. `column_widths = :fit`
measures the texts of all rows, which takes about half a second for 10,000 rows with five columns.

```@figure
fig = Figure()

# Large dataset
data = (
    row = 1:50,
    name = ["Entry $i" for i in 1:50],
    value = rand(50)
)

t = Table(fig[1, 1];
    data = data,
    max_visible_rows = 10
)

fig
```

## Formatting values

`format` turns each value into the displayed text. It gets a [`Makie.TableContent`](@ref) and can return
a string or any other value, which is converted with `string`. Sorting still uses the original values.

Floating point numbers are shown with `round_digits = 3` significant digits, without cutting off digits before
the decimal point. Texts that are too wide for their column end in an ellipsis.

```@figure
using Printf

fig = Figure(size = (400, 200))
data = (name = ["Alice", "Bob", "Charlie"], score = [0.9512, 0.82, 0.7801])

Table(
    fig[1, 1]; data,
    format = c -> c.column == :score ? @sprintf("%.1f %%", 100 * c.value) : c.value,
)
fig
```

## Colors

All colors are in `colors`, which starts from the theme's [block colors](@ref "Block colors"). Usually it is enough to
set `accent`, `background` or `text`, and the colors derived from them follow. Each part of the table also has its own
color, which defaults to one of these: `cell`, `cell_text`, `stripe`, `hover`, `selected`, `selected_text`, `header`,
`header_text`, `grid`, `scrollbar` and `scrollbar_active`.

```@figure
fig = Figure(size = (600, 170))
data = (a = 1:4, b = 5:8, c = 9:12)

Table(fig[1, 1]; data, selected = 2, colors = (accent = :seagreen,))
Table(fig[1, 2]; data, selected = 2, colors = (selected = :gold, header = :black))
fig
```

## Styling cells

`font`, `fontsize` and `align` apply to all cells. By default, `align` puts numbers on the right and everything else on
the left. It can also be a single value, a vector with one value per column or a function of the column's values, where
`automatic` stands for the default. The header uses the same font size and alignment and a bold font, which can be
changed in `header`. Row and header heights fit the font size unless they are set.

Everything that depends on the cell is done by the layers in `style`. A layer is a function that gets the
[`Makie.TableCellStyle`](@ref) so far and the [`Makie.TableCell`](@ref), and returns a style: either a changed copy
or the one it got. Layers apply in order, so where two of them set the same property, the later one wins.

```@figure
using Makie: TableCellStyle

fig = Figure(size = (500, 250))
data = (
    name = ["Alice", "Bob", "Charlie", "Diana", "Eve"],
    score = [95, missing, 78, missing, 88],
    status = ["Pass", "Pending", "Fail", "Pending", "Pass"],
)

function gray_missing(style, cell)
    ismissing(cell.value) || return style
    return TableCellStyle(style; textcolor = cell.colors.text_muted, font = :italic)
end
function mark_failed(style, cell)
    cell.data.status == "Fail" || return style
    return TableCellStyle(style; color = cell.colors.failed)
end

Table(
    fig[1, 1]; data, selected = 4,
    colors = (failed = :mistyrose,),
    style = [:stripes, mark_failed, gray_missing, :hover, :selected],
)
fig
```

`cell.colors` has all colors of the table, including names you add yourself like `failed` here, so the same function works
with other colors.

The default layers are `[:stripes, :hover, :selected]`, and a list replaces them. A single function is applied after
`:stripes` and before `:hover` and `:selected`. `header_style` works the same way for headers, without default layers, and
passes a [`Makie.TableHeaderCell`](@ref).

### Styles that depend on the whole data

A style function only sees one cell and its row. If it needs more, for example the limits of a column, wrap a function in
[`Makie.FromData`](@ref) that gets the [`Makie.TableColumns`](@ref) and returns the style function. It is called again
when the data changes.

```@figure
using Makie: FromData, TableCellStyle

function color_scale(column; colormap = :Blues)
    gradient = cgrad(colormap)
    return FromData() do columns
        low, high = extrema(skipmissing(getproperty(columns, column)))
        return function (style, cell)
            (cell.column == column && !ismissing(cell.value)) || return style
            fraction = (cell.value - low) / (high - low)
            return TableCellStyle(style; color = gradient[0.6 * fraction])
        end
    end
end

fig = Figure(size = (420, 220))
data = (
    name = ["Alice", "Bob", "Charlie", "Diana", "Eve"],
    age = [25, 61, 35, 48, 19],
    score = [0.95, 0.31, missing, 0.62, 0.78],
)

Table(
    fig[1, 1]; data,
    style = [:stripes, color_scale(:age), color_scale(:score; colormap = :Greens), :hover, :selected],
)
fig
```

## [Selection](@id table-selection)

`t.selected[]` is a vector of [`Makie.TableSelection`](@ref), each with the `rows` and `columns` of a selected region.
It can be set to a row index, a tuple `(rows, columns)` of indices, ranges or `:`, a vector of these or `nothing`.

`selection` determines what a click does. The presets are `:none`, `:row`, `:cell`, `:multirow` and `:multicell`.
With the last two, Ctrl or Cmd adds and removes single rows or cells, and in `:multirow` Shift adds all rows
from the last selected one to the clicked one.

For anything else, `selection` can be a function that gets the table and the clicked [`Makie.TableCell`](@ref).
It returns the new selection, or `nothing` to leave it unchanged.

```@figure
fig = Figure(size = (500, 200))
data = (a = 1:4, b = 5:8, c = 9:12)

Table(
    fig[1, 1]; data,
    selection = (table, cell) -> (:, cell.column_index),
    selected = (:, 2),
)
fig
```

## Hovering

The `:hover` layer gives the hovered row or cell the color `hover`. For other effects, a layer can use `cell.hover`, the
`(row, column_index)` under the mouse, and `cell.hover_position`, its row in the displayed order.

```julia
function glow(style, cell)
    cell.hover_position == 0 && return style
    distance = hypot(cell.position - cell.hover_position, cell.column_index - cell.hover[2])
    color = Makie.lerp_oklab(RGBf(style.color), RGBf(cell.colors.accent), exp(-distance^2 / 4))
    return TableCellStyle(style; color)
end

Table(fig[1, 1]; data, style = [:stripes, glow, :selected])
```

## Sorting

Click on column headers to sort by that column. Click again to toggle between ascending and descending order.

```@figure
fig = Figure()

data = (
    name = ["Zebra", "Apple", "Mango", "Banana", "Cherry"],
    count = [5, 12, 8, 15, 3]
)

t = Table(fig[1, 1];
    data = data,
    sortable = true,
    header = (show_sort_indicator = true,)
)

# Sort by the second column (count), descending
t.sort_column[] = 2
t.sort_direction[] = :descending

fig
```


## Interaction events

Table includes various event fields which you can subscribe to.

| Field | Payload |
|:------|:--------|
| `row_click`, `row_doubleclick` | `(row, data)` with the row's data as a named tuple |
| `cell_click`, `cell_rightclick` | `(row, column, value)` with the value of the cell |
| `sort_change` | `(column, direction)` after sorting by clicking a header |

```julia
on(t, t.row_click) do click
    println("Clicked row $(click.row): $(click.data)")
end
```

Row indices refer to the source data, even when the table is sorted or scrolled.

## Column widths

By default (`column_widths = automatic`) the columns share the table's width evenly.
With `:fit`, each column is as wide as its widest text over all rows.
A number gives every column that width, and a vector sets each column's width.
`column_names` replaces the header texts, in the order of the data's columns.

```@figure
fig = Figure(size = (600, 200))
data = (
    name = ["Short", "A much longer name here", "Medium"],
    value = [1, 2, 3]
)
Table(fig[1, 1]; data = data, column_widths = :fit, column_names = ["Name", "Value"])
fig
```

## Cell types

```@docs
Makie.TableContent
Makie.TableCell
Makie.TableHeaderCell
Makie.TableCellStyle
Makie.TableColors
Makie.FromData
Makie.TableColumns
Makie.TableSelection
```

## Attributes

```@attrdocs
Table
```
