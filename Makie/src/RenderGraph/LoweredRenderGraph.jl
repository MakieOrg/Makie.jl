# This validates the RenderGraph and tries to optimize for memory usage by
# reusing buffers. I.e. if a buffer is only used between stage 1 and 2, this
# tries to reuse it after stage 2.

"""
    struct LoweredStage end

This is the lowered version of a `RenderStage` as used in `LoweredRenderGraph`.
Contains the same `name` and `attributes` as the `RenderStage` it represents. The
`inputs` and `outputs` hold `name => index` pairs where the names match the
respective `RenderStage` inputs and outputs and `index` refers to the buffer/format
in the parent `LoweredRenderGraph`s `formats`. The order of inputs and
outputs is preserved and unused ones are removed.
"""
struct LoweredStage
    name::Symbol
    inputs::Vector{Pair{Symbol, Int64}}
    outputs::Vector{Pair{Symbol, Int64}}
    attributes::Dict{Symbol, Any}
end

Base.getindex(s::LoweredStage, key::Symbol) = getindex(s.attributes, key)


# - same stages represented by different types
# - optimized formats/buffers
struct LoweredRenderGraph
    stages::Vector{LoweredStage}
    formats::Vector{BufferFormat}
    availability::Vector{UInt64}
end

"""
    LoweredRenderGraph(graph::RenderGraph)

Creates a lower level representation of the given render graph for use in backends.

The new representation optimizes the number of buffers used by reusing them when
they are free to be reused. RenderStages directly refer to these buffers here, and
they drop information about which buffer formats they originally wanted.
"""
LoweredRenderGraph(graph::RenderGraph) = init_render_graph!(LoweredRenderGraph(), graph)
LoweredRenderGraph() = LoweredRenderGraph(LoweredStage[], BufferFormat[], UInt64[])
LoweredRenderGraph(buffers::Vector{BufferFormat}) = LoweredRenderGraph(LoweredStage[], buffers, UInt64[])

function LoweredRenderGraph(graph::RenderGraph, buffers::Vector{BufferFormat}, remap::Vector{Int}, availability::Vector{UInt64})
    return init_render_graph!(LoweredRenderGraph(buffers), graph, remap, availability)
end

function init_render_graph!(low::LoweredRenderGraph, graph::RenderGraph)
    buffers, mapping, availability = generate_buffers(graph, low.formats)
    apply_remapping!(low.stages, graph, mapping)
    resize!(low.availability, length(low.stages) - 1)
    copyto!(low.availability, availability)
    return low
end

function init_render_graph!(low::LoweredRenderGraph, graph::RenderGraph, remap::Vector{Int}, availability::Vector{UInt64})
    validate_render_graph(graph, low.formats, remap, availability)
    tasks = prepare_buffer_processing(graph)
    optimize_buffers!(low.formats, remap, availability, graph, tasks)
    apply_remapping!(low.stages, graph, remap)
    resize!(low.availability, length(low.stages) - 1)
    copyto!(low.availability, view(availability, 2:(length(availability) - 1)))
    return low
end

function validate_render_graph(graph::RenderGraph, buffers::Vector{BufferFormat}, remap::Vector{Int}, availability::Vector{UInt64})
    validate_render_graph(graph)
    graph.stages[1].name === :InputStage || error("Initialization with availability assumes a scene render graph with an InputStage as the first element.")
    graph.stages[end].name === :OutputStage || error("Initialization with availability assumes a scene render graph with an OutputStage as the last element.")
    length(remap) == length(graph.formats) || error("The format -> buffer mapping must have as many entries as `graph.formats`")
    maximum(remap; init = 0) <= length(buffers) || error("The format -> buffer mapping must not reference buffers that do not exist. ($(length(buffers)) exist, $(maximum(remap)) referenced)")
    length(availability) == max(0, length(graph.stages) - 1) || error("availability must have one entry per stage transition.")
    maxval = typemax(UInt64) - ((UInt64(1) << length(buffers)) - 1) # bits 1..length are 1
    maximum(availability; init = typemax(UInt64)) >= maxval || error("availability must mark all future buffers available. (Entries must be >= $maxval, found $(maximum(availability))).")
    return
end

