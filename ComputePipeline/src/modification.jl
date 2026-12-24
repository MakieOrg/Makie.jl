function Base.empty!(attr::ComputeGraph)
    # empty!(attr.inputs)
    # empty!(attr.outputs)
    for (name, obs) in attr.observables
        Observables.clear(obs)
    end
    empty!(attr.observables)
    for of in attr.observerfunctions
        Observables.off(of)
    end
    empty!(attr.observerfunctions)
    return
end

"""
    delete!(graph::ComputeGraph, key::Symbol[; force = false, recursive = false])

Deletes a node from the given graph based on its name.

If `recursive = true` all child nodes of the selected node are deleted. If
`force = true` all siblings (outputs from the same parent edge) are deleted.
If either exists without the respective option being true an error will be thrown.
"""
function Base.delete!(attr::ComputeGraph, key::Symbol; force::Bool = false, recursive::Bool = false)
    haskey(attr.outputs, key) || throw(KeyError(key))
    @lock GLOBAL_LOCK begin
        _delete!(attr, attr.outputs[key], force, recursive)
    end
    return attr
end

function _delete!(attr::ComputeGraph, node::Computed, force::Bool, recursive::Bool)
    @assert hasparent(node)
    _delete!(attr, node.parent, force, recursive)
    return attr
end

function validate_deletion(edge::ComputeEdge, force::Bool, recursive::Bool)
    force && recursive && return
    if !(length(edge.outputs) == 1 || force)
        error("Cannot delete node because it or one of its dependents has siblings. Set `force = true` to also delete siblings.")
    end
    if !(recursive || isempty(edge.dependents))
        error("Cannot delete node because it has children. Set `recursive = true` to also delete its children.")
    end
    return foreach(e -> validate_deletion(e, force, recursive), edge.dependents)
end

function validate_deletion(edge::Input, force::Bool, recursive::Bool)
    force && recursive && return
    if !(recursive || isempty(edge.dependents))
        error("Cannot delete node because it has children. Set `recursive = true` to also delete its children.")
    end
    return foreach(e -> validate_deletion(e, force, recursive), edge.dependents)
end

function _delete!(attr::ComputeGraph, edge::AbstractEdge, force::Bool, recursive::Bool)
    validate_deletion(edge, force, recursive)
    return unsafe_delete!(attr, edge)
end

function unsafe_delete!(attr::ComputeGraph, edge::ComputeEdge)
    # all dependents become invalid as their parent computation no longer runs
    for dependent in edge.dependents
        unsafe_delete!(attr, dependent)
    end

    # deregister this edge as a dependency of its parents
    for computed in edge.inputs
        @assert hasparent(computed)
        parent_edge = computed.parent
        filter!(e -> e !== edge, parent_edge.dependents)
    end

    # Delete output nodes of this edge
    for computed in edge.outputs
        k = computed.name
        @assert haskey(attr.outputs, k) && attr.outputs[k] === computed
        delete!(attr.outputs, k)
    end

    return attr
end

function unsafe_delete!(attr::ComputeGraph, edge::Input)
    # all dependents become invalid as their parent computation no longer runs
    for dependent in edge.dependents
        unsafe_delete!(attr, dependent)
    end

    # Delete output node of this edge
    k = edge.name
    @assert haskey(attr.outputs, k) && attr.outputs[k] === edge.output
    delete!(attr.outputs, k)

    # Delete Input
    @assert haskey(attr.inputs, k) && attr.inputs[k] === edge
    delete!(attr.inputs, k)

    return attr
end


"""
    disconnect!(graph)

Removes every connection from this graph to another graph.

After calling this function, parts or all of the given `graph` may no longer be
resolvable. Any graph that depends on the given `graph` may also be partially
or fully unresolvable due to missing connections.

Note that this "deletes" any edge that involves this `graph` and another graph.
Edges that output to multiple other graphs will therefore be deleted for all
other graphs as well. Same for edges that input from this and other graphs.
"""
function disconnect!(attr::ComputeGraph)
    # Disconnecting children requires the graph to still be resolvable
    for comp in values(attr.outputs)
        hasparent(comp) && _disconnect_cross_graph_children!(attr, comp.parent)
    end
    # This makes the graph (attr) not resolvable
    for comp in values(attr.outputs)
        hasparent(comp) && _disconnect_cross_graph_parent!(attr, comp.parent)
    end
    return
