# This handles the higher level RenderGraph representation. It contains
# multiple `RenderStage`s which each define the input and output formats they need.
# The main work here is connecting inputs and outputs of stages such that buffers
# get shared correctly. I.e. if two outputs connect to one input, they need to
# use a shared buffer.

struct RenderStage
    name::Symbol

    # input/output name -> index into input/output_formats
    # these are "const" after init
    inputs::Dict{Symbol, Int}
    outputs::Dict{Symbol, Int}

    # formats of inputs and outputs
    # order matters for stageio2idx in RenderGraph
    # order matters for outputs also matters for OpenGL
    input_formats::Vector{BufferFormat}
    output_formats::Vector{BufferFormat}

    # Optional settings/uniforms
    attributes::Dict{Symbol, Any}
end

"""
    RenderStage(name::Symbol[; inputs = [], outputs = []; kwargs...)

Creates a new `RenderStage` from the given `name`, `inputs` and `outputs`. A `RenderStage`
represents an action taken during rendering, e.g. rendering (a subset of) render
objects, running a post processor or sorting render objects. Inputs and outputs
are given as a `Vector{Pair{Symbol, BufferFormat}}` containing their name and
data format. Keyword arguments are treated as attributes/settings for the stage
with the exception of `samples` which acts as an overwrite for all output formats.
"""
function RenderStage(name; inputs = Pair{Symbol, BufferFormat}[], outputs = Pair{Symbol, BufferFormat}[], kwargs...)
    return RenderStage(name, inputs, outputs; kwargs...)
end

function RenderStage(name, inputs::Vector, outputs::Vector; samples = 0, kwargs...)
    if samples > 0
        for i in eachindex(outputs)
            outputs[i] = outputs[i][1] => BufferFormat(outputs[i][2], samples = samples)
        end
    end

    return RenderStage(
        Symbol(name),
        Dict{Symbol, Int}([k => idx for (idx, (k, v)) in enumerate(inputs)]),
        BufferFormat[v for (k, v) in inputs],
        Dict{Symbol, Int}([k => idx for (idx, (k, v)) in enumerate(outputs)]),
        BufferFormat[v for (k, v) in outputs];
        kwargs...
    )
end

function RenderStage(name, inputs, input_formats, outputs, output_formats; samples = 0, kwargs...)
    if samples > 0
        for i in eachindex(output_formats)
            output_formats[i] = BufferFormat(output_formats[i], samples = samples)
        end
    end

    return RenderStage(
        Symbol(name),
        inputs, outputs,
        input_formats, output_formats,
        Dict{Symbol, Any}(pairs(kwargs))
    )
end

get_input_format(stage::RenderStage, key::Symbol) = stage.input_formats[stage.inputs[key]]
get_output_format(stage::RenderStage, key::Symbol) = stage.output_formats[stage.outputs[key]]

function Base.:(==)(s1::RenderStage, s2::RenderStage)
    # For two stages to be equal:
    # name & format must match as they define the backend implementation and required buffers
    # outputs don't strictly need to match as they are just names.
    # inputs do as they are used as uniform names (could change)
    # attributes probably should match because they change uniforms and compile time constants
    # (this may allow us to merge pipelines later)
    return (s1.name == s2.name) && (s1.input_formats == s2.input_formats) &&
        (s1.output_formats == s2.output_formats) &&
        (s1.inputs == s2.inputs) && (s1.outputs == s2.outputs) &&
        (s1.attributes == s2.attributes)
end

struct RenderGraph
    stages::Vector{RenderStage}

    # maps a stage input or output to an index into `formats`
    # (stage index, input/output index) => format_idx
    # where negative indices are inputs, positive outputs
    stageio2idx::Dict{Tuple{Int, Int}, Int}

    # resolved buffer format of an edge connecting one or multiple inputs & outputs
    formats::Vector{BufferFormat}
end

"""
    RenderGraph([stages::RenderStage...])
    RenderGraph(; ssao, oit)

Creates a graph from the given stages. Calling `RenderGraph()` produces an empty
graph. Passing either keyword builds the default scene graph with SSAO off and
order-independent transparency on unless overridden.
"""
function RenderGraph(; ssao::Union{Nothing, Bool} = nothing, oit::Union{Nothing, Bool} = nothing)
    if ssao === nothing && oit === nothing
        return RenderGraph(RenderStage[], Dict{Tuple{Int, Int}, Int}(), BufferFormat[])
    end
    return default_render_graph(; ssao = something(ssao, false), oit = something(oit, true))