is_interface_stage(stage::RenderStage) = stage.name in (:InputStage, :OutputStage)

function apply_remapping(graph::RenderGraph, mapping::Vector{Int})
    return apply_remapping!(LoweredStage[], graph, mapping)
end

function apply_remapping!(stages::Vector, graph::RenderGraph, mapping::Vector{Int})
    N = count(!is_interface_stage, graph.stages)
    resize!(stages, N)
    i = 1
    for (stage_idx, stage) in enumerate(graph.stages)
        if !is_interface_stage(stage)
            stages[i] = LoweredStage(
                stage.name,
                apply_remapping(graph, mapping, stage_idx, stage.inputs, -1),
                apply_remapping(graph, mapping, stage_idx, stage.outputs, 1),
                stage.attributes
            )
            i += 1
        end
    end
    return stages
end

function apply_remapping(
        graph::RenderGraph, mapping::Vector{<:Integer},
        stage_idx::Integer, name2idx::Dict{Symbol, <:Integer}, sign
    )
    # get input/output names in order
    old_names = Vector{Symbol}(undef, length(name2idx))
    for (name, idx) in name2idx
        old_names[idx] = name
    end

    # get the index into the new `buffers` from the index into the old
    # `graph.formats` and associate it with the respective stage input/output
    # name. Any unused inputs/outputs are removed here
    buffer_idx_name = Pair{Symbol, Int64}[]
    for (io_idx, name) in enumerate(old_names)
        if haskey(graph.stageio2idx, (stage_idx, sign * io_idx))
            format_idx = graph.stageio2idx[(stage_idx, sign * io_idx)]
            remapped_idx = mapping[format_idx]
            push!(buffer_idx_name, name => remapped_idx)
        end
    end

    return buffer_idx_name
end

format_complexity(f::BufferFormat) = format_complexity(f.dims, f.type)
format_complexity(dims, type) = dims * BFT.bytesize(type)
# complexity of merged, not max of either
format_complexity(f1::BufferFormat, f2::BufferFormat) = max(f1.dims, f2.dims) * max(BFT.bytesize(f1.type), BFT.bytesize(f2.type))

function validate_render_graph(graph::RenderGraph)
    for (i, stage) in enumerate(graph.stages)
        # Confirm that all outputs have the same number of samples
        if !allequal(format.samples for format in stage.output_formats)
            error("RenderStage $stage does not have a consistent sample count for all outputs.")
        end

        # Confirm that there are at most 1 stencil and depth buffer
        depth = 0
        stencil = 0
        for format in stage.output_formats
            depth += is_depth_format(format) || is_depth_stencil_format(format)
            stencil += is_stencil_format(format) || is_depth_stencil_format(format)
        end
        if depth > 1 || stencil > 1
            error("RenderStage $stage has more than one depth or stencil buffer. ($depth depth, $stencil stencil)")
        end
    end

    # Confirm that all buffer types are valid
    # if they are not try to bump the bytesize by one (which only actually affects depth24)
    for i in eachindex(graph.formats)
        format = graph.formats[i]
        bft_type = format.type
        if BFT.to_type(bft_type) === Nothing
            while BFT.can_advance(bft_type) && BFT.to_type(bft_type) === Nothing
                bft_type = BFT.unsafe_advance(bft_type)
            end

            if BFT.to_type(bft_type) === Nothing
                error("Invalid format found: $format (invalid type)")
            else
                graph.formats[i] = BufferFormat(format, type = bft_type)
            end
        end
    end

    # Verify that outputs are continuously connected, i.e. that if stage.outputs[N]
    # is connected all the outputs from 1:N-1 are too. (Otherwise there may be
    # mapping issues in the backend, because output[i] != shader output i)
    output_max = zeros(Int, length(graph.stages))
    output_sum = zeros(Int, length(graph.stages))
    for (stage_idx, io_idx) in keys(graph.stageio2idx)
        # io_idx < 0 signifies inputs which are not relevant for this
        io_idx < 0 && continue

        # Interface changes are expected to sometimes be incomplete
        if graph.stages[stage_idx].name in (:InputStage, :OutputStage, :SceneProxy) # , :ScreenClear, :SceneClear)
            continue
        end

        output_max[stage_idx] = max(output_max[stage_idx], io_idx)
        output_sum[stage_idx] = output_sum[stage_idx] + io_idx # or use max(0, io_idx) and skip continue?
    end

    # If all outputs are connected we get a sum: 1 + 2 + ... + n = n(n+1)/2
    # check that we calculated that sum with n = maximum output index
    for i in eachindex(output_sum)
        s = output_sum[i]
        m = output_max[i]
        if s != div(m * (m + 1), 2)
            error("RenderStage $i $(graph.stages[i]) has an incomplete set of output connections.")
        end
    end

    return