end

"""
    add_detached_node!(graph, name, node)

Adds a node to `graph` that keeps the current value of `node` without depending
on it. If `node` can't be resolved, the new node throws the same error when it
is resolved. Anything depending on it thus stays in the state it was in.

Unlike `add_constant!` this does not update the Observables of `graph`, which
may depend on nodes that can't be resolved.
"""
function add_detached_node!(graph::ComputeGraph, name::Symbol, node::Computed)
    edge = ComputeEdge(MapFunctionWrapper(detached_callback(node), true), graph, Computed[])
    detached = Computed(name, edge, 1)
    push!(edge.outputs, detached)
    graph.outputs[name] = detached
    return detached
end

function detached_callback(node::Computed)
    value = try
        node[]
    catch e
        e isa ResolveException || rethrow()
        # Don't capture `e` because `e.start` keeps the graph of `node` alive
        cause = e.error
        return () -> throw(cause)
    end
    return () -> value
end

_disconnect_cross_graph_children!(attr::ComputeGraph, edge::Input) = nothing
function _disconnect_cross_graph_children!(attr::ComputeGraph, edge::ComputeEdge)
    # Remove this -> other graph connections:
    # Remove all edges depending on this that are not part of this graph.
    # Note: Careful with deleting what you're iterating through
    # for i in length(edge.dependents):-1:1
    for dep in reverse(edge.dependents)
        if dep.graph !== attr
            if length(dep.inputs) > 1
                if all(n -> n.parent.graph === attr, dep.inputs)
                    # multiple inputs from our graph, full edge needs to be
                    # removed to disconnect
                    delete!(dep)
                else
                    # Multiple inputs from multiple graphs. Only remove inputs
                    # that we own. To keep the dep edge working, add constant
                    # nodes for the nodes we ware removing.
                    new_inputs = map(dep.inputs) do node
                        if node in edge.outputs
                            # map!(dep.graph, [attr.a, other.a], ...) could cause
                            # name collisions if we're not careful here
                            name = Symbol(node.name, string(objectid(attr)))
                            get(dep.graph.outputs, name) do
                                add_detached_node!(dep.graph, name, node)
                            end
                        else
                            node
                        end
                    end
                    # The new inputs hold the same values, so there is nothing to
                    # notify. Notifying would resolve nodes that may be broken.
                    modify_edge!(dep, inputs = new_inputs, notify_observables = false)
                end
            else
                # Just one input, must be from our graph.
                delete!(dep)
            end
        end
    end

    return
end

_disconnect_cross_graph_parent!(attr::ComputeGraph, edge::Input) = nothing
function _disconnect_cross_graph_parent!(attr::ComputeGraph, edge::ComputeEdge)
    # Remove other -> this graph connections:
    # Delete this edge if it has inputs in/from another graph
    # Note: edge outputs are expected to be in the same graph as their parent edge.
    for input in edge.inputs
        # haskey for performance, in for safety
        if !haskey(attr.outputs, input.name) || !in(input, values(attr.outputs))
            delete!(edge)
        end
    end

    return
end

@deprecate unsafe_disconnect_from_parents!(graph) disconnect!(graph) false

is_initialized(node::Computed) = isdefined(node, :value) && isassigned(node.value)

"""
    unsafe_init!(node::Computed, value[, force = false])

Initializes a node to the given value. If this causes all outputs of the parent
compute edge to be initialized, the edge will be initialized without calling its
callback. If `force = true` then an existing node value will be overwritten.

This function makes no checks to confirm that the given value matches the type
returned by the parent edge callback.
"""
function unsafe_init!(node::Computed, value, force = false)
    if is_initialized(node)
        if force
            ref = value isa RefValue ? value : Ref{eltype(node.value)}(value)
            overwrite_node_ref!(node, ref)
        else
            error("Node already initialized.")
        end
    elseif is_node_value_valid(value)
        if isdefined(node, :value)
            # Defined, but no value. Probably caused by set_type!()
            node.value[] = deref(value)
        else
            node.value = value isa RefValue ? value : RefValue(value)
        end
    else
        error("Initializing a node to $(typeof(value)) is not allowed.")
    end

    return unsafe_init!(node.parent)
