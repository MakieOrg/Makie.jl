# What is registered on a figure: listeners, compute graph nodes and axis interactions, with the types they get.
const REGISTERED = Any[]
# The work of the build itself: what it calls is not part of the app
unrecorded(f) = Main.WhiskObserver.unobserved(f)
push!(Observables.addhandler_callbacks, (f, observable) -> (push!(REGISTERED, (f, observable)); nothing))

const SIGNATURES = Set{Any}()
register!(f, argument_types...) = (push!(SIGNATURES, Tuple{Core.Typeof(f), argument_types...}); nothing)
value_type(x) = typeof(x)
value_type(x::Observable) = isconcretetype(eltype(x)) || !isassigned_value(x) ? eltype(x) : typeof(x[])
isassigned_value(x::Observable) = isdefined(x, :val)

function collect_listener!(f, observable)
    foreach(T -> register!(f, T), value_types(observable))
    return collect_fed_input!(f, observable)
end
function collect_listener!(f::Union{Observables.OnAny, Observables.MapCallback}, observable)
    foreach(T -> register!(f, T), value_types(observable))
    return foreach(types -> register!(f.f, types...), combinations(map(value_types, Tuple(f.args))))
end

# An attribute can declare several types, such as `Union{Automatic, Float64}`, and gets the others later.
several_types(T) = T isa Union && all(isconcretetype, Base.uniontypes(T)) ? Base.uniontypes(T) : Any[]
value_types(x) = [value_type(x)]
value_types(x::Observable) = (types = several_types(eltype(x)); isempty(types) ? [value_type(x)] : types)
const MOST_COMBINATIONS = 16
function combinations(choices)
    prod(length, choices; init = 1) <= MOST_COMBINATIONS && return vec(collect(Iterators.product(choices...)))
    return [Base.setindex(map(first, choices), T, i) for i in eachindex(choices) for T in choices[i]]
end

# a graph input that follows an observable has the types the observable declares
const FED_INPUTS = IdDict{Any, Vector{Any}}()
collect_fed_input!(::Any, observable) = nothing
function collect_fed_input!(f::Function, observable)
    fieldnames(typeof(f)) == (:attr, :k) && f.attr isa ComputePipeline.ComputeGraph && haskey(f.attr.inputs, f.k) || return
    FED_INPUTS[f.attr.inputs[f.k]] = several_types(eltype(observable))
    return
end
declared_types(::Makie.BlockAttributeConvert{T}) where {T} = several_types(T)
declared_types(::Any) = Any[]
declared_types(input::ComputePipeline.Input, ::ComputePipeline.Computed) = input.f === identity ? get(FED_INPUTS, input, Any[]) : declared_types(input.f)
declared_types(edge::ComputePipeline.ComputeEdge, node::ComputePipeline.Computed) = edge.callback === ComputePipeline.compute_identity ? declared_types(edge.inputs[node.parent_idx]) : Any[]
function declared_types(node::ComputePipeline.Computed)
    types = several_types(eltype(node.value))
    return isempty(types) && isdefined(node, :parent) ? declared_types(node.parent, node) : types
end
node_types(node) = unique(Any[typeof(node.value[]); declared_types(node)])

function collect_setters!(graph)
    for node in values(graph.outputs)
        isdefined(node, :value) || continue
        foreach(T -> register!(setindex!, typeof(node.value), T), declared_types(node))
    end
    for observable in values(graph.observables)
        foreach(T -> register!(setproperty!, typeof(observable), Symbol, T), several_types(eltype(observable)))
    end
    for input in values(graph.inputs), T in declared_types(input, input.output)
        register!(input.f, T)
        register!(setproperty!, typeof(graph), Symbol, T)
    end
    return
end
collect_attributes!(::Any) = nothing
function collect_attributes!(block::Makie.Block)
    hasfield(typeof(block), :attributes) && block.attributes isa ComputePipeline.ComputeGraph || return
    for input in values(block.attributes.inputs)
        foreach(T -> register!(setproperty!, typeof(block), Symbol, T), declared_types(input, input.output))
    end
    return
end