end

"""
    generate_buffers(graph::RenderGraph[, buffers = BufferFormat[]])

Maps the connections in the given graph to a vector of buffer formats and
returns them together with a connection-to-index map. This will attempt to
optimize buffers for the lowest memory overhead. I.e. it will reuse buffers for
multiple connections and upgrade them if it is cheaper than creating a new one.
"""
function generate_buffers(graph::RenderGraph, buffers = BufferFormat[])
    validate_render_graph(graph)
    tasks = prepare_buffer_processing(graph)
    return optimize_buffers!(buffers, graph, tasks)
end

function prepare_buffer_processing(graph::RenderGraph)
    formats = graph.formats
    stageio2idx = graph.stageio2idx
    N = length(graph.stages)

    # Find the first output writing to and the last input reading from each
    # connection. Through this range a buffer cannot be reused
    endpoints = [(999_999, 0, i) for i in eachindex(formats)]
    for ((stage_idx, io_idx), format_idx) in stageio2idx
        start, stop, _ = endpoints[format_idx]
        # io_idx < 0 means input, > 0 means output
        start = ifelse(io_idx < 0, start, min(start, stage_idx)) # update if output
        stop = ifelse(io_idx > 0, stop, max(stop, stage_idx)) # update if input
        endpoints[format_idx] = (start, stop, format_idx)
    end

    # If the format is not reusable it acts as if all stages use it
    for (i, format) in enumerate(formats)
        if !format.reusable
            endpoints[i] = (1, N, i)
        end
    end

    # Sort endpoints so that we start with the least reusable arrays (and bigger types)
    sort!(endpoints, by = t -> format_complexity(formats[t[3]]), rev = true)
    sort!(endpoints, by = t -> max(0, t[2] - t[1]), rev = true)

    return endpoints
end

# Note:
# If there are already buffers from another source we can optimize with them:
# - pass full list of buffers
# - if any formats are already associated with a buffer, mark their
#   format -> buffer index remapping in remap and remove them from tasks
# - mark buffers as available in availability (if and where they are)
function optimize_buffers!(buffers::Vector{BufferFormat}, graph::RenderGraph, tasks)
    stages = graph.stages
    formats = graph.formats

    # isempty(buffers) || error("Non-empty `buffers` likely mean that remap and availability needs to be set so we require passing them.")

    # mapping between the original format indices and buffer indices
    remap = fill(-1, length(formats))
    # Logs availability of buffers between each stage. buffers[i] is available
    # between stage n and n+1 if availability[n] & (1 << (i-1)) > 0
    availability = fill(typemax(UInt64), max(0, length(stages) - 1))

    optimize_buffers!(buffers, remap, availability, graph, tasks)

    return buffers, remap, availability
end

# mark buffer `buffer_idx` as available for the given range of transitions
# Note: stages i:j contain transitions i:(j-1)
function mark_buffer_available!(availability::Vector{UInt64}, range, buffer_idx)
    mark = UInt64(1) << (buffer_idx - 1)
    availability[range] .|= mark
    return availability
end

function mark_buffer_unavailable!(availability::Vector{UInt64}, range, buffer_idx)
    mark = ~(UInt64(1) << (buffer_idx - 1))
    availability[range] .&= mark
    return availability
end

