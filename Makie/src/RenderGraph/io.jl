# just printing

function Base.show(io::IO, format::BufferFormat)
    print(io, "BufferFormat($(format.dims), $(format.type))")
    return io
end

function Base.show(io::IO, ::MIME"text/plain", format::BufferFormat)
    print(io, "BufferFormat($(format.dims), $(format.type)")

    print(io, ", minfilter = :$(format.minfilter)")
    print(io, ", magfilter = :$(format.magfilter)")
    print(io, ", repeat = $(format.repeat)")
    print(io, ", mipmap = $(format.mipmap))")
    print(io, ", samples = $(format.samples))")
    return io
end

Base.show(io::IO, stage::RenderStage) = print(io, "RenderStage($(stage.name))")
function Base.show(io::IO, ::MIME"text/plain", stage::RenderStage)
    print(io, "RenderStage($(stage.name))")

    if !isempty(stage.inputs)
        print(io, "\ninputs:")
        ks = collect(keys(stage.inputs))
        sort!(ks, by = k -> stage.inputs[k])
        pad = mapreduce(k -> length(string(k)), max, ks)
        for (i, k) in enumerate(ks)
            print(io, "\n  [?] ", lpad(string(k), pad), "::", stage.input_formats[i])
        end
    end

    if !isempty(stage.outputs)
        print(io, "\noutputs:")
        ks = collect(keys(stage.outputs))
        sort!(ks, by = k -> stage.outputs[k])
        pad = mapreduce(k -> length(string(k)), max, ks)
        for (i, k) in enumerate(ks)
            print(io, "\n  [?] ", lpad(string(k), pad), "::", stage.output_formats[i])
        end
    end

    if !isempty(stage.attributes)
        print(io, "\nattributes:")
        pad = mapreduce(k -> length(":$k"), max, keys(stage.attributes))
        for (k, v) in pairs(stage.attributes)
            print(io, "\n  ", lpad(":$k", pad), " = ", v)
        end
    end

    return
end

function Base.show(io::IO, ::MIME"text/plain", graph::RenderGraph)
    return show_resolved(io, graph, graph.formats, collect(eachindex(graph.formats)))
end

function show_resolved(graph::RenderGraph, buffers, remap)
    return show_resolved(stdout, graph, buffers, remap)
end

function show_resolved(io::IO, graph::RenderGraph, buffers, remap)
    println(io, "RenderGraph():")
    print(io, "RenderStages:")
    pad = isempty(buffers) ? 0 : 1 + floor(Int, log10(length(buffers)))
    stage_idx_pad = isempty(graph.stages) ? 0 : 1 + floor(Int, log10(length(graph.stages)))
    stage_pad = " "^stage_idx_pad

    for (stage_idx, stage) in enumerate(graph.stages)
        prefix = lpad(string(stage_idx), stage_idx_pad)
        print(io, "\n  $prefix. RenderStage($(stage.name))")

        if !isempty(stage.input_formats)
            print(io, "\n$stage_pad    inputs: ")
            strs = map(eachindex(stage.input_formats)) do i
                k = findfirst(==(i), stage.inputs)
                if haskey(graph.stageio2idx, (stage_idx, -i))
                    conn = string(remap[graph.stageio2idx[(stage_idx, -i)]])
                else
                    conn = " "
                end
                return "[$conn] $k"
            end
            while length(strs) > 0 && startswith(last(strs), "[ ]")
                pop!(strs)
            end
            join(io, strs, ", ")
        end

        if !isempty(stage.output_formats)
            print(io, "\n$stage_pad    outputs: ")
            strs = map(eachindex(stage.output_formats)) do i
                k = findfirst(==(i), stage.outputs)
                if haskey(graph.stageio2idx, (stage_idx, i))
                    conn = string(remap[graph.stageio2idx[(stage_idx, i)]])
                else
                    conn = "#undef"
                end
                return "[$conn] $k"
            end
            while length(strs) > 0 && startswith(last(strs), "[#undef]")
                pop!(strs)
            end
            join(io, strs, ", ")
        end
    end

    println(io, "\nConnection Formats:")
    for (i, c) in enumerate(buffers)
        s = lpad("$i", pad)
        println(io, "  [$s] ", c)
    end

    return
end

function Base.show(io::IO, ::MIME"text/plain", graph::LoweredRenderGraph)
    println(io, "LoweredRenderGraph():")
    print(io, "RenderStages:")
    pad = isempty(graph.formats) ? 0 : 1 + floor(Int, log10(length(graph.formats)))
    stage_idx_pad = isempty(graph.stages) ? 0 : 1 + floor(Int, log10(length(graph.stages)))
    stage_pad = " "^stage_idx_pad

    for (stage_idx, stage) in enumerate(graph.stages)
        prefix = lpad(string(stage_idx), stage_idx_pad)
        print(io, "\n$prefix. RenderStage($(stage.name))")

        if !isempty(stage.inputs)
            print(io, "\n$stage_pad    inputs: ")
            strs = map(idx_name -> "[$(idx_name[2])] $(idx_name[1])", stage.inputs)
            join(io, strs, ", ")
        end

        if !isempty(stage.outputs)
            print(io, "\n$stage_pad    outputs: ")
            strs = map(idx_name -> "[$(idx_name[2])] $(idx_name[1])", stage.outputs)
            join(io, strs, ", ")
        end
    end

    println(io, "\nConnection Formats:")
    for (i, c) in enumerate(graph.formats)
        s = lpad("$i", pad)
        println(io, "  [$s] ", c)
    end

    return
end
