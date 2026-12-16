# ScrollArea

A `ScrollArea` is a clipped, scrollable region with its own `Scene` and `GridLayout`.
It is the building block for "make this content scrollable": put content into a `ScrollArea` and it clips to its bounds and scrolls when the content overflows.

Because a `ScrollArea` is an ordinary `Block`, it drops into **any** layout slot such as a figure cell, a [`Modal`](@ref), a [`Tabs`](@ref) tab, or nested inside another `ScrollArea`.
Scrollbars appear only on overflow, so you rarely have to think about it.
`scrollable = false` turns it into a plain clipped panel (no scrollbars, no scroll input), which is how `Modal`/`Tabs` host their content.

## A scrollable form

Content size is derived from the inner `GridLayout`'s determinable size, so
giving rows a `Fixed` height makes a long form overflow and scroll:

```@figure
fig = Figure(size = (360, 300))

area = ScrollArea(fig[1, 1])
for i in 1:30
    Label(area[i, 1], "param $i"; halign = :right, tellwidth = false)
    Slider(area[i, 2]; range = 0:100, startvalue = (i * 7) % 100, width = 150)
    rowsize!(area.layout, i, Fixed(30))
end
rowgap!(area.layout, 5)
colgap!(area.layout, 8)

fig
```

When rows extend beyond the scroll area, a scrollbar appears on the right.
Scroll with a wheel or trackpad, or drag the scrollbar thumb. You can also set
the scroll position programmatically.

```julia
area.scroll[] = Vec2f(0, area.contentsize[][2]) # jump to the bottom
```

## Composing: fixed + scrolling regions

Because scroll is opt-in, you can mix fixed and scrolling content by placing only the scrollable part in a `ScrollArea`.
This is the idiomatic way to build a [`Modal`](@ref) with a fixed header and a scrolling body:

```@figure
fig, ax, plt = scatter(rand(Point2f, 50))

modal = Modal(fig; title = "Settings", width = 360, height = 340)
Label(modal[1, 1], "Fixed header - stays put"; font = :bold, halign = :left, tellwidth = false)

# only this region scrolls
body = ScrollArea(modal[2, 1])
for i in 1:25
    Label(body[i, 1], "row $i"; halign = :right, tellwidth = false)
    Slider(body[i, 2]; range = 0:100, width = 150)
    rowsize!(body.layout, i, Fixed(28))
end
open!(modal)

fig
```

You can use a `ScrollArea` inside a tab or nest one scroll area inside another.
Each scroll area clips and scrolls its own content.

## Rebuilding content

Place a `Container` inside the scroll area and pass it to [`replace_content!`](@ref).
The scroll area follows changes to the container's size.

```julia
container = Container(area[1, 1])
replace_content!(container) do content
    for (row, name) in enumerate(names)
        Button(content[row, 1]; key = name, label = name)
    end
end
```

Pass the same `key` across rebuilds to reuse a widget when it moves. Use
`on(content, observable)` to tie listeners to the current build.

## Plotting directly

You can also plot straight into the scroll area's `Scene` (in viewport-local pixel
coordinates) via `content_scene(area)`, though placing blocks into
`area[row, col]` is usually what you want.

## Attributes

```@attrdocs
ScrollArea
```
