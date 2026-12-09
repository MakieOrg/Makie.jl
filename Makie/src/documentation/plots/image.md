# image

## Examples

```@figure
using FileIO
image(load(assetpath("cow.png")))
```

!!! info "Upgrading from Makie 0.24"

    Before 0.25, `image` ran the first matrix index along x on a normal y-up
    axis, spanned `0 .. n` instead of `0.5 .. n + 0.5` and did not fix the
    aspect. Typical code from that time needs these changes:

    - `image(rotr90(img))`, or `image(permutedims(img))` / `image(img')` with
      `yreversed = true`, to show a loaded picture upright: use `image(img)`.
    - `axis = (; aspect = DataAspect())` is now the default and can be dropped.
    - Matrices stored with the first index along x, such as
      `[f(x, y) for x in xs, y in ys]`: pass `transpose = false`, and
      `axis = (; yreversed = false, aspect = nothing)` for the old axis.
      Consider `heatmap` for such data.
    - Plots on top of an image without explicit bounds: pixel centers moved by
      half a pixel and now sit on integer coordinates.
    - `ylims!(ax, high, low)` no longer reverses the axis and throws an error
      instead. Set `yreversed = true` on the axis.

### Image or heatmap

`image` is meant for looking at pictures: photos, camera or microscope frames
and other image data, usually as loaded by `FileIO.load`. Its defaults show
such data upright and unsquished:

- `transpose = true` runs the first matrix index (rows) along y and the second
  (columns) along x.
- When `image` creates the axis, it sets `yreversed = true`, so row 1 is at the
  top, and `aspect = DataAspect()`, so pixels are square.
- `interpolate = true` blends neighboring pixels, as image viewers do when
  scaling.

These are only defaults. `transpose`, the axis' `xreversed`/`yreversed` and
its `aspect` can all be changed, see the sections below. `image!` into an
existing axis keeps that axis' settings. In a plain `Scene` there is no axis to
pass hints to, so y usually points up there; give reversed y bounds such as
`image!(scene, 0 .. w, h .. 0, img)` to put row 1 at the top.

[`heatmap`](@ref) follows the convention of the rest of Makie: the first matrix
index runs along x and the second along y, on a normal axis with y pointing up
and no fixed aspect. It is meant for values on a grid that you want to read
rather than look at as a picture, often with few cells, for example a
correlation matrix with the values written into the cells. Such data has no
natural "right way up". `heatmap` also accepts the centers or edges of every
row and column, so cells can have different widths and heights, while `image`
always spans evenly spaced pixels between two outer edges.

With `interpolate = false`, `image` draws each pixel as a sharp cell, which
looks like a heatmap. This mostly matters for small images, since individual
pixels are hard to see in large ones anyway.

### Axis hints

The hints only apply when `image` creates the axis, as in `image(img)` or
`image(fig[1, 1], img)`. `image!` into an existing axis leaves it unchanged, so
an axis with default settings shows the picture upside down and stretched:

```@figure
using FileIO
img = load(assetpath("cow.png"))
fig = Figure()
ax = Axis(fig[1, 1])
image!(ax, img)
fig
```

To show it upright and with square pixels, create the axis with the same
settings the hints would give:

```@figure
using FileIO
img = load(assetpath("cow.png"))
fig = Figure()
ax = Axis(fig[1, 1]; yreversed = true, aspect = DataAspect())
image!(ax, img)
fig
```

Alternatively, let `image` create the axis in a figure position. It returns
the axis, so you can keep working with it:

```@figure
using FileIO
img = load(assetpath("cow.png"))
fig = Figure()
ax, im = image(fig[1, 1], img)
ax.title = "Created by image"
fig
```

To turn the hints off, override them through the `axis` keyword:

```julia
image(img; axis = (; yreversed = false, aspect = nothing))
```

`DataAspect()` shrinks the axis to the image's aspect ratio inside its layout
cell, which can leave empty space next to the image. The
[Aspect ratios and automatic figure sizes](@ref) tutorial explains how to
remove these gaps with `colsize!`/`rowsize!` and `Aspect`, or with
`resize_to_layout!`.

### Handling different image layouts

The default `transpose = true` matches the layout used by `FileIO.load`,
NumPy, OpenCV and others: `image[i, j]` is the pixel in row `i` and column
`j`, so the first index runs along y and the second along x. Pass
`transpose = false` for matrices stored the other way around, with the first
index along x like in `heatmap`.

