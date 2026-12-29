default_theme(scene) = generic_plot_attributes!(Attributes())
default_theme(::Type{<:Plot}) = Attributes(
    visible = true,
    transparency = false,
    inspectable = true,
    space = :data,
    inspector_label = automatic,
)

"""
### Generic attributes

- `visible::Bool = true` sets whether the plot will be rendered or not.
- `overdraw::Bool = false` sets whether the plot will draw over other plots. This specifically means ignoring depth checks in GL backends.
- `transparency::Bool = false` adjusts how the plot deals with transparency. In GLMakie `transparency = true` results in using Order Independent Transparency.
- `fxaa::Bool = true` adjusts whether the plot is rendered with fxaa (anti-aliasing).
- `inspectable::Bool = true` sets whether this plot should be seen by `DataInspector`.
- `depth_shift::Real = 0` Adjusts the depth value of a plot after all other transformations, i.e. in clip space,
    where `-1 <= depth <= 1`. This should be understood as a spatial transformation which moves the plot closer
    (negative values, less depth) or further away (positive values, more depth) from the viewer. The main purpose
    of this is to disambiguate plots which draw at the same depth, i.e. treat z-fighting.
- `model::Makie.Mat4f` sets a model matrix for the plot. This replaces adjustments made with `translate!`, `rotate!` and `scale!`.
- `space::Symbol = :data` sets the transformation space for box encompassing the volume plot. See `Makie.spaces()` for possible inputs.
- `clip_planes::Vector{Plane3f} = Plane3f[]`: allows you to specify up to 8 planes behind which plot objects get clipped (i.e. become invisible). By default clip planes are inherited from the parent plot or scene.
- `zorder_shift::Real = 0`: Adjust when a plot is drawn by shifting the z-index it is sorted by. The z-index is an
    estimate of the plots depth based on its data limits. This depth value is given in clip space, in a range from
    `-1 .. 1`, and is also affected by `depth_shift`.
    In W/GLMakie this is mainly useful for ordering transparent plots (with `transparency = false`), including
    partially transparent plots like `scatter`. Whenever such a plot is drawn, it will blend with what was drawn
    before it. Therefore it can be useful to make a plot draw earlier (negative) or later (positive). Note that
    whether a plot is under or over already drawn plots is checked independently. So this generally does not affect
    if a plot is covered by another (opaque) plot.
    In CairoMakie coverage is determined by "when" a plot draws, so `zorder_shift` can be used to make a plot draw
    under (negative shift) or over (positive shift) another one.
"""
function generic_plot_attributes!(attr)
    attr[:transformation] = :automatic
    attr[:model] = automatic
    attr[:visible] = true
    attr[:transparency] = false
    attr[:overdraw] = false
    attr[:inspectable] = true
    attr[:depth_shift] = 0.0f0
    attr[:space] = :data
    attr[:inspector_label] = automatic
    attr[:clip_planes] = automatic
    attr[:zorder_shift] = 0.0f0
    attr[:rasterize] = false
    return attr
end

function generic_plot_attributes(attr)
    return (
        transformation = :automatic,
        model = automatic,
        visible = attr[:visible],
        transparency = attr[:transparency],
        overdraw = attr[:overdraw],
        ssao = attr[:ssao],
        inspectable = attr[:inspectable],
        depth_shift = attr[:depth_shift],
        space = attr[:space],
        inspector_label = attr[:inspector_label],
        clip_planes = attr[:clip_planes],
        zorder_shift = attr[:zorder_shift],
        rasterize = attr[:rasterize],
    )
end

function mixin_generic_plot_attributes()
    return @DocumentedAttributes begin
        """
        Controls the inheritance or directly sets the transformations of a plot.
        Transformations include the transform function and model matrix as generated
        by `translate!(...)`, `scale!(...)` and `rotate!(...)`. They can be set
        directly by passing a `Transformation()` object or inherited from the
        parent plot or scene. Inheritance options include:
        - `:automatic`: Inherit transformations if the parent and child `space` is compatible
        - `:inherit`: Inherit transformations
        - `:inherit_model`: Inherit only model transformations
        - `:inherit_transform_func`: Inherit only the transform function
        - `:nothing`: Inherit neither, fully disconnecting the child's transformations from the parent

        Another option is to pass arguments to the `transform!()` function which
        then get applied to the plot. For example `transformation = (:xz, 1.0)`
        which rotates the `xy` plane to the `xz` plane and translates by `1.0`.
        For this inheritance defaults to `:automatic` but can also be set through
        e.g. `(:nothing, (:xz, 1.0))`.
        """
        transformation = :automatic
        "Sets a model matrix for the plot. This overrides adjustments made with `translate!`, `rotate!` and `scale!`."
        model = automatic
        "Controls whether the plot gets rendered or not."
        visible = true
        "Adjusts how the plot deals with transparency. In GLMakie `transparency = true` results in using Order Independent Transparency."
        transparency = false
        "Controls if the plot will draw over other plots. This specifically means ignoring depth checks in GL backends"
        overdraw = false
        "Adjusts whether the plot is rendered with ssao (screen space ambient occlusion). Note that this only makes sense in 3D plots and is only applicable with `fxaa = true`."
        ssao = false
        "Sets whether this plot should be seen by `DataInspector`. The default depends on the theme of the parent scene."
        inspectable = @inherit inspectable
        "Sets the transformation space for box encompassing the plot. See `Makie.spaces()` for possible inputs."
        space = :data
        """
        Adjusts whether the plot is rendered with fxaa (fast approximate anti-aliasing, GLMakie only).
        Note that some plots implement a better native anti-aliasing solution (scatter, text, lines).
        For them `fxaa = true` generally lowers quality. Plots that show smoothly interpolated data
        (e.g. image, surface) may also degrade in quality as `fxaa = true` can cause blurring.
        """
        fxaa = true
        "Sets a callback function `(plot, index, position) -> string` which replaces the default label generated by DataInspector."
        inspector_label = automatic
        """
        Clip planes offer a way to do clipping in 3D space. You can set a Vector of up to 8 `Plane3f` planes here,
        behind which plots will be clipped (i.e. become invisible). By default clip planes are inherited from the
        parent plot or scene. You can remove parent `clip_planes` by passing `Plane3f[]`.
        """
        clip_planes = @inherit clip_planes automatic
        """
        `depth_shift::Real = 0` Adjusts the depth value of a plot after all other transformations, i.e. in clip space,
        where `-1 <= depth <= 1`. This should be understood as a spatial transformation which moves the plot closer
        (negative values, less depth) or further away (positive values, more depth) from the viewer. The main purpose of
        this is to disambiguate plots which draw at the same depth, i.e. treat z-fighting.
        """
        depth_shift = 0.0f0
        """
        `zorder_shift::Real = 0`: Adjust when a plot is drawn by shifting the z-index it is sorted by. The z-index is an
        estimate of the plots depth based on its data limits. This depth value is given in clip space, in a range from
        `-1 .. 1`, and is also affected by `depth_shift`.

        In W/GLMakie this is mainly useful for ordering transparent plots (with `transparency = false`), including
        partially transparent plots like `scatter`. Whenever such a plot is drawn, it will blend with what was drawn
        before it. Therefore it can be useful to make a plot draw earlier (negative shift) or later (positive shift).
        Note that whether a plot is under or over already drawn plots is checked independently. So this generally does
        not affect if a plot is covered by another (opaque) plot.

        In CairoMakie coverage is determined by "when" a plot draws, so `zorder_shift` can be used to make a plot draw
        under (negative shift) or over (positive shift) another one.
        """
        zorder_shift = 0.0f0
        "Controls whether CairoMakie rasterizes a plot (true, >0) or not (false, 0). If an integer is given, it sets the pixel density for rasterization."
        rasterize = @inherit rasterize false
    end
