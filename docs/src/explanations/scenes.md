# [Scenes](@id scene-explanation)

## What is a `Scene`?

`Scene`s are fundamental building blocks of Makie figures.
A Scene is like a container for `Plot`s and other `Scene`s.
`Scenes` have `Plot`s and `Subscenes` associated with them.
Every Scene also has a transformation, made up of _scale_, _translation_, and _rotation_.

!!! note
    Before the introduction of the `Figure` workflow, `Scene`s used to be the main container object which was returned from all plotting functions.
    Now, scenes are mostly an implementation detail for many users, unless they want to build custom solutions that go beyond what the default system offers.

A Scene's plots can be accessed via `scene.plots`.

A Scene's subscenes (also called children) can be accessed through `scene.children`.  This will return an Array of the `Scene`'s child scenes.  A child scene can be created by `childscene = Scene(parentscene)`.

Any `Scene` with an axis also has a `camera` associated with it; this can be accessed through `camera(scene)`, and its controls through `cameracontrols(scene)`.  More documentation about these is in the [Cameras](@ref) section.

`Scene`s have a configurable size. You can set the size in device-independent pixels by doing `Scene(size = (500, 500))`. (More about sizes, resolutions and units in [Figure size and resolution](@ref) or [How to match figure size, font sizes and dpi](@ref))

Any keyword argument given to the `Scene` will be propagated to its plots; therefore, you can set the palette or the colormap in the Scene itself.

## Subscenes

A subscene is no different than a normal Scene, except that it is linked to a "parent" Scene.  It inherits the transformations of the parent Scene, but can then be transformed independently of it.

## Scene Attributes

* `scene.clear = true`: If true, clears the content drawn in the scenes viewport and replaces it with the scenes `backgroundcolor`. See [Render Order](@ref render-order-page) for details.
* `render_graph`: Sets the scene's stages in GLMakie. See [SSAO](@ref) for an example.
* `size = (800, 600)`: Sets the size of the created window if the scene is the root scene.

## Transforming, Clipping and Fading Scenes

`frame_transform`, `clip` and `alpha` act on a scene together with everything in it, including its child scenes.
All three can be passed to `Scene` as values or observables, and changed later, for example with `scene.alpha[] = 0.5`.