graphs(fig::Figure) = Any[graphs(fig.scene); [block.attributes for block in all_blocks(fig) if hasfield(typeof(block), :attributes) && block.attributes isa ComputePipeline.ComputeGraph]]
graphs(plot::Plot) = Any[plot.attributes; reduce(vcat, map(graphs, plot.plots); init = Any[])]
graphs(scene::Scene) = Any[scene.compute; reduce(vcat, map(graphs, scene.plots); init = Any[]); reduce(vcat, map(graphs, scene.children); init = Any[])]
collect_edge!(::Any) = nothing
typed(edge) = isassigned(edge.typed_edge) ? edge.typed_edge[] : ComputePipeline.TypedEdge_no_call(edge)
collect_edge!(edge::ComputePipeline.ComputeEdge) = edge.resolved_once[] && collect_edge!(edge, typed(edge))
function collect_edge!(edge, typed)
    return collect_edge!(typed, combinations(map(node_types, Tuple(edge.inputs))))
end
# The parts of a graph refer to each other without their exact type, of which there are only these
const GRAPH_PARTS = [ComputePipeline.ComputeEdge{ComputePipeline.ComputeGraph}, ComputePipeline.Input{ComputePipeline.ComputeGraph}, ComputePipeline.Computed]
function register_graph_functions!()
    for f in (ComputePipeline.isdirty, ComputePipeline.locked_resolve!, ComputePipeline.locked_mark_dirty!, ComputePipeline.update_observables!), T in GRAPH_PARTS
        hasmethod(f, Tuple{T}) && register!(f, T)
        hasmethod(f, Tuple{T, Vector{Observable}}) && register!(f, T, Vector{Observable})
    end
    return foreach(T -> register!(ComputePipeline.mark_input_dirty!, T, first(GRAPH_PARTS)), GRAPH_PARTS[1:2])
end
function collect_edge!(edge::ComputePipeline.TypedEdge{<:NamedTuple{names}}, input_types::Vector) where {names}
    values(tuple) = map(ref -> typeof(ref[]), tuple)
    outputs = Tuple(node.name for node in edge.output_nodes)
    register!(ComputePipeline.locked_resolve!, typeof(edge))
    foreach(T -> register!(ComputePipeline.is_same, T, T), values(Tuple(edge.outputs)))
    for types in input_types
        register!(
            edge.callback, NamedTuple{names, Tuple{types...}}, NamedTuple{names, NTuple{length(names), Bool}},
            NamedTuple{outputs, Tuple{values(Tuple(edge.outputs))...}}
        )
    end
    return
end

collect_block!(::Any) = nothing
function collect_block!(axis::Union{Axis, Axis3})
    for (_, interaction) in values(Makie.interactions(axis)), event in (Makie.MouseEvent, Makie.KeysEvent, Makie.ScrollEvent)
        register!(Makie.process_interaction, typeof(interaction), event, typeof(axis))
    end
    return
end

collect_listeners!() = foreach(entry -> collect_listener!(entry...), REGISTERED)
function collect_figure!(fig)
    collect_listeners!()
    foreach(collect_block!, fig.content)
    foreach(collect_setters!, graphs(fig))
    foreach(collect_attributes!, all_blocks(fig))
    for graph in graphs(fig), node in collect(values(graph.outputs))
        isdefined(node, :parent) && collect_edge!(node.parent)
    end
    return
end

function print_signatures()        # in the form of Julia's own trace, which Whisk reads
    stream = unsafe_load(cglobal(:jl_uv_stderr, Ptr{Cvoid}))
    for signature in SIGNATURES
        print(stderr, "\nprecompile("); flush(stderr)
        ccall(:jl_static_show, Csize_t, (Ptr{Cvoid}, Any), stream, signature); println(stderr, ")")
    end
    return
end

# The script's own callbacks are compiled, not called: they may need data or a state that only the running app has.
function detach_script!(fig)
    for (f, observable) in REGISTERED
        is_from_script(f) && off(observable, f)
    end
    for block in fig.content
        block isa Union{Axis, Axis3} || continue
        filter!(entry -> !is_from_script(last(last(entry))), Makie.interactions(block))
    end
    return