end

"""
### Color attributes

- `colormap::Union{Symbol, Vector{<:Colorant}} = :viridis` sets the colormap that is sampled for numeric `color`s.
  `PlotUtils.cgrad(...)`, `Makie.Reverse(any_colormap)` can be used as well, or any symbol from ColorBrewer or PlotUtils.
  To see all available color gradients, you can call `Makie.available_gradients()`.
- `colorscale::Function = identity` color transform function. Can be any function, but only works well together with `Colorbar` for `identity`, `log`, `log2`, `log10`, `sqrt`, `logit`, `Makie.pseudolog10`, `Makie.Symlog10`, `Makie.AsinhScale`, `Makie.SinhScale`, `Makie.LogScale`, `Makie.LuptonAsinhScale`, and `Makie.PowerScale`.
- `colorrange::Tuple{<:Real, <:Real}` sets the values representing the start and end points of `colormap`. One or both end points can also be determined automatically by setting it to `Makie.automatic`. In this case the extrema of the color data are used.
- `nan_color::Union{Symbol, <:Colorant} = RGBAf(0,0,0,0)` sets a replacement color for `color = NaN`.
- `lowclip::Union{Nothing, Symbol, <:Colorant} = nothing` sets a color for any value below the colorrange.
- `highclip::Union{Nothing, Symbol, <:Colorant} = nothing` sets a color for any value above the colorrange.
- `alpha = 1.0` sets the alpha value of the colormap or color attribute. Multiple alphas like in `plot(alpha=0.2, color=(:red, 0.5))`, will get multiplied. `alpha = LayerAlpha(0.5)` fades the finished plot as a whole, so that its elements don't show through each other.
"""
function colormap_attributes!(attr, colormap)
    attr[:colormap] = colormap
    attr[:colorscale] = identity
    attr[:colorrange] = automatic
    attr[:lowclip] = automatic
    attr[:highclip] = automatic
    attr[:nan_color] = :transparent
    attr[:alpha] = 1.0
    return attr
end

function colormap_attributes(attr)
    return (
        colormap = attr[:colormap],
        colorscale = attr[:colorscale],
        colorrange = attr[:colorrange],
        lowclip = attr[:lowclip],
        highclip = attr[:highclip],
        nan_color = attr[:nan_color],
        alpha = attr[:alpha],
    )
end

function mixin_colormap_attributes(; kwargs...)
    attr = @DocumentedAttributes begin
        """
        Sets the colormap that is sampled for numeric `color`s.
        `PlotUtils.cgrad(...)`, `Makie.Reverse(any_colormap)` can be used as well, or any symbol from ColorBrewer or PlotUtils.
        To see all available color gradients, you can call `Makie.available_gradients()`.
        """
        colormap = @inherit colormap :viridis
        """
        The color transform function. Can be any function, but only works well together with `Colorbar` for `identity`, `log`, `log2`, `log10`, `sqrt`, `logit`, `Makie.pseudolog10`, `Makie.Symlog10`, `Makie.AsinhScale`, `Makie.SinhScale`, `Makie.LogScale`, `Makie.LuptonAsinhScale`, and `Makie.PowerScale`.
        """
        colorscale = identity
        "The values representing the start and end points of `colormap`."
        colorrange = automatic
        "The color for any value below the colorrange."
        lowclip = automatic
        "The color for any value above the colorrange."
        highclip = automatic
        "The color for NaN values."
        nan_color = :transparent
        "The alpha value of the colormap or color attribute. Multiple alphas like in `plot(alpha=0.2, color=(:red, 0.5))`, will get multiplied. `alpha = LayerAlpha(0.5)` fades the finished plot as a whole, so that its elements don't show through each other."
        alpha = 1.0
    end
    return filter_attributes!(attr; kwargs...)
end