end

function overwrite_node_ref!(node, ref)
    node.value = ref
    # For ComputeEdge we need to make sure that the captures Ref's
    # are updated to the new ref
    edge = node.parent
    if edge isa ComputeEdge
        # TODO: Could maybe speed this up by just swapping out the
        # output node that got reassigned above...
        if isassigned(edge.typed_edge)
            edge.typed_edge[] = TypedEdge_no_call(edge)
        end
        _update_refs_in_dependents!(edge)
    end
    return
end

function unsafe_init!(edge::ComputeEdge)
    # We can only mark the edge as initialized if all the outputs have been
    # initialized
    if !all(is_initialized, edge.outputs)
        return false
    end

    @lock GLOBAL_LOCK begin
        foreach(locked_resolve!, edge.inputs)
        edge.typed_edge[] = TypedEdge_no_call(edge)
        edge.got_resolved[] = true
        fill!(edge.inputs_dirty, false)
        for dep in edge.dependents
            mark_input_dirty!(edge, dep)
        end
        foreach(comp -> comp.dirty = false, edge.outputs)
    end
    return true
end

function unsafe_init!(input::Input)
    input.dirty = false
    input.output.dirty = true
    for edge in input.dependents
        mark_input_dirty!(input, edge)
    end
    input.output.dirty = false
    return true
end

function TypedEdge_no_call(edge::ComputeEdge)
    inputs = let
        N = length(edge.inputs)
        names = ntuple(i -> edge.inputs[i].name, N)
        values = ntuple(i -> edge.inputs[i].value, N)
        NamedTuple{names}(values)
    end

    outputs = let
        N = length(edge.outputs)
        names = ntuple(i -> edge.outputs[i].name, N)
        values = ntuple(i -> edge.outputs[i].value, N)
        NamedTuple{names}(values)
    end

    return TypedEdge(edge.callback, inputs, edge.inputs_dirty, outputs, edge.outputs)
end

"""
    set_type!(node::Computed, type[, force = false])

Initialize a compute graph `node` to the given `type`. If `force = true` an
existing type will be replaced.

```
map!(x -> rand([1, 1.0, "1"]), graph, :input, :output)
set_type!(graph.output, Union{Int, Float64, String})
```
"""
function set_type!(node::Computed, T::Type, force = false)
    # Should be the same as is_initialized(node) in practice, but it's a little
    # safer to only work with not-yet-defined node.value's because otherwise
    # there is a ref that could be used somewhere already.
    if isdefined(node, :value)
        if eltype(node.value) !== T
            if force
                ref = isassigned(node.value) ? Ref{T}(node.value[]) : Ref{T}()
                overwrite_node_ref!(node, ref)
            else
                error("Node :$(node.name) already initialized to `$(node.value)`.")
            end
        end
    else
        node.value = Ref{T}()
    end
    return
end

"""
    set_type!(view::ComputeGraphView, type[, force = false])

Initialize every uninitialized node in the view to the given `type`.
"""
function set_type!(view::ComputeGraphView, T::Type, force = false)
    for (k, element) in view
        set_type!(element, T, force)
    end
    return
end

maybe_set_type!(view::ComputeGraphView, T) = maybe_set_type!(view, T)
function maybe_set_type!(node::Computed, T)
    if !isdefined(node, :value)
        set_type!(node, T)
    end
    return
end

function is_part_of_loop(node::Computed, visited = Dict{UInt64, Vector{Bool}}())
    return is_part_of_loop(node.parent, node, visited)
end

is_part_of_loop(::Input, node, visited = Dict{UInt64, Vector{Bool}}()) = false