* `frame_transform` is a 2D affine transform in figure pixels. It moves the finished scene, regardless of its camera. `Makie.frame_translation(offset)`, `Makie.frame_rotation(angle, center)` and `Makie.frame_scaling(factor, center)` create such transforms, which can be combined with `*`. Other transforms, such as a skew, can be written as a matrix, see [Transformation matrices](@ref).
* `clip` is the region outside of which nothing is drawn. It can be `automatic` (the scene's viewport, the default), `nothing` (no clipping beyond that of the parent scenes), or a shape in pixels relative to the viewport: a `Rect2`, a `Circle`, a `Makie.AnnularSector` or a vector of points forming a polygon. With `clear = true`, the background fills this region.
* `alpha` fades the finished scene, so that plots within it don't show through each other.

```@figure
root = Scene(backgroundcolor = :white, clear = true, size = (450, 200), camera = campixel!)
lines!(root, [0, 450], [100, 100], color = :black, linewidth = 10)

settings = [
    (; frame_transform = Makie.frame_rotation(pi / 8, Point2f(75, 100))),
    (; clip = Circle(Point2f(50, 50), 50)),
    (; alpha = 0.5),
]
for (i, kwargs) in enumerate(settings)
    child = Scene(
        root; viewport = Rect2i(150i - 125, 50, 100, 100), camera = campixel!,
        clear = true, backgroundcolor = :lightblue, kwargs...
    )
    scatter!(child, [35, 65], [50, 50], color = [:orange, :darkred], markersize = 50)
end

root
```

In nested scenes, a child's transform is applied on top of its parent's, clip regions are intersected, and alpha values multiply.
Mouse interactions follow the transformed scene and ignore the parts that are clipped away.
In WGLMakie, HTML widgets do not follow `frame_transform` and `alpha`.

### Fading and Transforming Blocks

Every block has an `alpha` attribute, which fades it including its decorations.
`Makie.frame_transform!(f, block)` transforms a whole block, where `f` computes the transform from the block's bounding box and is called again whenever the layout changes.
To clip only the plots of an axis, set the `clip` of its `scene`:

```@figure
f = Figure(size = (750, 280))

ax1 = Axis(f[1, 1], title = "frame_transform!")
Makie.frame_transform!(ax1) do bbox
    center = Makie.center(bbox)
    return Makie.frame_rotation(pi / 12, center) * Makie.frame_scaling(0.8, center)
end

ax2 = Axis(f[1, 2], title = "clip", aspect = 1)
map!(ax2.scene, ax2.scene.clip, ax2.scene.viewport) do viewport
    w, h = widths(viewport)
    return Circle(Point2f(w / 2, h / 2), min(w, h) / 2)
end

ax3 = Axis(f[1, 3], title = "alpha = 0.3", alpha = 0.3)

for ax in (ax1, ax2, ax3)
    heatmap!(ax, 0 .. 10, -1.5 .. 1.5, [sin(x) * y for x in 1:20, y in 1:20])
    lines!(ax, 0 .. 10, sin, color = :white, linewidth = 8)
end

f
```

### Transformation matrices

A `frame_transform` is a `Makie.Mat3f` that maps a position `(x, y, 1)` to its new place:

```
xx  xy  x0
yx  yy  y0
 0   0   1
```

`xx`, `xy`, `yx` and `yy` contain the scaling, rotation and skew, and `x0` and `y0` the translation in pixels.
The last row must always be `0 0 1`, because perspective is not supported.
Matrices are constructed column by column, so this one is `Makie.Mat3f(xx, yx, 0, xy, yy, 0, x0, y0, 1)`.

In the following example, three axes are skewed and staggered.
The `PolarAxis` and the rotated `Axis` are placed inside the second and third one, so they are skewed as well.
This includes their clip regions, for example the ring sector to which the `PolarAxis` clips its plots:

```@figure
f = Figure(size = (760, 430))
skew = Makie.Mat3f(1, 0.35, 0, 0, 1, 0, 0, 0, 1)

layers = map(1:3) do i
    ax = Axis(
        f; bbox = BBox(50, 290, 130, 300), title = "layer $i", limits = (0, 10, -1.5, 1.5),
        xgridvisible = false, ygridvisible = false
    )
    Makie.frame_transform!(_ -> Makie.frame_translation(Vec2f(215, -50) * (i - 1)) * skew, ax)
    return ax
end

lines!(layers[1], 0 .. 10, sin, linewidth = 4)

polar = PolarAxis(layers[2].blockscene; bbox = BBox(85, 255, 135, 295), thetalimits = (0, 1.5pi), rlimits = (2, 10))
scatter!(polar, range(0, 1.5pi, 60), range(1, 12, 60), color = 1:60, markersize = 20)

rotated = Axis(layers[3].blockscene; bbox = BBox(120, 230, 170, 260))
Makie.frame_transform!(bbox -> Makie.frame_rotation(pi / 6, Makie.center(bbox)), rotated)
heatmap!(rotated, [sin(x / 3) * cos(y / 3) for x in 1:20, y in 1:20])

f
```

## Modifying A Scene

Makie offers mutation functions to scale, translate and rotate your Scenes on the fly.

```@docs; canonical=false
translate!
rotate!
scale!
```

## Updating the Scene

When the Scene is changed, you may need to update several aspects of it.
Makie provides three main updating functions:

```@docs
update_cam!
```

## Events

Scenes have several pre-created event "hooks" (through Observables) that you can handle.  These can be accessed through `scene.events`, which returns an [`Events`](@ref) struct.