"""
### 3D shading attributes

- `shading = true` controls if the plot object is shaded by the parent scenes lights or not. The lighting algorithm used is controlled by the scenes `shading` attribute.
- `diffuse::Vec3f = Vec3f(1.0)` sets how strongly the red, green and blue channel react to diffuse (scattered) light.
- `specular::Vec3f = Vec3f(0.4)` sets how strongly the object reflects light in the red, green and blue channels.
- `shininess::Real = 32.0` sets how sharp the reflection is.
- `backlight::Float32 = 0f0` sets a weight for secondary light calculation with inverted normals.
- `ssao::Bool = false` adjusts whether the plot is rendered with ssao (screen space ambient occlusion). Note that this only makes sense in 3D plots and is only applicable with `fxaa = true`.
"""
function shading_attributes!(attr)
    attr[:shading] = true
    attr[:diffuse] = 1.0
    attr[:specular] = 0.2
    attr[:shininess] = 32.0f0
    attr[:backlight] = 0.0f0
    return attr[:ssao] = false
end

function shading_attributes(attr)
    return (
        shading = attr[:shading],
        diffuse = attr[:diffuse],
        specular = attr[:specular],
        shininess = attr[:shininess],
        backlight = attr[:backlight],
        ssao = attr[:ssao],
    )
end

function mixin_shading_attributes()
    return @DocumentedAttributes begin
        "Controls if the plot object is shaded by the parent scenes lights or not. The lighting algorithm used is controlled by the scenes `shading` attribute."
        shading = true
        "Sets how strongly the red, green and blue channel react to diffuse (scattered) light."
        diffuse = 1.0
        "Sets how strongly the object reflects light in the red, green and blue channels."
        specular = 0.2
        "Sets how sharp the reflection is."
        shininess = 32.0f0
        "Sets a weight for secondary light calculation with inverted normals."
        backlight = 0.0f0
        "RPRMakie only attribute to set complex RadeonProRender materials.
        *Warning*, how to set an RPR material may change and other backends will ignore this attribute"
        material = nothing
    end
end

"""
    calculated_attributes!(trait::Type{<: AbstractPlot}, plot)

trait version of `calculated_attributes`
"""
calculated_attributes!(trait, plot) = nothing

"""
    calculated_attributes!(plot::AbstractPlot)

Fill in values that can only be calculated when we have all other attributes filled
"""
calculated_attributes!(plot::T) where {T} = calculated_attributes!(T, plot)

"""
Plots an image on a rectangle bounded by `x` and `y`.
"""
@recipe Image (
    x::EndPoints,
    y::EndPoints,
    image::AbstractMatrix{<:Union{FloatType, Colorant}},
) begin
    "Sets whether colors should be interpolated between pixels."
    interpolate = true
    """
    Sets which matrix index runs along x. The default `transpose = true` runs
    the first index along y and the second along x, the usual image layout
    (`FileIO.load`, NumPy, OpenCV): `image[i, j]` is the pixel in row `i` and
    column `j`. With `transpose = false` the first index runs along x and the
    second along y, like in `heatmap`. The pixel `image[1, 1]` always sits at
    the start of the x and y ranges.

    `image` sets `yreversed = true` and `aspect = DataAspect()` when it creates
    the axis, so that rows go down and pixels are square. Use `xreversed` and
    `yreversed` on the axis to show matrices stored with a different corner
    first.
    """
    transpose = true
    """
    Hides the background image used when the `image` argument is a `Resampler`.
    This may be useful with transparent images. Has no effect for other inputs.
    """
    background_visible = true
    mixin_generic_plot_attributes()...
    mixin_colormap_attributes()...
    fxaa = false
    """
    Sets an extra transform for the image's uv coordinates, composed on top of
    `transpose`. It acts in the matrix's own uv space: `(0, 0)` sits at the
    corner of `image[1, 1]`, the first uv coordinate runs along array dim 1 and
    the second along dim 2, both normalized to `0..1`. The attribute can be `I`,
    `scale::VecTypes{2}`, `(translation::VecTypes{2}, scale::VecTypes{2})`,
    any of `:rotr90`, `:rotl90`, `:rot180`, `:swap_xy`/`:transpose`, `:flip_x`, `:flip_y`, `:flip_xy`, or most
    generally a `Makie.Mat{2, 3, Float32}` or `Makie.Mat3f` as returned by `Makie.uv_transform()`.
    They can also be changed by passing a tuple `(op3, op2, op1)`.
    In CairoMakie the transform only applies when the image is drawn as a single
    texture; it is ignored when rendering falls back to per-cell rectangles
    (vector output with `interpolate = false`, or with clip planes).
    """
    uv_transform = automatic
    colormap = [:black, :white]
end

# `transpose` picks the default extents in `convert_arguments`, so it rides as
# a convert kwarg in addition to being readable as an attribute from backends.
used_attributes(::Type{<:Image}, args...) = (:transpose,)

"""
Plots a `data` matrix as a heatmap, i.e. a collection of rectangles colored
based on the values in `data`.

Note that `heatmap` is slower to render than `image` so `image` should be
preferred for large, regularly spaced grids.
"""
@recipe Heatmap (
    x::Union{EndPoints, RealVector, RealMatrix},
    y::Union{EndPoints, RealVector, RealMatrix},
    image::AbstractMatrix{<:Union{FloatType, Colorant}},
) begin
    "Sets whether colors should be interpolated"
    interpolate = false
    """
    Hides the background image used when the `image` argument is a `Resampler`.
    This may be useful with transparent images. Has no effect for other inputs.
    """
    background_visible = true
    mixin_generic_plot_attributes()...
    mixin_colormap_attributes()...
end

# Allow lower precision than just Float32, i.e. Float16, N0f8
const VolumeFloatTypes = Union{Float32, Float16, N0f8}
# densities, RGB colors or RGBA colors
const VolumeElTypes = Union{
    VolumeFloatTypes,
    Vec3{<:VolumeFloatTypes},
    Vec4{<:VolumeFloatTypes},
    RGB{<:VolumeFloatTypes},
    RGBA{<:VolumeFloatTypes},
}
const VolumeDataType = Array{<:VolumeElTypes, 3}