function is_part_of_loop(edge::ComputeEdge, output, visited = Dict{UInt64, Vector{Bool}}())
    idx = findfirst(x -> x === output, edge.outputs)::Int

    if haskey(visited, objectid(edge))
        # we only go through the inputs on our first visit. Otherwise diamond
        # patterns (a -> (b, c) -> d) detect as loops.
        outputs_visited = visited[objectid(edge)]
        outputs_visited[idx] && return true
        outputs_visited[idx] = true
    else
        outputs_visited = fill(false, length(edge.outputs))
        outputs_visited[idx] = true
        push!(visited, objectid(edge) => outputs_visited)
        for input in edge.inputs
            if is_part_of_loop(input, visited)
                return true
            end
        end
    end
    return false
end

"""
    is_child_of(child, parent)

Returns true if there is a path from `parent` down to `child`.

If this connection exists, `mark_dirty!(parent)` will cause `child` to be marked
dirty and `resolve!(child)` will cause `parent` to be resolved.

This can be used for detecting loops ahead of time. If a connection `a -> b` is
considered it will create a loop if `b -> ... -> a` already exists, i.e. if
`is_child_of(a, b)`.

See also: [`trace_path_from_child_to_parent`](@ref)
"""
function is_child_of(child::Computed, parent::Computed)
    return hasparent(parent) && _is_child_of(child, parent.parent)
end
function _is_child_of(child::Computed, edge::AbstractEdge)
    for dep in edge.dependents::Vector{ComputeEdge{ComputeGraph}}
        if is_child_of(child, dep)
            return true
        end
    end
    return false
end
function is_child_of(child::Computed, edge::ComputeEdge{ComputeGraph})
    any(node -> node === child, edge.outputs) && return true
    for dep in edge.dependents
        if is_child_of(child, dep)
            return true
        end
    end
    return false
end

"""
    trace_path_from_child_to_parent(child, parent)

Return vector of compute edges connecting a `child` node to a `parent` node. If
they don't connect the vector will be empty. Only one path will be returned

See also: [`is_child_of`](@ref)
"""
function trace_path_from_child_to_parent(child::Computed, parent::Computed)
    trace = ComputeEdge{ComputeGraph}[]
    trace_path_from_child_to_parent(child, parent.parent, trace)
    return reverse(trace)
end
function trace_path_from_child_to_parent(child::Computed, edge::AbstractEdge, trace)
    # Skip pushing the parent computation of the parent node
    for dep in edge.dependents::Vector{ComputeEdge{ComputeGraph}}
        if trace_path_from_child_to_parent(child, dep, trace)
            return true
        end
    end
    return false
end
function trace_path_from_child_to_parent(child::Computed, edge::ComputeEdge{ComputeGraph}, trace)
    if any(node -> node === child, edge.outputs)
        push!(trace, edge)
        return true
    end
    for dep in edge.dependents::Vector{ComputeEdge{ComputeGraph}}
        if trace_path_from_child_to_parent(child, dep, trace)
            push!(trace, edge)
            return true
        end
    end
    return false
end

invalid_callback(args...) = error("The output node related to this callback is invalid and cannot be resolved.")

# Warning: This does not completely disconnect the edge. Its outputs may still
# refer to it
function _disconnect_edge_from_inputs!(edge::ComputeEdge)
    # disconnect old input.parent.dependents -> edge connections
    for old in edge.inputs
        filter!(e -> e !== edge, old.parent.dependents::Vector{ComputeEdge{ComputeGraph}})
    end
    return
end

# Warning: This does not completely disconnect the parent edge. It may still
# exist in dependents of its inputs.
function _disconnect_node_from_parent!(node::Computed, callback = invalid_callback)
    return _disconnect_node_from_parent!(node, node.parent, callback)
end

function _disconnect_node_from_parent!(node::Computed, edge::AbstractEdge, callback = invalid_callback)
    # To preserve the connections from node -> other nodes, we keep track of all
    # of the parent edge dependents that rely on this node
    dependents = filter(
        dep -> node in dep.inputs,
        edge.dependents::Vector{ComputeEdge{ComputeGraph}}
    )
    node.parent = ComputeEdge(
        edge.graph::ComputeGraph, callback,
        Computed[], Bool[], [node],
        Ref(true), dependents, Ref(false), Ref{TypedEdge}()
    )
    node.parent_idx = 1
    return
end

