const atomic_functions = (
    glyphs, meshscatter, scatter, mesh, linesegments,
    lines, surface, volume, heatmap, image, voxels,
)
const Atomic{Arg} = Union{map(x -> Plot{x, Arg}, atomic_functions)...}


"""
    expand_dimensions(plottrait, plotargs...)

Expands the dims for e.g. `scatter(1:4)` becoming `scatter(1:4, 1:4)` for 2D plots.
We're separating this state from convert_arguments, to better apply `dim_converts` before convert_arguments.
"""
expand_dimensions(trait, args...) = nothing

expand_dimensions(::PointBased, y::VecTypes) = nothing # VecTypes are n dimensional points
expand_dimensions(::PointBased, y::RealVector) = (keys(y), y)
expand_dimensions(::PointBased, y::OffsetVector{<:Real}) =
    (collect(OffsetArrays.no_offset_view(keys(y))), collect(OffsetArrays.no_offset_view(y)))

function expand_dimensions(::Union{ImageLike, GridBased}, data::AbstractMatrix)
    # Float32, because all ploteable sizes should fit into float32
    x, y = map(x -> (0.0f0, Float32(x)), size(data))
    return (x, y, data)
end

function expand_dimensions(::Union{CellGrid, VertexGrid}, data::AbstractMatrix)
    x, y = map(x -> (1.0f0, Float32(x)), size(data))
    return (x, y, data)
end

function expand_dimensions(::VolumeLike, data::Array{<:Any, 3})
    x, y, z = map(x -> EndPoints(0.0f0, Float32(x)), size(data))
    return (x, y, z, data)
end

# Mainly for Voxels, which breaks conversion_trait(Voxels)::ConversionTrait
got_converted(P, PTrait, result) = nothing
function got_converted(P::Type, PTrait::ConversionTrait, result)
    SpecLike = Union{PlotSpec, BlockSpec, GridLayoutSpec, AbstractVector{PlotSpec}}
    if result isa Tuple && length(result) == 1
        if result[1] isa SpecLike
            return SpecApi
        end
    end
    if result isa SpecLike
        return SpecApi
    end
    types = types_for_plot_arguments(P, PTrait)
    if !isnothing(types)
        return result isa types
    end
    return nothing
end


"""
    used_attributes([::Type{<:Plot},] args...) = ()

This function defines an optional set of attributes passed to `convert_arguments`
as keyword arguments.

```julia
struct MyType end
used_attributes(::Type{<:MyPlot}, ::MyType) = (:attribute,)
convert_arguments(::Type{<:MyPlot}, x::MyType; attribute = 1) = ...
```

The attributes defined here should also be defined in `@recipe`. If they are not
they will only be passed to `convert_arguments` if they are explicitly given as
keyword arguments to the respective plot. They can also be excluded by being set
to `nothing`.

Attributes marked by `used_attributes` will be added to `plot.attributes` and
will be available for use in e.g. `plot!(::MyPlot)` methods.

**Warning**: `used_attributes` currently doesn't interact correctly with attribute
passthrough, i.e. `plot!(parent, parent.attributes, ...)`. For example, with
`used_attributes(::Type{<:MyPlot}, ::MyType) = (:attribute,)` defined, `:attribute`
will not be read from `parent.attributes`. It will be read from keyword arguments
or `@recipe` defaults instead. This can be fixed by explicitly passing
`attribute = parent.attribute`.

**Warning**: Using `plottype(::Type{<:MyPlot}, args...)` will cause attributes to
inherit from a different plot type. I.e. `used_attributes` will not use the
defaults defined in `@recipe MyPlot`.
```
"""
used_attributes(::Type{<:Plot}, args...) = used_attributes(args...)
used_attributes(args...) = ()

## generic definitions
# Chose the more specific plot type from arguments or input type
# Note the plottype(Scatter, Plot{plot}) will return Scatter
# And plottype(args...) falls back to Plot{plot}
"""
    plottype(::Type{<:Plot}, converted_args...)

Defines a plot type based on the currently given plot type and its converted
arguments.

**Warning**: The produced plot will base its argument conversions entirely on the
given plot. The given plot must use the same converted argument names (defined
in `@recipe`) as the chosen plot, and it must produce types usable by the chosen
plot.

**Warning**: If the given plot uses `used_attributes` that the chosen plot does not
use, no theme inheritance (`attr = @inherit ...`) and theme overrides
(`theme[:GivenPlot][:used_attr] = ...`) will apply.

Note: This method should not be used to define specializations for `plot(MyArgs())`
calls. Use `plottype(args...)` for this. It will run earlier, with raw arguments,
dodging the potential problems mentioned above.

## Example

For example `plottype(::Type{<:MyPlot}, ::Vector{<:Real}) = Hist` will cause
the construction of `myplot(rand(10))` to switch its plot type to `Hist` after
registering argument conversions based on `MyPlot`. None of the argument
conversions specific to `Hist` will apply here. Attributes will be registered
entirely based on the `Hist` plot. The returned plot type will be a `Hist`.

Note that you can achieve the practically same thing more safely by treating
`MyPlot` as a normal recipe, i.e. implementing
`Makie.plot!(p::MyPlot) = hist!(p, p.attributes, p.converted_1)`.
"""
plottype(P::Type{<:Plot{T}}, argvalues...) where {T} = plottype(P, plottype(argvalues...))
plottype(P::Type{<:Plot{T}}) where {T} = P
plottype(P1::Type{<:Plot{T1}}, ::Type{<:Plot{T2}}) where {T1, T2} = P1
plottype(::Type{Plot{plot}}, ::Type{Plot{plot}}) = Plot{plot}