"""
Plots a volume with optional physical dimensions `x, y, z`.

All volume plots are derived from casting rays for each drawn pixel. These rays
intersect with the volume data to derive some color, usually based on the given
colormap. How exactly the color is derived depends on the algorithm used.
"""
@recipe Volume (
    x::EndPoints,
    y::EndPoints,
    z::EndPoints,
    volume::VolumeDataType,
) begin
    """
    Sets the volume algorithm that is used.

    #### `algorithm = :iso`

    Shows the surface where each `volume` data sample matches `isovalue` with a tolerance of `±isorange`.
    This algorithm expects float data.

    #### `algorithm = :mip`

    Shows the maximum intensity projection of the given float `volume` data. This derives the color of
    each  pixel from the largest value sampled along the respective ray.

    #### `algorithm = :absorption`

    `:absorption` may be thought of as a simple cloud or smoke rendering algorithm. This version
    uses float `volume` data to sample the `colormap`. The resulting RGBA color defines smoke/cloud
    color with the RGB component and the particle density with the alpha component. The `absorption`
    attribute can be used to globally scale the particle density.

    More specifically, the algorithm does the following. For each pixel a light ray is generated from
    the viewer/camera, which samples the volume front to back. Each sample acquires a color (RGB) and
    particle density (alpha) as explained above. The particle density is weighted by the ray step size
    and `absorption` to define the fraction of light that is reflected. A proportional amount of the
    sampled color is then added to the pixels color and the light intensity is reduced accordingly.

    Note that this is very simplified compared to reality. The algorithm does not consider the
    scene-set light source(s), changes in light color or any scattering beyond total reflection.

    #### `algorithm = :absorptionrgba`

    This algorithm skips the colormapping and instead directly samples colors (RGB) and particle
    densities (alpha) from RGBA `volume` data. Beyond that, the algorithm behaves the same as
    `:absorption`.

    #### `algorithm = :indexedabsorption`

    This algorithm replaces the float based colormapping of `:absorption` with direct indexing of
    the `colormap`.

    #### `algorithm = :additive`

    Accumulates colors along ray using `accumulated_color = 1 - (1 - accumulated_color) * (1 - sampled_color)`
    where `sampled_color` is a sample of volume data at the current ray step. `absorption` may be used to
    scale all `sampled_color` values. This algorithm expects RGBA `volume` data.

    Note that this algorithm can compute colors beyond `RGBA(1,1,1,1)`. These will then appear white.
    To fix this, try setting `absorption` to a value between 0 and 1 to scale down the intensity. If
    the intensity is too low the render will become dark or transparent. It might be helpful to do
    this on a dark background.
    """
    algorithm = :mip
    "Sets the target value for the :iso algorithm. `accepted = isovalue - isorange < value < isovalue + isorange`"
    isovalue = 0.5
    "Sets the maximum accepted distance from the isovalue for the :iso algorithm. `accepted = isovalue - isorange < value < isovalue + isorange`"
    isorange = 0.05
    "Sets whether the volume data should be sampled with interpolation."
    interpolate = true
    """
    Enables more accurate but slower depth handling. When turned off depth is based on the back vertices of the bounding
    box of the volume. When turned on it is based on the ray start point in front of the camera. For `algorithm = :iso`
    (and contours) it is based on the front most surface rendered.
    """
    enable_depth = true
    """
    Absorption is a scaling multiplier for the density (alpha) values sampled by `algorithm = :absorption`, `:absorptionrgba`
    and `:indexedabsorption`. Increasing it will increase the light absorbed by each sample.
    It is also used with `additive` as scaling prefactor for samples.
    """
    absorption = 1.0
    "Sets how many samples are taken along each ray through the volume."
    samples = 200
    mixin_generic_plot_attributes()...
    mixin_shading_attributes()...
    mixin_colormap_attributes()...
    backlight = 1.0
end

const VecOrMat{T} = Union{AbstractVector{T}, AbstractMatrix{T}}

"""
Plots a surface defined by a grid of vertices.
"""
@recipe Surface (x, y, z) begin
    "Can be set to an `Matrix{<: Union{Number, Colorant}}` to color surface independent of the `z` component. If `color=nothing`, it defaults to `color=z`. Can also be a `Makie.AbstractPattern`."
    color = nothing
    """
    Applies a "material capture" texture to the generated mesh. A matcap encodes
    lighting and color data of a material on a circular texture which is sampled
    based on normal vectors.
    """
    matcap = nothing
    "Inverts the normals generated for the surface. This can be useful to illuminate the other side of the surface."
    invert_normals = false
    "[(W)GLMakie only] Specifies whether the surface matrix gets sampled with interpolation."
    interpolate = true
    "Sets the color of the stroke along visible surface grid edges."
    strokecolor = @inherit patchstrokecolor
    """
    Sets the width of the stroke along visible surface grid edges in pixels. A width of 0 disables
    stroking. The stroke is drawn inwards from each edge as part of the surface itself, replacing
    the surface color rather than being layered on top. In WGLMakie, stroking must be enabled
    when the plot is created to take effect.
    """
    strokewidth = 0.0
    """
    Selects which edges are stroked. `:boundary` strokes only edges that belong to exactly one
    grid cell, i.e. the outer rim of the surface and the outlines of holes cut by NaN values.
    `:all` additionally strokes edges shared between grid cells at half width per cell, resulting
    in a wireframe-like appearance. Edges introduced by triangulating grid cells are never stroked.
    """
    strokeedges = :boundary
    """
    Sets a transform for uv coordinates, which controls how a texture is mapped to a surface.
    The attribute can be `I`, `scale::VecTypes{2}`, `(translation::VecTypes{2}, scale::VecTypes{2})`,
    any of `:rotr90`, `:rotl90`, `:rot180`, `:swap_xy`/`:transpose`, `:flip_x`, `:flip_y`, `:flip_xy`, or most
    generally a `Makie.Mat{2, 3, Float32}` or `Makie.Mat3f` as returned by `Makie.uv_transform()`.
    They can also be changed by passing a tuple `(op3, op2, op1)`.
    """
    uv_transform = automatic
    mixin_generic_plot_attributes()...
    mixin_shading_attributes()...
    mixin_colormap_attributes()...