function optimize_buffers!(buffers, remap, availability, graph::RenderGraph, tasks)
    # Remove all tasks whose format has already been mapped to a buffer
    for (old, new) in enumerate(remap)
        if new != -1
            # one more validation
            if !is_compatible(buffers[new], graph.formats[old])
                error("Format $old $(graph.formats[old]) is mapped to an incompatible format $new $(buffers[new]).")
            end
            # Do not re-process formats that are already assigned a buffer
            filter!(t -> t[3] != old, tasks)
        end
    end

    stages = graph.stages
    formats = graph.formats
    N = length(stages)
    changed_buffers = false

    # prepass - handle overlapping buffers that have nothing to reuse
    for (start, stop, format_idx) in tasks
        format = formats[format_idx]

        if start == 1 && stop == N
            push!(buffers, format)
            remap[format_idx] = length(buffers)
            changed_buffers = true
            mark_buffer_unavailable!(availability, 1:(N - 1), length(buffers))
        else
            # search for reusable buffer.
            # If bit i is 1 for all transition from start to stop, then buffer i
            # is available for reuse in that region.
            mask = (UInt64(1) << length(buffers)) - 1
            for i in start:(stop - 1)
                mask = mask & availability[i]
            end

            if mask == 0
                # no buffer available so add a new one
                push!(buffers, format)
                f = length(buffers)
                remap[format_idx] = f
                # A buffer that's written and read between node n and m fills gaps
                # n .. m-1. Since a shader writing pixel (i, j) may read its inputs
                # at any coordinate, the buffer written to must not be the same as
                # the buffer being read. So the blocked connection slots extend to
                # n-1 .. m, leaving 1 .. n-2 and m+1 .. end available
                mark_buffer_unavailable!(availability, max(1, start - 1):min(N - 1, stop), f)
                changed_buffers = true
            end
        end
    end

    # remove handled tasks
    filter!(t -> remap[t[3]] == -1, tasks)

    # debug_buffer_optimization(buffers, availability)

    for (start, stop, format_idx) in tasks
        format = formats[format_idx]

        if start == 1 && stop == N
            push!(buffers, format)
            remap[format_idx] = length(buffers)
            changed_buffers = true
            mark_buffer_unavailable!(availability, 1:(N - 1), length(buffers))
        else
            # search for reusable buffer.
            # If bit i is 1 for all transition from start to stop, then buffer i
            # is available for reuse in that region.
            mask = (UInt64(1) << length(buffers)) - 1
            for i in start:(stop - 1)
                mask = mask & availability[i]
            end

            if mask != 0
                # found at least one available buffer, check compatibility
                best_idx = -1
                best_cost = 8 * format_complexity(format)

                # reverse iteration so ties prefer the more densely used buffers
                for i in length(buffers):-1:1
                    # check if bit i is 1, i.e. if buffer i is available
                    available = mask & (UInt64(1) << (i - 1)) > 0
                    if available && is_compatible(buffers[i], format)
                        # check if it costs less to reuse the buffer than to add a new one
                        cost = 8 * (format_complexity(buffers[i], format) - format_complexity(buffers[i]))
                        # filling a buffer larger than needed should be punished
                        # but not as much as allocating more memory
                        cost += max(0, format_complexity(buffers[i]) - format_complexity(format))
                        if cost <= best_cost
                            best_idx = i
                            best_cost = cost
                        end
                    end
                end

                if best_idx != -1
                    new_format = BufferFormat(buffers[best_idx], format)
                    changed_buffers = changed_buffers || (new_format != buffers[best_idx])
                    buffers[best_idx] = new_format
                    remap[format_idx] = best_idx
                    mark_buffer_unavailable!(availability, max(1, start - 1):min(N - 1, stop), best_idx)
                    continue
                end
            end

            # no buffer available or worth using in range, so add a new one
            push!(buffers, format)
            f = length(buffers)
            remap[format_idx] = f
            # A buffer that's written and read between node n and m fills gaps
            # n .. m-1. Since a shader writing pixel (i, j) may read its inputs
            # at any coordinate, the buffer written to must not be the same as
            # the buffer being read. So the blocked connection slots extend to
            # n-1 .. m, leaving 1 .. n-2 and m+1 .. end available
            mark_buffer_unavailable!(availability, max(1, start - 1):min(N - 1, stop), f)
            changed_buffers = true
        end
    end

    return changed_buffers
end