function _replace_edge!(edge, new_edge)
    for input in edge.inputs
        replace!(input.parent.dependents, edge => new_edge)
    end
    foreach(output -> output.parent = new_edge, edge.outputs)
    return
end

"""
    modify_edge!(edge::ComputeEdge[; callback, inputs, outputs])

Modifies an existing compute edge.

## Keyword Arguments

`callback` can be given to replace the callback of the edge. If one or more
outputs have already been initialized the new callback must produce matching
types for those outputs.
By default callbacks will be wrapped in `MapFunctionWrapper` if the previous
callback was wrapped. This can be overwritten by passing `wrap_callback::Bool`.
Whether the result of the `MapFunctionWrapper` gets packed into a tuple or not
is based on the number of (edited) outputs and can be overwritten with `packed`.

`inputs` can be given to replace the inputs of the edge. The new inputs must
exist beforehand. This is generally safe to do assuming the callback can handle
the new inputs.

`outputs` can be given to replace the outputs of the edge. The new outputs must
exist beforehand. For each new output that has already been initialized the edge
must produce a value of matching type in its callback. Any old output that is
orphaned by replacing the edge outputs is considered invalid and will error when
resolved.

`notify_observables = false` can be set to skip updating the Observables that
depend on this edge. They will update with the next change to the graph.
"""
function modify_edge!(edge::ComputeEdge{ComputeGraph}; notify_observables::Bool = true, kwargs...)
    if !issubset(keys(kwargs), Set([:outputs, :inputs, :callback, :wrap_callback, :packed]))
        invalid = setdiff(keys(kwargs), Set([:outputs, :inputs, :callback, :wrap_callback, :packed]))
        error("`modify_edge!()` was called with invalid keyword arguments: $invalid")
    end

    # `compute_identity` sets the output refs directly to input refs, so that
    # computations can be skipped entirely. When editing this edge we need to
    # make sure that inputs and outputs can actually hold different values.
    if edge.callback === compute_identity
        for node in edge.outputs
            if isdefined(node, :value)
                if isassigned(node.value)
                    node.value = Ref{eltype(node.value)}(node.value[])
                else
                    node.value = Ref{eltype(node.value)}()
                end
            end
        end
        _update_refs_in_dependents!(edge)
    end

    graph = edge.graph

    inputs, inputs_dirty = if haskey(kwargs, :inputs)
        if !isa(kwargs[:inputs], AbstractVector{Computed})
            error("`inputs` must be a Vector of `Computed` nodes.")
        end
        kwargs[:inputs], fill(true, length(kwargs[:inputs]))
    else
        edge.inputs, edge.inputs_dirty
    end

    outputs = if haskey(kwargs, :outputs)
        if !isa(kwargs[:outputs], AbstractVector{Computed})
            error("`outputs` must be a Vector of `Computed` nodes.")
        end
        kwargs[:outputs]
    else
        edge.outputs
    end

    callback = if haskey(kwargs, :callback)
        callback = kwargs[:callback]
        wrap_callback = get(
            kwargs, :wrap_callback,
            !isa(callback, MapFunctionWrapper) && isa(edge.callback, MapFunctionWrapper)
        )
        # never wrap these
        wrap_callback = wrap_callback && callback !== compute_identity &&
            callback !== ifelse && callback !== select

        if wrap_callback
            packed = get(kwargs, :packed, length(outputs) == 1)
            callback = MapFunctionWrapper(callback, packed)
        end
        callback
    else
        edge.callback
    end

    # got_resolved should initialize as true so mark_dirty doesn't stop immediately
    new_edge = ComputeEdge(
        graph, callback,
        inputs, inputs_dirty, outputs,
        Ref(true), edge.dependents, Ref(false), Ref{TypedEdge}()
    )

    @lock GLOBAL_LOCK begin
        # remove all references to `edge` that exist via edge.inputs
        # (i.e. edge.input.parent.dependents -> edge)
        _disconnect_edge_from_inputs!(edge)

        # add reference to `new_edge` in all of it's inputs
        for new in new_edge.inputs
            push!(new.parent.dependents::Vector{ComputeEdge{ComputeGraph}}, new_edge)
        end

        if haskey(kwargs, :outputs)
            # remove all references to `edge` defined via edge.outputs.parent
            # Note: This is quite unsafe when orphaned outputs have computations depending
            # on them. If those are pulled without the output being attached to something
            # no reasonable result can be produced.
            for node in edge.outputs
                _disconnect_node_from_parent!(node, edge)
            end

            # Add references to `new_edge` in all outputs of new_edge. Also add all
            # the dependents we need to reference
            for (i, node) in enumerate(new_edge.outputs)
                for dep in node.parent.dependents
                    if !in(dep, new_edge.dependents)
                        push!(new_edge.dependents, dep)
                    end
                end
                node.parent = new_edge
                node.parent_idx = i
            end
        else
            for node in new_edge.outputs
                node.parent = new_edge
            end
        end

        if new_edge.callback === compute_identity
            # create (input_ref === out_ref) state
            for (input, output) in zip(new_edge.inputs, new_edge.outputs)
                if isdefined(input, :value)
                    output.value = input.value
                end
            end
            _update_refs_in_dependents!(new_edge)
        end

        # Everything depending on this node may now be out of date
        locked_mark_dirty!(new_edge)
    end

    # do not trigger this with mark_dirty!() since the TypedEdge might need replacement
    notify_observables && update_observables!(graph)

    return