end


"""
Plots a line connecting consecutive positions. `NaN` values are displayed as
gaps in the line.
"""
@recipe Lines (positions,) begin
    "The color of the line."
    color = @inherit linecolor
    "Sets the width of the line in screen units"
    linewidth = @inherit linewidth
    """
    Sets the dash pattern of the line. Options are `:solid` (equivalent to `nothing`), `:dot`, `:dash`, `:dashdot` and `:dashdotdot`.
    These can also be given in a tuple with a gap style modifier, either `:normal`, `:dense` or `:loose`.
    For example, `(:dot, :loose)` or `(:dashdot, :dense)`.

    For custom patterns have a look at [`Makie.Linestyle`](@ref).
    """
    linestyle = nothing
    """
    Sets the type of line cap used. Options are `:butt` (flat without extrusion),
    `:square` (flat with half a linewidth extrusion) or `:round`.
    """
    linecap = @inherit linecap
    """
    Controls the rendering at corners. Options are `:miter` for sharp corners,
    `:bevel` for "cut off" corners, and `:round` for rounded corners. If the corner angle
    is below `miter_limit`, `:miter` is equivalent to `:bevel` to avoid long spikes.
    """
    joinstyle = @inherit joinstyle
    "Sets the minimum inner join angle below which miter joins truncate. See also `Makie.miter_distance_to_angle`."
    miter_limit = @inherit miter_limit
    """
    Sets which attributes to cycle when creating multiple plots. The values to
    cycle through are defined by the parent Theme. Multiple cycled attributes can
    be set by passing a vector. Elements can
    - directly refer to a cycled attribute, e.g. `:color`
    - map a cycled attribute to a palette attribute, e.g. `:linecolor => :color`
    - map multiple cycled attributes to a palette attribute, e.g. `[:linecolor, :markercolor] => :color`
    """
    cycle = [:color]
    mixin_generic_plot_attributes()...
    mixin_colormap_attributes()...
    fxaa = false
end

"""
Plots line segments between each consecutive pair of positions.

This does not draw a connected line. It connects positions 1 and 2, 3 and 4, etc.
"""
@recipe LineSegments (positions,) begin
    "The color of the line."
    color = @inherit linecolor
    "Sets the width of the line in pixel units"
    linewidth = @inherit linewidth
    """
    Sets the dash pattern of the line. Options are `:solid` (equivalent to `nothing`), `:dot`, `:dash`, `:dashdot` and `:dashdotdot`.
    These can also be given in a tuple with a gap style modifier, either `:normal`, `:dense` or `:loose`.
    For example, `(:dot, :loose)` or `(:dashdot, :dense)`.

    For custom patterns have a look at [`Makie.Linestyle`](@ref).
    """
    linestyle = nothing
    "Sets the type of linecap used, i.e. :butt (flat with no extrusion), :square (flat with 1 linewidth extrusion) or :round."
    linecap = @inherit linecap
    """
    Sets which attributes to cycle when creating multiple plots. The values to
    cycle through are defined by the parent Theme. Multiple cycled attributes can
    be set by passing a vector. Elements can
    - directly refer to a cycled attribute, e.g. `:color`
    - map a cycled attribute to a palette attribute, e.g. `:linecolor => :color`
    - map multiple cycled attributes to a palette attribute, e.g. `[:linecolor, :markercolor] => :color`
    """
    cycle = [:color]
    mixin_generic_plot_attributes()...
    mixin_colormap_attributes()...
    fxaa = false
end

# alternatively, mesh3d? Or having only mesh instead of poly + mesh and figure out 2d/3d via dispatch
"""
Plots a 2D or 3D mesh.

Note that `meshscatter` is much better for plotting a single mesh at multiple positions.

## Arguments

* `mesh` A `GeometryBasics.Mesh` or `GeometryBasics.MetaMesh` object, or an
    `AbstractVector{<:GeometryBasics.Mesh}` for multiple meshes.
* `vertices, indices` Vertex positions and face indices defining the mesh geometry.
* `x, y, z` Coordinates defining a surface (converted to mesh internally).
* `geom` Any `GeometryPrimitive` (e.g. `Sphere`, `Rect3`, `Cylinder`) which will be converted to a mesh.
"""
@recipe Mesh (mesh::Union{AbstractVector{<:GeometryBasics.Mesh}, GeometryBasics.Mesh, GeometryBasics.MetaMesh},) begin
    """
    Sets the color of the mesh. Can be a `Vector{<:Colorant}` for per vertex colors or a single `Colorant`.
    A `Matrix{<:Colorant}` can be used to color the mesh with a texture, which requires the mesh to contain
    texture coordinates. A `<: AbstractPattern` can be used to apply a repeated, pixel sampled pattern to
    the mesh, e.g. for hatching.
    """
    color = @inherit patchcolor
    "sets whether colors should be interpolated"
    interpolate = true
    "Sets the color of the stroke along visible mesh edges."
    strokecolor = @inherit patchstrokecolor
    """
    Sets the width of the stroke along visible mesh edges in pixels. A width of 0 disables stroking.
    The stroke is drawn inwards from each edge as part of the mesh surface itself, replacing the
    face color rather than being layered on top. In WGLMakie, stroking must be enabled when the
    plot is created to take effect.
    """
    strokewidth = 0.0
    """
    Selects which edges are stroked. `:boundary` strokes only edges that belong to exactly one face,
    e.g. the outline of a mesh that has been triangulated from a polygon. `:all` additionally strokes
    edges shared between faces at half width per face, resulting in a wireframe-like appearance.
    Edges introduced by triangulating non-triangular faces are never stroked.
    """
    strokeedges = :boundary
    """
    Sets which attributes to cycle when creating multiple plots. The values to
    cycle through are defined by the parent Theme. Multiple cycled attributes can
    be set by passing a vector. Elements can
    - directly refer to a cycled attribute, e.g. `:color`
    - map a cycled attribute to a palette attribute, e.g. `:linecolor => :color`
    - map multiple cycled attributes to a palette attribute, e.g. `[:linecolor, :markercolor] => :color`
    """
    cycle = [:color => :patchcolor]
    """
    Applies a "material capture" texture to the generated mesh. A matcap encodes
    lighting and color data of a material on a circular texture which is sampled
    based on normal vectors.
    """
    matcap = nothing
    """
    Sets a transform for uv coordinates, which controls how a texture is mapped to a mesh.
    The attribute can be `I`, `scale::VecTypes{2}`, `(translation::VecTypes{2}, scale::VecTypes{2})`,
    any of `:rotr90`, `:rotl90`, `:rot180`, `:swap_xy`/`:transpose`, `:flip_x`, `:flip_y`, `:flip_xy`, or most
    generally a `Makie.Mat{2, 3, Float32}` or `Makie.Mat3f` as returned by `Makie.uv_transform()`.
    They can also be changed by passing a tuple `(op3, op2, op1)`.
    """
    uv_transform = automatic
    mixin_generic_plot_attributes()...
    mixin_shading_attributes()...
    mixin_colormap_attributes()...
