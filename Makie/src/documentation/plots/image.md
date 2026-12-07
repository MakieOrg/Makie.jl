# image

## Examples

```@figure
using FileIO
image(load(assetpath("cow.png")))
```

Row 1 of the matrix appears at the top and column 1 at the left, like in an
image viewer. This works because `image` sets `yreversed = true`
as a hint on the freshly-created axis.

!!! warning "`image!` does not flip the y axis"

    The `yreversed = true` hint only applies when `image` creates a new axis.
    If you call `image!` to add into an existing axis, the y direction follows
    whatever that axis already had. Set `yreversed = true` on the axis
    yourself if you want the same upright orientation.

### Keeping the original aspect ratio

By default the axis stretches the image to fill its allocated space. Pass
`axis = (; aspect = DataAspect())` to keep the pixels at their natural 1:1
aspect ratio. See the "Aspect ratios and automatic figure sizes" tutorial for
more on how aspect ratios interact with the rest of the layout.

```@figure
using FileIO
image(load(assetpath("cow.png")); axis = (; aspect = DataAspect()))
```

### Handling different image layouts

The default layout is the one used by `FileIO.load`, NumPy, OpenCV and others:
`image[i, j]` is the pixel in row `i` and column `j`, so the first index runs
along y and the second along x. Pass `transpose = false` for matrices stored the
other way around, with the first index along x like in `heatmap`.

The pixel `image[1, 1]` always sits at the start of the x and y ranges. Which
corner of the screen that is depends on the axis: the `yreversed = true` axis
that `image` creates puts it at the top left. For a matrix whose first pixel
belongs in another corner, reverse the axis directions instead, for example
`xreversed = true` for pixels stored from right to left, or `yreversed = false`
for rows stored from bottom to top. Neither this nor `transpose` copies the
image data.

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
    aspect = DataAspect(), xticks = 1:size(img, 2), yticks = 1:size(img, 1)))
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
row at the top. `image` still sets `yreversed = true` as an axis hint.
If the explicit y bounds are meant to be shown the conventional way (low y at
the bottom), set `yreversed = false` yourself.