end

# Library code that fails here is code this figure cannot reach in this state. The page would report it.
const FAILURES = Dict{String, Int}()
function attempt(f, @nospecialize(what))
    try
        f()
    catch error
        name = string(what, ": ", first(split(sprint(showerror, innermost(error)), '\n')))
        FAILURES[name] = get(FAILURES, name, 0) + 1
    end
    return
end

"Set every input of the compute graphs to its current value: what happens when a script or a block changes an attribute."
function set_inputs!(fig)
    for graph in graphs(fig), (name, input) in collect(graph.inputs)
        attempt(() -> ComputePipeline._setindex!(input, input.value, true), "setting $name")
    end
    return
end

"Run every node of the compute graphs: those nobody asked for yet, then all once more as if their inputs had changed."
function update_nodes!(fig)
    for graph in graphs(fig), node in collect(values(graph.outputs))
        attempt(() -> node[], node.name)
    end
    for update in unrecorded(() -> (collect_figure!(fig); planned_updates(fig)))
        update_node!(update)
    end
    return
end
struct Update
    edge::ComputePipeline.TypedEdge
    changed::Vector{Vector{Bool}}
    what::String
end
function planned_updates(fig)
    edges = Any[node.parent for graph in graphs(fig) for node in values(graph.outputs) if isdefined(node, :parent)]
    resolved = filter(edge -> edge isa ComputePipeline.ComputeEdge && edge.resolved_once[] && !is_from_script(edge.callback), edges)
    return Update[planned_update(edge) for edge in resolved]
end
function planned_update(edge)
    names, outputs = Symbol[node.name for node in edge.inputs], Symbol[node.name for node in edge.outputs]
    changed = :wgl_renderobject in outputs ? each_changed(names) : [fill(true, length(names))]
    return Update(typed(edge), changed, join(outputs, ", "))
end
function update_node!(update::Update)
    edge = update.edge
    for changed in update.changed
        copyto!(edge.inputs_dirty, changed)
        attempt(() -> Base.invokelatest(ComputePipeline.locked_resolve!, edge), update.what)
        for node in edge.output_nodes
            node.dirty = false
        end
    end
    fill!(edge.inputs_dirty, false)
    return
end
# what draws a plot sends exactly the changed inputs to the page
const NEVER_SENT = (:atlas, :color_mapping_type)
each_changed(names) = Vector{Bool}[collect(1:length(names)) .== i for i in eachindex(names) if !(names[i] in NEVER_SENT)]

# Layouts and plots described with SpecApi: more of them, exchanged, a part removed, all removed, and back again
without_keywords(spec) = spec
without_keywords(spec::Makie.BlockSpec) = Makie.BlockSpec(spec.type)
versions(::Any) = ()
versions(plots::Vector{Makie.PlotSpec}) = ([plots; plots], reverse(plots), plots[1:(end ÷ 2)], Makie.PlotSpec[], plots)
function versions(layout::Makie.GridLayoutSpec)
    positions, specs, height = first.(layout.content), last.(layout.content), layout.size[1]
    below = [(rows .+ height, columns, side) for (rows, columns, side) in positions]
    larger = [layout.content; Pair.(below, without_keywords.(specs))]
    return map(Makie.GridLayoutSpec, (larger, Pair.(positions, reverse(specs)), layout.content[1:(end ÷ 2)], empty(layout.content), layout.content))
end
"The observables a library listens to, not the ones only the script or the page's drawing uses."
library_observables() = unique(objectid, Any[observable for (f, observable) in REGISTERED if !is_from_script(f) && !is_inside(parentmodule(typeof(f)), Backend) && isassigned_value(observable)])
function vary_specs!(show)
    for observable in unrecorded(library_observables), version in versions(observable[])
        attempt(() -> (observable[] = version; show()), "changing a described layout")
    end
    return
end

"Send every observable a library listens to its current value: what the library does when a script changes it."
function notify_observables!()
    return foreach(observable -> attempt(() -> notify(observable), typeof(observable)), unrecorded(library_observables))
end