end

"""
Plots a marker at each position.
"""
@recipe Scatter (positions,) begin
    "Sets the color of the marker. If no color is set, multiple calls to `scatter!` will cycle through the axis color palette."
    color = @inherit markercolor
    "Sets the scatter marker."
    marker = @inherit marker
    """
    Sets the size of the marker by scaling it relative to its base size which can differ for each marker.
    A `Real` scales x and y dimensions by the same amount.
    A `Vec` or `Tuple` with two elements scales x and y separately.
    An array of either scales each marker separately.
    Humans perceive the area of a marker as its size which grows quadratically with `markersize`,
    so multiplying `markersize` by 2 results in a marker that is 4 times as large, visually.
    """
    markersize = @inherit markersize
    "Sets the color of the outline around a marker."
    strokecolor = @inherit markerstrokecolor
    "Sets the width of the outline around a marker."
    strokewidth = @inherit markerstrokewidth
    "Sets the color of the glow effect around the marker."
    glowcolor = (:black, 0.0)
    "Sets the size of a glow effect around the marker."
    glowwidth = 0.0

    "Sets the rotation of the marker. A `Billboard` rotation is always around the depth axis."
    rotation = Billboard()
    "The offset of the marker from the given position in `markerspace` units. An offset of 0 corresponds to a centered marker."
    marker_offset = Vec3f(0)
    "Controls whether the model matrix (without translation) applies to the marker itself, rather than just the positions. (If this is true, `scale!` and `rotate!` will affect the marker."
    transform_marker = false
    "Sets the font used for character markers. Can be a `String` specifying the (partial) name of a font or the file path of a font file"
    font = @inherit markerfont
    "Optional distancefield used for e.g. font and bezier path rendering. Will get set automatically."
    distancefield = nothing
    """
    Sets the font to be used for character markers
    """
    font = "default"
    "Sets the space in which `markersize` is given. See `Makie.spaces()` for possible inputs"
    markerspace = :pixel
    """
    Sets which attributes to cycle when creating multiple plots. The values to
    cycle through are defined by the parent Theme. Multiple cycled attributes can
    be set by passing a vector. Elements can
    - directly refer to a cycled attribute, e.g. `:color`
    - map a cycled attribute to a palette attribute, e.g. `:linecolor => :color`
    - map multiple cycled attributes to a palette attribute, e.g. `[:linecolor, :markercolor] => :color`
    """
    cycle = [:color]
    "Enables depth-sorting of markers which can improve border artifacts. Currently supported in GLMakie only."
    depthsorting = false
    mixin_generic_plot_attributes()...
    mixin_colormap_attributes()...
    fxaa = false
    "`rotations` has been renamed to `rotation` for consistency in Makie v0.21."
    @deprecate rotations rotation
end

"""
Plots a single mesh at multiple positions. The mesh can be scaled and rotated
through attributes.
"""
@recipe MeshScatter (positions,) begin
    matcap = nothing
    "Sets the color of the marker."
    color = @inherit markercolor
    "Sets the scattered mesh."
    marker = :Sphere
    "Sets the scale of the mesh. This can be given as a `Vector` to apply to each scattered mesh individually."
    markersize = 0.1
    "Sets the rotation of the mesh. A numeric rotation is around the z-axis, a `Vec3f` causes the mesh to rotate such that the the z-axis is now that vector, and a quaternion describes a general rotation. This can be given as a Vector to apply to each scattered mesh individually."
    rotation = 0.0
    """
    Sets which attributes to cycle when creating multiple plots. The values to
    cycle through are defined by the parent Theme. Multiple cycled attributes can
    be set by passing a vector. Elements can
    - directly refer to a cycled attribute, e.g. `:color`
    - map a cycled attribute to a palette attribute, e.g. `:linecolor => :color`
    - map multiple cycled attributes to a palette attribute, e.g. `[:linecolor, :markercolor] => :color`
    """
    cycle = [:color]
    """
    Sets a transform for uv coordinates, which controls how a texture is mapped to the scattered mesh.
    Note that the mesh needs to include uv coordinates for this, which is not the case by default
    for geometry primitives. You can use `GeometryBasics.uv_normal_mesh(prim)` with, for example `prim = Rect2f(0, 0, 1, 1)`.
    The attribute can be `I`, `scale::VecTypes{2}`, `(translation::VecTypes{2}, scale::VecTypes{2})`,
    any of `:rotr90`, `:rotl90`, `:rot180`, `:swap_xy`/`:transpose`, `:flip_x`, `:flip_y`, `:flip_xy`, or most
    generally a `Makie.Mat{2, 3, Float32}` or `Makie.Mat3f` as returned by `Makie.uv_transform()`.
    It can also be set per scattered mesh by passing a `Vector` of any of the above and operations
    can be changed by passing a tuple `(op3, op2, op1)`.
    """
    uv_transform = automatic
    "Controls whether the (complete) model matrix applies to the scattered mesh, rather than just the positions. (If this is false, `scale!`, `rotate!` and `translate!()` will not affect the scattered mesh.)"
    transform_marker = true
    "When using textures as colors, controls whether the texture is sampled with linear interpolation (true) or nearest interpolation (false). (This requires the scattered mesh to include uv coordinates.)"
    interpolate = true
    mixin_generic_plot_attributes()...
    mixin_shading_attributes()...
    mixin_colormap_attributes()...
    "`rotations` has been renamed to `rotation` for consistency in Makie v0.21."
    @deprecate rotations rotation