end

"""
    modify_edge!(edge::Input[; callback, output])

Modifies an existing Input edge.

## Keyword Arguments

`callback` can be given to replace the callback of the edge. If one or more
outputs have already been initialized the new callback must produce matching
types for those outputs. Note that for `map!` callbacks `packed` can be set to
`true` to mark the callback as returning a value that needs to be packed into
a tuple. Without this the callback is assumed to return a tuple.

`outputs` can be given to replace the outputs of the edge. The new outputs must
exist beforehand. For each new output that has already been initialized the edge
must produce a value of matching type in its callback. Any old output that is
orphaned by replacing the edge outputs is considered invalid and will error when
resolved.
"""
function modify_edge!(edge::Input; kwargs...)
    if !issubset(keys(kwargs), Set([:output, :callback]))
        invalid = setdiff(keys(kwargs), Set([:output, :callback]))
        error("`modify_edge!()` was called with invalid keyword arguments: $invalid")
    end
    graph = edge.graph::ComputeGraph

    @lock GLOBAL_LOCK begin
        # Note: This is quite unsafe when orphaned outputs have computations depending
        # on them. If those are pulled without the output being attached to something
        # no reasonable result can be produced.
        if haskey(kwargs, :output)
            new_output = kwargs[:output]
            if !isa(new_output, Computed)
                error("`output` must be a `Computed` node but is $(kwargs[:output]).")
            end

            # disconnect output
            _disconnect_node_from_parent!(edge.output, edge)

            # replace and connect outputs
            empty!(edge.dependents)
            append!(edge.dependents, new_output.parent.dependents)
            setfield!(edge, :output, new_output)
            new_output.parent = edge
            new_output.parent_idx = 1
        end

        if haskey(kwargs, :callback)
            edge.f = kwargs[:callback]
        end
    end

    mark_dirty!(edge)

    return
end

"""
    add_node!(graph, name[, init])

Creates a compute node that doesn't depend on any parent nodes yet.

This node can be used as a parent for other nodes, i.e. it can be an input in
`map!`, `register_computation!`, `modify_edge!` or similar. Note that if `init`
is **not** given, the node has no value and no way to derive it, so it will
error when it (or any dependent node or Observable) is resolved. To attach a
parent, the node needs to be used as an output in `map`, `register_computation!`,
`modify_edge!` etc., or a graph input with the same name needs to be defined by
`add_input!`.

## Example

```
graph = ComputeGraph()
add_input!(graph, :input, 1)
ComputePipeline.add_node!(graph, :middle)
map!(identity, :middle, :output) # middle as input
map!(identity, :input, :middle) # middle as output, now resolvable
```
"""
function add_node!(graph, name)
    if haskey(graph.outputs, name)
        error("Cannot create node :$name because it already exists.")
    end
    register_computation!(invalid_callback, graph, Symbol[], Symbol[name])
    return graph[name]
end