end
function RenderGraph(stages::RenderStage...)
    graph = RenderGraph()
    foreach(stage -> push!(graph, stage), stages)
    return graph
end


function Base.getindex(graph::RenderGraph, name::Symbol)
    matches = Iterators.filter(stage -> stage.name === name, graph.stages)
    result = iterate(matches)
    result === nothing && throw(KeyError(name))
    stage, state = result
    iterate(matches, state) === nothing || throw(ArgumentError("Multiple render stages are named `$name`."))
    return stage
end

# RenderStages are allowed to be duplicates. E.g. you could have something like this:
# render -> effect 1 -.
#                     |-> combine
# render -> effect 2 -'
# where render is the same (name/task, inputs, outputs)
function Base.push!(graph::RenderGraph, stage::RenderStage)
    push!(graph.stages, stage)
    return stage # for convenience
end
function Base.push!(graph::RenderGraph, stages::RenderStage...)
    for stage in stages
        push!(graph, stage)
    end
    return stages
end
function Base.push!(graph::RenderGraph, other::RenderGraph)
    N = length(graph.stages); M = length(graph.formats)
    append!(graph.stages, other.stages)
    for ((stage_idx, io_idx), format_idx) in other.stageio2idx
        graph.stageio2idx[(stage_idx + N, io_idx)] = M + format_idx
    end
    append!(graph.formats, other.formats)
    return other # for convenience
end

function get_connection_index(graph::RenderGraph; from = nothing, to = nothing)
    if from !== nothing
        stage_index, name = from
        stage = graph.stages[stage_index]
        output_index = stage.outputs[name]
        return graph.stageio2idx[(stage_index, output_index)]
    elseif to !== nothing
        stage_index, name = to
        stage = graph.stages[stage_index]
        input_index = stage.inputs[name]
        return graph.stageio2idx[(stage_index, -input_index)]
    else
        error("Either `from` or `to` must be given as (stage index, input/output name).")
    end
end

function get_connection_buffer(graph::RenderGraph; from = nothing, to = nothing)
    return graph.format[get_connection_index(graph; from, to)]
end


"""
    connect!(graph::RenderGraph, source::Union{RenderGraph, RenderStage}, target::Union{RenderGraph, RenderStage})

Connects every output in `source` to every input in `target` that shares the
same name. For example, if `:a, :b, :c, :d` exist in source and `:b, :d, :e`
exist in target, `:b, :d` will get connected.
"""
function Observables.connect!(graph::RenderGraph, src::Union{RenderGraph, RenderStage}, trg::Union{RenderGraph, RenderStage})
    stages(graph::RenderGraph) = graph.stages
    stages(stage::RenderStage) = [stage]

    outputs = Set(mapreduce(stage -> keys(stage.outputs), union, stages(src)))
    inputs = Set(mapreduce(stage -> keys(stage.inputs), union, stages(trg)))
    for key in intersect(outputs, inputs)
        connect!(graph, src, trg, key)
    end
    return
end

"""
    connect!(graph::RenderGraph, [source = graph, target = graph], name::Symbol)

Connects every output in `source` that uses the given `name` to every input in
`target` with the same `name`. `source` and `target` can be a graph, stage
or integer referring to stage in `graph`. If both are omitted inputs and
outputs from `graph` get connected.
"""
function Observables.connect!(graph::RenderGraph, src::Union{RenderGraph, RenderStage, Integer}, trg::Union{RenderGraph, RenderStage, Integer}, key::Symbol)
    return connect!(graph, src, key, trg, key)
end
Observables.connect!(graph::RenderGraph, key::Symbol) = connect!(graph, graph, key, graph, key)