end

"""
    glyphs(positions)

Renders a flat batch of font glyphs from the texture atlas, one glyph per entry in
`positions`. This is the primitive `Text` lowers its glyphs to. Each glyph is placed at
`project(position) + marker_offset`, with `position` acting in `space` and `marker_offset`
in `markerspace`. `Glyphs` has no notion of strings or lines; that layout lives in `Text`.
"""
@recipe Glyphs (positions,) begin
    "Index of each glyph within its font."
    glyph_indices = UInt64[]
    "Font of each glyph."
    font = NativeFont[]
    "Per-glyph offset from `position`, in `markerspace` units."
    marker_offset = Point3f[]
    "Per-glyph size (fontsize), in `markerspace` units."
    scale = Vec2f[]
    "Color of each glyph."
    color = :black
    "Rotation of each glyph."
    rotation = 0.0
    "Color of the outline around each glyph."
    strokecolor = (:black, 0.0)
    "Width of the outline around each glyph. The GL backends only support one width for all glyphs."
    strokewidth = 0
    "Color of the glow effect around each glyph."
    glowcolor = (:black, 0.0)
    "Size of the glow effect around each glyph."
    glowwidth = 0.0
    "Space in which `scale` and `marker_offset` act. See `Makie.spaces()`."
    markerspace = :pixel
    "Controls whether the model matrix (without translation) applies to the glyphs themselves."
    transform_marker = false
    mixin_generic_plot_attributes()...
    mixin_colormap_attributes()...
    fxaa = false
end

"""
Plots one or multiple texts passed via the `text` keyword.
"""
@recipe Text (positions,) begin
    "Specifies one piece of text or a vector of texts to show, where the number has to match the number of positions given. Makie supports `String` which is used for all normal text and `LaTeXString` which layouts mathematical expressions using `MathTeXEngine.jl`."
    text = ""
    "An optional text handler object that intercepts matching text inputs and lays them out with a custom engine (it just needs `Makie.layout_text` methods for the input types it accepts). `nothing` (default) uses the built-in glyph/rich/LaTeX paths. Unhandled input types fall through to the built-in path, so handled and unhandled strings can be mixed."
    text_handler = @inherit text_handler
    "Sets the color of the text. One can set one color per string by passing a `Vector{<:Colorant}`, or one colorant for all of them. If color is a vector of numbers, the colormap args are used to map the numbers to colors. To color parts of one string differently, use `rich` text."
    color = @inherit textcolor
    "Sets the font. Can be a `Symbol` which will be looked up in the `fonts` dictionary or a `String` specifying the (partial) name of a font or the file path of a font file"
    font = @inherit font
    "Used as a dictionary to look up fonts specified by `Symbol`, for example `:regular`, `:bold` or `:italic`."
    fonts = @inherit fonts
    "Sets the color of the outline around a marker."
    strokecolor = (:black, 0.0)
    "Sets the width of the outline around a marker."
    strokewidth = 0
    "Sets the alignment of the string w.r.t. `position`. Uses `:left, :center, :right, :top, :bottom, :baseline` or fractions."
    align = (:left, :bottom)
    "Rotates text around the given position"
    rotation = 0.0
    "The fontsize in units depending on `markerspace`."
    fontsize = @inherit fontsize
    "Deprecated: Specifies the position of the text. Use the positional argument to `text` instead."
    position = (0.0, 0.0)
    "Sets the alignment of text w.r.t its bounding box. Can be `:left, :center, :right` or a fraction. Will default to the horizontal alignment in `align`."
    justification = automatic
    "The lineheight multiplier."
    lineheight = 1.0
    "Sets the space in which `fontsize` acts. See `Makie.spaces()` for possible inputs."
    markerspace = :pixel
    "Controls whether the model matrix (without translation) applies to the glyph itself, rather than just the positions. (If this is true, `scale!` and `rotate!` will affect the text glyphs.)"
    transform_marker = false
    "Sets the color of the glow effect around the text."
    glowcolor = (:black, 0.0)
    "Sets the size of a glow effect around the text."
    glowwidth = 0.0
    "The offset of the text from the given position in `markerspace` units."
    offset = (0.0, 0.0)
    "Specifies a linewidth limit for text. If a word overflows this limit, a newline is inserted before it. Negative numbers disable word wrapping."
    word_wrap_width = -1
    mixin_generic_plot_attributes()...
    mixin_colormap_attributes()...
    fxaa = false

    textsize = @inherit textsize 16
    "`textsize` has been renamed to `fontsize` in Makie v0.19. Please change all occurrences of `textsize` to `fontsize` or revert back to an earlier version."
    @deprecate textsize fontsize
    """
    The `position` attribute has been deprecated in favor of using arguments. Use `text!(parent, position, text = strings)` rather than `text!(parent, strings, position = position)`.
    """
    @deprecate position
end