The pixel `image[1, 1]` always sits at the start of the x and y ranges. Which
corner of the screen that is depends on the axis: the `yreversed = true` axis
that `image` creates puts it at the top left. If your matrix stores its pixels
starting from a different corner, you can reorder the data with functions like
`reverse` or `permutedims` so it shows upright. The axis ticks then count the
pixels of the reordered copy, not the indices of your original matrix. To keep
the ticks matching the original indices, leave the data as it is and set the
axis directions to match how it is stored:

- rows stored from bottom to top: `axis = (; yreversed = false)`
- pixels within a row stored from right to left: `axis = (; xreversed = true)`
- first index along x instead of y: `transpose = false`, combined with the
  two settings above as needed

These settings also avoid copying the image data. With `image!` into an
existing axis, set `xreversed` and `yreversed` on that axis instead.

Below is a downscaled cow rendered with four combinations of these settings.
Each cell is labelled with its `(i, j)` index in the matrix. Only the first
one shows the cow upright, the others are appropriate for images stored
differently.

```@figure hide_code=true
using FileIO

function pixelate(img; max_side = 15)
    h, w = size(img)
    stride = max(1, max(h, w) ÷ max_side)
    return img[1:stride:end, 1:stride:end]
end

luminance(c) = let rgb = convert(Makie.Colors.RGB{Float32}, c)
    0.2126f0 * rgb.r + 0.7152f0 * rgb.g + 0.0722f0 * rgb.b
end

img = pixelate(load(assetpath("cow.png")))
settings = [(true, false, true), (true, true, true), (true, false, false), (false, false, true)]

f = Figure(size = (1100, 950))
for (n, (transpose, xreversed, yreversed)) in enumerate(settings)
    row, col = divrem(n - 1, 2) .+ (1, 1)
    nx, ny = transpose ? reverse(size(img)) : size(img)
    ax = Axis(f[row, col]; aspect = DataAspect(), xreversed, yreversed,
        title = "transpose = $transpose, xreversed = $xreversed, yreversed = $yreversed",
        xticks = 1:nx, yticks = 1:ny,
        xautolimitmargin = (0, 0), yautolimitmargin = (0, 0))
    image!(ax, img; transpose, interpolate = false)
    indices = vec(CartesianIndices(img))
    positions = [Point2f(transpose ? reverse(Tuple(I)) : Tuple(I)) for I in indices]
    labels = [string("(", I[1], ",", I[2], ")") for I in indices]
    colors = [luminance(img[I]) > 0.5 ? :black : :white for I in indices]
    text!(ax, positions; text = labels, align = (:center, :center),
        color = colors, fontsize = 9)
end
f
```

### Plotting on top of images

Without explicit bounds, the center of pixel `image[i, j]` is at `x = j`,
`y = i`, and the image spans `0.5 .. size(image, 2) + 0.5` along x and
`0.5 .. size(image, 1) + 0.5` along y. Because the axis is `yreversed`, y grows
downward, so other plots in the same axis can use column and row indices
directly as x and y. Note the order: a pixel found at `CartesianIndex(i, j)`
is plotted at `(j, i)`. With `transpose = false` the order matches, and the
center of `image[i, j]` is at `x = i`, `y = j`.

```@figure
using FileIO
img = load(assetpath("cow.png"))[1:25:end, 1:25:end]
fig, ax, _ = image(img; interpolate = false, axis = (;
    xticks = 1:size(img, 2), yticks = 1:size(img, 1)))
i, j = Tuple(argmax(Makie.Colors.Gray.(img)))
scatter!(ax, j, i; color = :red)
text!(ax, j, i; text = "brightest pixel [$i, $j]", align = (:right, :center),
    offset = (-10, 0), color = :red)
fig
```

### Explicit x/y bounds

When you pass `image(xs, ys, mat)` with explicit `xs`/`ys`, those bounds are
the outer edges of the image and replace the default extent, so
`image(0 .. 1, 0 .. 1, mat)` fills exactly the unit square. Note that this
differs from `heatmap`, where such bounds give the centers of the first and
last cells. `image[1, 1]` sits at the start of both ranges, so on an axis
with normal y direction, `image!(ax, (0, 1), (1, 0), mat)` places the first
row at the top. `image` still passes its axis hints. If the explicit y
bounds are meant to be shown the conventional way (low y at the bottom), set
`yreversed = false` yourself. With `DataAspect()` the axis follows the bounds,
not the pixel count, so `image(0 .. 1, 0 .. 1, mat)` is square for any matrix
size. Pass `axis = (; aspect = nothing)` if the bounds have very different
scales and the image should fill the axis instead.