function availability_in_scene_proxy(parent::LoweredRenderGraph, child::RenderGraph)
    #         [A] - [B] - [C]               scene render graph
    # [pre] - [ Scene Proxy ] - [post]      screen render graph
    #       1                 2
    # If a buffer in the screen render graph is blocked at slot 1 AND 2 it must
    # persist through the scene render stages and therefore can not be reused.
    # If a buffer is blocked at 1 but not 2, it does not need to persist. It
    # just can't be used in the [pre] - [A] transition. Same goes for 2 blocked,
    # but not 1.

    proxy_idx = findfirst(stage -> stage.name === :SceneProxy, parent.stages)
    isnothing(proxy_idx) && error("Parent LoweredRenderGraph must contain a SceneProxy.")
    child.stages[1].name === :InputStage || error("Child RenderGraph must start with an InputStage.")
    child.stages[end].name === :OutputStage || error("Child RenderGraph must end with an OutputStage.")
    input_format_indices = parent.stages[proxy_idx].inputs
    output_format_indices = parent.stages[proxy_idx].outputs # name => index array

    Ns = length(child.stages)
    Ns < 3 && error("Child RenderGraph must have at least 3 stages")
    avail = parent.availability
    available_before = proxy_idx > 1 ? avail[proxy_idx - 1] : typemax(UInt64)
    available_after = proxy_idx <= Ns - 1 ? avail[proxy_idx] : typemax(UInt64)

    # inputs/outputs of scene proxy are never available
    exclude = sum(UInt64(1) << (i - 1) for (k, i) in input_format_indices)
    exclude |= sum(UInt64(1) << (i - 1) for (k, i) in output_format_indices)
    available_before = available_before & (~exclude)
    available_after = available_after & (~exclude)

    availability = fill(available_before | available_after, Ns - 1)
    availability[1] = available_before # InputStage -> scene stage (1)
    availability[end] = available_after # scene stage -> OutputStage (2)

    return availability
end

function mapping_in_scene_proxy(parent::LoweredRenderGraph, child::RenderGraph)
    idx = findfirst(stage -> stage.name === :SceneProxy, parent.stages)::Int
    input_format_indices = parent.stages[idx].inputs
    output_format_indices = parent.stages[idx].outputs # name => index array
    input_stage = child.stages[1]
    output_stage = child.stages[end]

    issubset(keys(input_stage.outputs), first.(input_format_indices)) || error(
        "Outputs of the `InputStage` ($(keys(input_stage.outputs))) must be a subset" *
            " of the inputs of the associated SceneProxyStage $(first.(input_format_indices))."
    )
    issubset(keys(output_stage.inputs), first.(output_format_indices)) || error(
        "Inputs of the `OutputStage` ($(keys(output_stage.inputs))) must be a subset" *
            " of the outputs of the associated SceneProxyStage $(first.(output_format_indices))."
    )

    # get format -> buffer mappings set by screen graph
    Ns = length(child.stages)
    mapping = fill(-1, length(child.formats))
    for (stage_idx, name2idx, ports, sign) in (
            (1, input_stage.outputs, input_format_indices, 1),
            (Ns, output_stage.inputs, output_format_indices, -1),
        )
        for (name, buffer_idx) in ports
            slot = get(name2idx, name, 0)
            format_idx = get(child.stageio2idx, (stage_idx, sign * slot), 0)
            iszero(format_idx) && continue
            available = parent.formats[buffer_idx]
            required = child.formats[format_idx]
            if required != available
                error("SceneProxy $(sign > 0 ? "output" : "input") buffer $name does not match the scene graph's format requirements.")
            end
            mapping[format_idx] = buffer_idx
        end
    end

    return mapping
end

function debug_buffer_optimization(buffers, availability)
    # Shows:
    #         | stage indices...
    #---------+-------------------
    # Buffer  |   lines where
    # Indices |   a buffer is
    #   :     |   blocked/in use

    print("   1")
    for i in eachindex(availability)
        print(lpad("$(i + 1)", 3))
    end
    println("   Stage Indices")
    for bidx in eachindex(buffers)
        print(lpad("$bidx", 2), " ")
        was_available = true
        select = UInt64(1) << (bidx - 1)
        for available in availability
            if available & select == 0 # blocked
                print(was_available ? " --" : "---")
                was_available = false
            else # available
                print("   ")
                was_available = true
            end
        end
        println("    ", buffers[bidx])
    end
    println()
    return
end