"""
Plots a 3D array of data as voxels (small cubes) within the limits defined by
`x`, `y` and `z`.

Note that `voxels` is currently considered experimental and may still see breaking
changes in patch releases.

## Arguments

* `x, y, z, chunk` Defines a 3D volume where `x`, `y`, and `z` specify the limits as
    `ClosedInterval` or `Tuple{Real, Real}`, and `chunk` is a 3D array of voxel data. Each non-air
    voxel is rendered as a small cube.
"""
@recipe Voxels (
    x::EndPoints{Float32},
    y::EndPoints{Float32},
    z::EndPoints{Float32},
    chunk::Array{<:Real, 3},
) begin
    "A function that controls which values in the input data are mapped to invisible (air) voxels."
    is_air = x -> isnothing(x) || ismissing(x) || isnan(x)
    """
    Deprecated - use uv_transform
    """
    uvmap = nothing
    """
    To use texture mapping `uv_transform` needs to be defined and `color` needs to be an image.
    The `uv_transform` can be given as a `Vector` where each index maps to a `UInt8` voxel id (skipping 0),
    or as a `Matrix` where the second index maps to a side following the order `(-x, -y, -z, +x, +y, +z)`.
    Each element acts as a `Mat{2, 3, Float32}` which is applied to `Vec3f(uv, 1)`, where uv's are generated to run from 0..1 for each voxel.
    The result is then used to sample the texture.
    UV transforms have a bunch of shorthands you can use, for example `(Point2f(x, y), Vec2f(xscale, yscale))`.
    They are listed in `?Makie.uv_transform`.
    """
    uv_transform = nothing
    "Controls whether the texture map is sampled with interpolation (i.e. smoothly) or not (i.e. pixelated)."
    interpolate = false
    """
    Controls the render order of voxels. If set to `false` voxels close to the viewer are
    rendered first which should reduce overdraw and yield better performance. If set to
    `true` voxels are rendered back to front enabling correct order for transparent voxels.
    """
    depthsorting = false
    "Sets the gap between adjacent voxels in units of the voxel size. This needs to be larger than 0.01 to take effect."
    gap = 0.0

    mixin_generic_plot_attributes()...
    mixin_shading_attributes()...
    mixin_colormap_attributes()...

    """
    Sets colors per voxel id, skipping `0x00`. This means that a voxel with id 1 will grab
    `plot.colors[1]` and so on up to id 255. This can also be set to a Matrix of colors,
    i.e. an image for texture mapping.
    """
    color = nothing
end


"""
Plots a polygon based on the arguments given.
When vertices and indices are given, it functions similarly to `mesh`.
When points are given, it draws one polygon that connects all the points in order.
When a shape is given (essentially anything decomposable by `GeometryBasics`), it
will plot `decompose(shape)`.

Polygons can also be defined by `coordinates` (the coordinates of the vertices)
and `connectivity` (the edges between the vertices).

## Arguments

* `polygon` A `Polygon`, `MultiPolygon`, `Circle`, `Rect`, `AbstractMesh`, `VecTypes`, or
    `AbstractVector{<:VecTypes}` defining the polygon(s) to draw. Can also be an `AbstractVector`
    of any of these types to draw multiple polygons.
* `xs, ys` Two `AbstractVector{<:Real}` defining the x and y coordinates of polygon vertices.
* `vertices, indices` Vertex and index arrays defining a mesh (same as `Mesh` plot).
"""
@recipe Poly (polygon,) begin
    """
    Sets the color of the poly. Can be a `Vector{<:Colorant}` for per vertex colors or a single `Colorant`.
    A `Matrix{<:Colorant}` can be used to color the mesh with a texture, which requires the mesh to contain texture coordinates.
    Vector or Matrices of numbers can be used as well, which will use the colormap arguments to map the numbers to colors.
    One can also use a `<: AbstractPattern`, to cover the poly with a regular pattern, e.g. for hatching.
    """
    color = @inherit patchcolor
    "Sets the color of the outline around a marker."
    strokecolor = @inherit patchstrokecolor
    "Sets the colormap that is sampled for numeric `color`s."
    strokecolormap = @inherit colormap
    "Sets the width of the outline."
    strokewidth = @inherit patchstrokewidth
    """
    Sets the dash pattern of the line. Options are `:solid` (equivalent to `nothing`), `:dot`, `:dash`, `:dashdot` and `:dashdotdot`.
    These can also be given in a tuple with a gap style modifier, either `:normal`, `:dense` or `:loose`.
    For example, `(:dot, :loose)` or `(:dashdot, :dense)`.

    For custom patterns have a look at [`Makie.Linestyle`](@ref).
    """
    linestyle = nothing
    """
    Sets the type of line cap used for outlines. Options are `:butt` (flat without
    extrusion), `:square` (flat with half a linewidth extrusion) or `:round`.
    """
    linecap = @inherit linecap
    """
    Controls the rendering of outline corners. Options are `:miter` for sharp corners,
    `:bevel` for "cut off" corners, and `:round` for rounded corners. If the corner angle
    is below `miter_limit`, `:miter` is equivalent to `:bevel` to avoid long spikes.
    """
    joinstyle = @inherit joinstyle
    """
    Sets the minimum inner join angle below which miter line joins truncate.
    See also `Makie.miter_distance_to_angle`.
    """
    miter_limit = @inherit miter_limit
    "Controls whether lights affect the polygon."
    shading = false

    """
    Sets which attributes to cycle when creating multiple plots. The values to
    cycle through are defined by the parent Theme. Multiple cycled attributes can
    be set by passing a vector. Elements can
    - directly refer to a cycled attribute, e.g. `:color`
    - map a cycled attribute to a palette attribute, e.g. `:linecolor => :color`
    - map multiple cycled attributes to a palette attribute, e.g. `[:linecolor, :markercolor] => :color`
    """
    cycle = [:color => :patchcolor]
    """
    Depth shift of stroke plot. This is useful to avoid z-fighting between the stroke and the fill.
    """
    stroke_depth_shift = -1.0f-5

    project_point3_to_2d = false
    mixin_generic_plot_attributes()...
    mixin_colormap_attributes()...
end

"""
Draws a wireframe of surface or mesh data.

## Arguments

* `geom` A `GeometryBasics.Mesh` object to render as a wireframe or any GeometryBasics geometry.
* `positions` An `AbstractVector{<:VecTypes}` defining vertices (converted to a mesh).
* `x, y, z` Coordinates defining a surface (converted to mesh internally).
"""
@recipe Wireframe begin
    documented_attributes(LineSegments)...
    depth_shift = -1.0f-5
end
