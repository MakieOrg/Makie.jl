"""
    LayerAlpha(value)

Can be used as the `alpha` of a plot to fade the finished plot as a whole, instead
of each of its elements. With `alpha = 0.5`, overlapping markers of a `scatter` or
the line and markers of a `scatterlines` show through each other. With
`alpha = LayerAlpha(0.5)` they are drawn as usual, and the result is blended once
with what is behind the plot.

```julia
scatterlines(1:10, alpha = LayerAlpha(0.5), markersize = 30)
```

The plots of a layer are drawn directly after one another, so other plots can not
be sorted in between them. Layers ignore `transparency = true`.
"""
struct LayerAlpha
    value::Float32
    function LayerAlpha(value::Real)
        0 <= value <= 1 || throw(ArgumentError("LayerAlpha must be between 0 and 1, but is $value."))
        return new(value)
    end
end

# The layer applies to the finished plot, so its elements and child plots are opaque
convert_attribute(::LayerAlpha, ::key"alpha") = 1.0

convert_spec_attribute(value, key, plot_key) = convert_attribute(value, key, plot_key)
convert_spec_attribute(value::LayerAlpha, ::key"alpha", plot_key) = value

struct AlphaLayer
    id::UInt64
    alpha::Float32
end

const NO_ALPHA_LAYERS = AlphaLayer[]

raw_value(node::Computed) = raw_value(node.parent)
raw_value(input::ComputePipeline.Input) = input.value
raw_value(edge::ComputePipeline.ComputeEdge) = length(edge.inputs) == 1 ? only(edge.inputs)[] : nothing

user_alpha(plot::Plot) = haskey(plot.attributes, :alpha) ? raw_value(plot.attributes[:alpha]) : nothing

with_layer(outer, plot_id, layer::LayerAlpha) = [outer; AlphaLayer(plot_id, layer.value)]
with_layer(outer, plot_id, _) = outer

own_alpha_layers(plot::Plot) = with_layer(NO_ALPHA_LAYERS, objectid(plot), user_alpha(plot))

has_own_alpha_layer(plot::Plot) = user_alpha(plot) isa LayerAlpha

has_alpha_layers(::SceneLike) = false
has_alpha_layers(plot::Plot) = has_own_alpha_layer(plot) || has_alpha_layers(parent(plot))::Bool

alpha_layers(::SceneLike) = NO_ALPHA_LAYERS
alpha_layers(plot::Plot) = with_layer(alpha_layers(parent(plot)), objectid(plot), user_alpha(plot))

is_inherited_alpha(node::Computed, parent::Plot) = node === get(parent.attributes, :alpha, nothing)
is_inherited_alpha(::Computed, parent) = false

function layer_source!(input::ComputePipeline.Input, plot)
    # The converted alpha is the same for every `LayerAlpha`
    ComputePipeline.enable_forced_updates!(input)
    return input.output
end
function layer_source!(edge::ComputePipeline.ComputeEdge, plot)
    length(edge.inputs) == 1 || return nothing
    node = only(edge.inputs)
    return is_inherited_alpha(node, parent(plot)) ? nothing : node
end

alpha_layers_node!(::SceneLike) = nothing
function alpha_layers_node!(plot::Plot)
    attr = plot.attributes
    haskey(attr, :alpha_layers) && return attr[:alpha_layers]
    outer = alpha_layers_node!(parent(plot))
    haskey(attr, :alpha) || return outer
    source = layer_source!(attr[:alpha].parent, plot)
    isnothing(source) && return outer

    alpha_edge = attr[:alpha].parent
    plot_id = objectid(plot)
    inputs = isnothing(outer) ? [source] : [source, outer]
    register_computation!(attr, inputs, [:alpha_layers]) do args, changed, last
        outer_layers = length(args) == 2 ? args[2] : NO_ALPHA_LAYERS
        return (with_layer(outer_layers, plot_id, raw_value(alpha_edge)),)
    end
    return attr[:alpha_layers]
end

function add_computation!(plot::Plot, ::Val{:alpha_layers})
    node = alpha_layers_node!(plot)
    haskey(plot.attributes, :alpha_layers) && return
    if isnothing(node)
        add_constant!(plot.attributes, :alpha_layers, NO_ALPHA_LAYERS)
    else
        add_input!(plot.attributes, :alpha_layers, node)
    end
    return
end

"""
    total_alpha!(plot)

Returns a compute node with the `alpha` of a plot, including all layers it is part of.
"""
function total_alpha!(plot::Plot)
    attr = plot.attributes
    haskey(attr, :total_alpha) && return attr[:total_alpha]
    haskey(attr, :alpha_layers) || add_computation!(plot, Val(:alpha_layers))
    layers_alpha(layers) = prod(layer -> layer.alpha, layers; init = 1.0f0)
    if haskey(attr, :alpha)
        map!((alpha, layers) -> Float32(alpha * layers_alpha(layers)), attr, [:alpha, :alpha_layers], :total_alpha)
    else
        map!(layers_alpha, attr, :alpha_layers, :total_alpha)
    end
    return attr[:total_alpha]
end

"""
    draw_in_layers(draw_faded, draw, items, layers_of)

Calls `draw(item)` for each of the sorted `items`, keeping items of the same layer
together. A layer takes the place of its last item. `draw_faded(f, alpha)` has to
call `f()` and fade everything drawn by it.
"""
function draw_in_layers(draw_faded, draw, items, layers_of, depth = 1)
    layer_at(item) = (layers = layers_of(item); length(layers) < depth ? nothing : layers[depth])
    layers = map(layer_at, items)
    last_index = Dict(layer.id => i for (i, layer) in enumerate(layers) if !isnothing(layer))
    for (i, (item, layer)) in enumerate(zip(items, layers))
        if isnothing(layer)
            draw(item)
        elseif last_index[layer.id] == i
            members = [item for (item, other) in zip(items, layers) if !isnothing(other) && other.id == layer.id]
            draw_faded(layer.alpha) do
                draw_in_layers(draw_faded, draw, members, layers_of, depth + 1)
            end
        end
    end
    return
end
