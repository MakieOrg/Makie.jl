# Table

The `Table` block displays tabular data with interactive features like row selection, column sorting, and scrolling.

After a cell click, `t.selection[]` holds the selected row as a named tuple
keyed by column name, and `t.cell_selection[]` holds the value in that cell.
Both start at `nothing`. Read `t.i_selected[]` for the source row index and
`t.i_selected_cell[]` for the `(row, column)` indices.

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
on(t.selection) do sel
    if sel !== nothing
        println("Selected: ", sel)
    end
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
    header = (
        color = RGBf(0.2, 0.4, 0.6),
        textcolor = :white, height = 35.0
    ),
    cell = (
        color_even = RGBf(0.95, 0.95, 1.0),
        color_odd = RGBf(0.9, 0.9, 0.95),
        color_selected = RGBf(0.7, 0.85, 1.0),
        height = 30.0
    )
)

# Select row 3 by default
t.i_selected[] = 3

fig
```

## Scrolling

When `max_visible_rows` is set, the table becomes scrollable:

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

## Per-Cell Colors

You can provide a matrix for `cell.color` and/or `cell.textcolor` to color individual cells:

```@figure
fig = Figure()

data = (
    name = ["Alice", "Bob", "Charlie", "Diana"],
    score = [95, 82, 78, 91],
    status = ["Pass", "Pass", "Fail", "Pass"]
)

# Create color matrix based on data
colors = [
    RGBf(0.9, 1.0, 0.9)  RGBf(0.9, 1.0, 0.9)  RGBf(0.9, 1.0, 0.9);
    RGBf(0.9, 1.0, 0.9)  RGBf(1.0, 1.0, 0.8)  RGBf(0.9, 1.0, 0.9);
    RGBf(0.9, 1.0, 0.9)  RGBf(1.0, 0.8, 0.8)  RGBf(1.0, 0.8, 0.8);
    RGBf(0.9, 1.0, 0.9)  RGBf(0.9, 1.0, 0.9)  RGBf(0.9, 1.0, 0.9)
]

t = Table(fig[1, 1];
    data = data,
    cell = (color = colors,)
)

fig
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

By default (`column_widths = :auto`) the columns share the table's width evenly.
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

## Attributes

```@attrdocs
Table
```