"""
    connect!(graph, source, output, target, input)

Connects an `output::Union{Symbol, Integer}` from `source::Union{RenderStage, Integer}`
to an `input` of `target`. If either already has a connection the new connection
will be merged with the old. The source and target stage as well as the graph
will be updated appropriately.

`source` and `target` can also be `RenderGraph`s if both output and input are
`Symbol`s. In this case every stage in source with an appropriately named output
is connected to every stage in target with an appropriately named input. Use with
caution.
"""
function Observables.connect!(
        graph::RenderGraph,
        src::Union{RenderGraph, RenderStage}, output::Symbol,
        trg::Union{RenderGraph, RenderStage}, input::Symbol
    )

    iterable(graph::RenderGraph) = graph.stages
    iterable(stage::RenderStage) = Ref(stage)

    for source in iterable(src)
        if haskey(source.outputs, output)
            output_idx = source.outputs[output]
            for target in iterable(trg)
                if haskey(target.inputs, input)
                    input_idx = target.inputs[input]
                    connect!(graph, source, output_idx, target, input_idx)
                end
            end
        end
    end

    return
end

function Observables.connect!(graph::RenderGraph, src::Integer, output::Symbol, trg::Integer, input::Symbol)
    return connect!(graph, src, output, trg, input)
end
function Observables.connect!(graph::RenderGraph, source::RenderStage, output::Integer, target::RenderStage, input::Integer)
    src = findfirst(x -> x === source, graph.stages)
    trg = findfirst(x -> x === target, graph.stages)
    return connect!(graph, src, output, trg, input)
end

function Observables.connect!(graph::RenderGraph, source::RenderStage, output::Symbol, target::RenderStage, input::Symbol)
    haskey(source.outputs, output) || error("output $output does not exist in source stage")
    haskey(target.inputs, input) || error("input $input does not exist in target stage")
    output_idx = source.outputs[output]
    input_idx = target.inputs[input]
    return connect!(graph, source, output_idx, target, input_idx)
end

function Observables.connect!(graph::RenderGraph, src::Integer, output::Integer, trg::Integer, input::Integer)
    @boundscheck begin
        checkbounds(graph.stages, src)
        checkbounds(graph.stages, trg)
    end

    @boundscheck begin
        checkbounds(graph.stages[src].output_formats, output)
        checkbounds(graph.stages[trg].input_formats, input)
    end

    # Don't make a new connection if the connection already exists
    # (the format has already been checked when this connection was created)
    if get(graph.stageio2idx, (src, output), 0) ===
            get(graph.stageio2idx, (trg, -input), -1)
        return
    end

    # (joint) format for the requested connection
    format = BufferFormat(
        graph.stages[src].output_formats[output],
        graph.stages[trg].input_formats[input]
    )

    # Resolve format and update existing connection of src & trg
    # I.e. check if there is already a connection associated with the source
    # output or target input and merge the new connection with it if it exists.
    # Otherwise create a new connection
    if haskey(graph.stageio2idx, (src, output))
        # at least src exists, update format
        format_idx = graph.stageio2idx[(src, output)]
        format = BufferFormat(graph.formats[format_idx], format)
        graph.formats[format_idx] = format

        if haskey(graph.stageio2idx, (trg, -input))
            # both exist - update
            other_idx = graph.stageio2idx[(trg, -input)]
            format = BufferFormat(graph.formats[other_idx], format)
            # replace format of lower index
            format_idx, other_idx = minmax(format_idx, other_idx)
            graph.formats[format_idx] = format
            # connect higher index to format and adjust later indices
            for (k, v) in graph.stageio2idx
                graph.stageio2idx[k] = ifelse(v == other_idx, format_idx, ifelse(v > other_idx, v - 1, v))
            end
            # remove orphaned format
            deleteat!(graph.formats, other_idx)
        else
            # src exists, trg doesn't -> connect trg
            graph.stageio2idx[(trg, -input)] = format_idx
        end

    elseif haskey(graph.stageio2idx, (trg, -input))

        # src doesn't exist, trg does, modify target and connect src
        format_idx = graph.stageio2idx[(trg, -input)]
        format = BufferFormat(graph.formats[format_idx], format)
        graph.formats[format_idx] = format
        graph.stageio2idx[(src, output)] = format_idx

    else

        # neither exists, add new and connect both
        push!(graph.formats, format)
        graph.stageio2idx[(src, output)] = length(graph.formats)
        graph.stageio2idx[(trg, -input)] = length(graph.formats)

    end

    return
end