function add_node!(graph, name, init)
    node = add_node!(graph, name)
    node.value = init isa RefValue ? init : RefValue(init)
    node.parent.got_resolved[] = true
    node.dirty = false
    return node
end

"""
    replace_output!(edge, pairs...)

Replaces outputs of an edge using `old_name => new_name` pairs. The names must
exist in `edge-graph`.
"""
function replace_output!(edge::ComputeEdge, replacements::Pair{Symbol, Symbol}...)
    graph = edge.graph::ComputeGraph
    outputs = copy(edge.outputs)
    for (old, new) in replacements
        idx = findfirst(node -> node.name === old, outputs)
        if isnothing(idx)
            error("Could not find $old in edge outputs $outputs.")
        else
            if any(output -> is_child_of(output, graph[new]), edge.outputs)
                error("Adding $new as an edge output to $edge would create a loop.")
            end
            outputs[idx] = graph[new]
        end
    end
    modify_edge!(edge; outputs)
    return
end

function replace_output!(edge::Input, replacement::Union{Tuple, Symbol, Computed})
    graph = edge.graph::ComputeGraph
    node = get_node(graph, replacement)
    modify_edge!(edge; output = node)
    return
end

"""
    push_input!(edge, node)

Adds an input to the given edge. This input will be the last argument passed to
the edges callback.
"""
function push_input!(edge::ComputeEdge, node::Computed)
    if any(output -> is_child_of(node, output), edge.outputs)
        error("Adding $node as an edge input to $edge would create a loop.")
    end
    inputs = push!(copy(edge.inputs), node)
    modify_edge!(edge; inputs)
    return
end

function delete_input!(edge::ComputeEdge, node::Computed)
    inputs = filter(x -> x !== node, edge.inputs)
    modify_edge!(edge; inputs)
    return
end

function delete_output!(edge::ComputeEdge, node::Computed)
    outputs = filter(x -> x !== node, edge.outputs)
    modify_edge!(edge; outputs)
    return
end

function Base.delete!(edge::ComputeEdge)
    # Remove references into this edge
    _disconnect_edge_from_inputs!(edge)

    # Replace output references to this edge so it can be GC'd
    # Note: Does this keep outputs resolved so they can still be used?
    foreach(_disconnect_node_from_parent!, edge.outputs)

    return
end

function Base.delete!(edge::Input)
    _disconnect_node_from_parent!(edge.output)
    delete!(edge.graph.inputs, edge.name)
    return
end

function _validate_node_move(target::ComputeGraph, source::ComputeGraph, node::Computed)
    exists_in_source = haskey(source.outputs, node.name)
    space_in_target = !haskey(target.outputs, node.name)
    path = Symbol.(split(string(node.name), '.'))
    if length(path) != 1
        exists_in_source &= haskey(source.nesting, path)
    end
    return exists_in_source && space_in_target
end
function _move_node!(target::ComputeGraph, source::ComputeGraph, node::Computed)
    delete!(source.outputs, node.name)
    target.outputs[node.name] = node
    path = Symbol.(split(string(node.name), '.'))
    if length(path) != 1
        delete_key!(source.nesting, path)
        add_key!(target.nesting, path)
    end
    return
end

"""
    move!(target_graph, node)

Moves a node from whatever graph it is in to `target_graph`. Any sibling node,
i.e. output of `node.parent`, will also be moved.
"""
function move!(target::ComputeGraph, node::Computed)
    edge = node.parent
    source = edge.graph

    # Moving siblings destroys the assumption that all edge outputs are in the
    # same graph, the graph specified by edge.graph. This might need special
    # care to not break things.
    # if move_siblings
    for _node in edge.outputs
        _validate_node_move(target, source, _node)
    end
    for _node in edge.outputs
        _move_node!(target, source, _node)
    end
    # else
    # _validate_node_move(target, source, node)
    # _move_node!(target, source, node)
    # end

    new_edge = ComputeEdge(
        target, edge.callback,
        edge.inputs, edge.inputs_dirty, edge.outputs,
        edge.got_resolved, edge.dependents, edge.resolved_once, edge.typed_edge
    )

    _replace_edge!(edge, new_edge)

    return
end