"""
    plottype(P1::Type{<: Plot{T1}}, P2::Type{<: Plot{T2}})

Chooses the more concrete plot type
```julia
function convert_arguments(P::PlotFunc, args...)
    ptype = plottype(P, Lines)
    ...
end
```
"""
plottype(::Type{Plot{plot}}, P::Type{<:Plot{T}}) where {T} = P
plottype(P::Type{<:Plot{T}}, ::Type{Plot{plot}}) where {T} = P


## specialized definitions for types
plottype(::AbstractVector, ::AbstractVector, ::AbstractVector) = Scatter
plottype(::AbstractVector, ::AbstractVector) = Scatter
plottype(::AbstractVector) = Scatter
plottype(::AbstractMatrix{<:Real}) = Heatmap
plottype(::Array{<:AbstractFloat, 3}) = Volume
plottype(::AbstractString) = Text

plottype(::LineString) = Lines
plottype(::AbstractVector{<:LineString}) = Lines
plottype(::MultiLineString) = Lines

plottype(::Polygon) = Poly
plottype(::GeometryBasics.AbstractPolygon) = Poly
plottype(::AbstractVector{<:GeometryBasics.AbstractPolygon}) = Poly
plottype(::MultiPolygon) = Lines
plottype(::AbstractVector{<:MultiPoint}) = Scatter
plottype(::MultiPoint) = Scatter


clip_planes_obs(parent::AbstractPlot) = attributes(parent).clip_planes
clip_planes_obs(parent::Scene) = convert(Observable{Vector{Plane3f}}, parent.theme[:clip_planes])

# all the plotting functions that get a plot type
const PlotFunc = Type{<:AbstractPlot}

function plot!(::Plot{F, Args}) where {F, Args}
    return if !(F in atomic_functions)
        error("No recipe for $(F) with args: $(Args)")
    end
end


Base.@nospecializeinfer function handle_transformation!(plot::Plot, parent::SceneLike)
    @nospecialize
    t_user = to_value(pop!(plot.kw, :transformation, :automatic))

    # Handle passing transform!() inputs through transformation
    if t_user isa Tuple{Symbol, <:Real} || t_user isa Union{Attributes, AbstractDict, NamedTuple}
        transform_op = t_user
        t_user = :automatic
    elseif t_user isa Tuple # Allow (t_user, transform_op)
        t_user, transform_op = t_user
    else
        transform_op = nothing
    end

    # Use given transformation
    if t_user isa Transformation
        plot.transformation = t_user
    else
        plot.transformation = Transformation()

        # Derive transformation based on space compatibility / use parent transform
        if t_user in (:automatic, :inherit)

            if is_space_compatible(plot, parent) || (t_user === :inherit)
                obsfunc = connect!(transformation(parent), transformation(plot))
                append!(plot.deregister_callbacks, obsfunc)
            end

            # Connect only transform_func
        elseif t_user === :inherit_transform_func
            obsfunc = connect!(transformation(parent), transformation(plot), connect_model = false)
            append!(plot.deregister_callbacks, obsfunc)

            # Connect only model
        elseif t_user === :inherit_model
            obsfunc = connect!(transformation(parent), transformation(plot), connect_func = false)
            append!(plot.deregister_callbacks, obsfunc)

            # Keep child transform disconnected
        elseif t_user === :nothing

        else
            @error("$t_user is not a valid input for `transformation`. Defaulting to `:automatic`.")
            if is_space_compatible(plot, parent)
                obsfunc = connect!(transformation(parent), transformation(plot))
                append!(plot.deregister_callbacks, obsfunc)
            end
        end
    end

    if !isnothing(transform_op)
        transform!(plot.transformation, transform_op)
    end


    # TODO: Consider removing Transformation() and handling this in compute graph
    # connect updates
    # TODO: These should not be added as inputs. But how do we update them otherwise?
    # A `model` matrix keyword drives the input directly and permanently: the
    # transformation then only supplies `transform_func` and the z value CairoMakie
    # sorts by, so such a plot is placed and re-placed through plain `model` updates,
    # which is how `text` places its spec children. Non-matrix values (`automatic`
    # forwarded by recipes) mean the transformation drives the model as usual.
    user_model = to_value(pop!(plot.kw, :model, nothing))
    if haskey(plot, :model) && haskey(plot.attributes.inputs, :model)
        if user_model isa AbstractMatrix
            update!(plot, model = Mat4d(user_model))
        else
            on(model -> update!(plot, model = model), plot, transformationmatrix(plot), update = true)
        end
    else
        add_input!(plot.attributes, :model, transformationmatrix(plot))
    end

    if haskey(plot, :transform_func)
        on(tf -> update!(plot; transform_func = tf), plot, transform_func_obs(plot); update = true)
    else
        add_input!(plot.attributes, :transform_func, transform_func_obs(plot))
    end

    return
end

function notify_onplot(scene::Scene, plot::Plot)
    push!(scene.onplot[], plot)
    notify(scene.onplot)
    return
end
notify_onplot(::Plot, ::Plot) = nothing
notify_onplot(scene, plot::Plot) = @error("Did not notify scene of plot when adding $plot to $scene")

function plot!(scene::SceneLike, plot::Plot)
    connect_plot!(scene, plot)
    push!(scene, plot)
    notify_onplot(scene, plot)
    return plot
end
