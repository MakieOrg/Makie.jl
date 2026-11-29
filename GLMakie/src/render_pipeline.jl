# or maybe Task? Stage?
"""
    GLRenderStage

Represents a task or stage that needs to run when rendering a frame. These
tasks are collected in the RenderGraph.

Each task may implement:
- `prepare_stage(screen, glscene, stage)`: Initialize the task.
- `run_stage(screen, glscenes, stage)`: Run the task.
- `destroy!(stage)`: Cleanup of the object. This defaults to calling `destroy!(stage.robj)`.
- `on_resize(stage, width, height)`: Called when buffer should resize.

Initialization is grouped together and runs before all run stages. If you need
to initialize just before your run, bundle it with the run.

A render stage is constructed from a `Makie.RenderStage` using
`construct(::Val{stage.name}, screen, framebuffer, inputs, parent)`. The `inputs`
are the buffers/textures that feed into this stage according to the render pipeline.
The `parent` is the `Makie.RenderStage` which may contain additional settings/uniforms.
The framebuffer is specifically created for this stage, containing the outputs
specified in the render pipeline in the same order and with the same names.

Optionally, `reconstruct(old_stage, screen, framebuffer, inputs, parent)` can be
used to construct a stage from a previous version. This can be used to avoid a
full destruction and re-creation of a stage when the pipeline gets replaced.
"""
abstract type GLRenderStage end
run_stage(screen, glscenes, ::GLRenderStage) = nothing

function destroy!(stage::T, preserve) where {T <: GLRenderStage}
    @debug "Default destructor of $T"
    hasfield(T, :robj) && destroy!(stage.robj, preserve)
    return
end

function reconstruct(old::T, screen, framebuffer, inputs, parent::Makie.RenderStage) where {T <: GLRenderStage}
    # @debug "reconstruct() not defined for $T, calling construct()"
    destroy!(old)
    return construct(Val(parent.name), screen, framebuffer, inputs, parent)
end

on_resize(::GLRenderStage, w, h) = nothing

# convenience
Broadcast.broadcastable(x::GLRenderStage) = Ref(x)

function replace_buffer!(stage::T, old, new) where {T <: GLRenderStage}
    @debug "Default replace_buffer! of $T"
    if hasfield(T, :robj)
        for (k, v) in stage.robj.uniforms
            if v === old
                stage.robj.uniforms[k] = new
            end
        end
    end
    return
end


"""
    GLRenderGraph(pipeline::Makie.RenderGraph, stages::Vector{GLRenderStage})

Creates a `GLRenderGraph`. The pipeline mostly acts as a collection of stages
which run in sequence when calling `render_frame!(screen, scene, pipeline)`.
"""
struct GLRenderGraph
    parent::Makie.LoweredRenderGraph
    stages::Vector{GLRenderStage}
    framebuffers::Vector{GLFramebuffer}
end

GLRenderGraph() = GLRenderGraph(Makie.LoweredRenderGraph(), GLRenderStage[], GLFramebuffer[])
GLRenderGraph(parent::Makie.LoweredRenderGraph) = GLRenderGraph(parent, GLRenderStage[], GLFramebuffer[])

# Allow iteration
function Base.iterate(pipeline::GLRenderGraph, idx = 1)
    idx > length(pipeline) && return nothing
    return ((pipeline.stages[idx], pipeline.framebuffers[idx]), idx + 1)
end
Base.length(pipeline::GLRenderGraph) = length(pipeline.stages)
Base.eltype(::Type{GLRenderGraph}) = GLRenderStage

# render each stage
function render_frame(screen, glscenes::Vector, pipeline::GLRenderGraph)
    # This is the outer loop of rendering which takes care of global tasks.
    # No Scissor, fullscreen viewport
    for (stage, framebuffer) in pipeline
        require_context(screen.glscreen)

        set_draw_buffers(framebuffer)
        w, h = size(framebuffer)
        glViewport(0, 0, w, h)

        run_stage(screen, framebuffer, glscenes, stage)
    end
    return
end

# map framebuffer resize to each stage
# bundled with framebuffer_manager resizes
function Base.resize!(pipeline::GLRenderGraph, w, h)
    for (stage, fb) in pipeline
        on_resize(stage, w, h)
        resize!(fb, w, h)
    end
    return
end

function destroy!(pipeline::GLRenderGraph, preserve)
    # does not manage framebuffers
    destroy!.(pipeline.stages, Ref(preserve))
    empty!(pipeline.stages)
    return
end

function replace_buffer!(pipeline::GLRenderGraph, old, new)
    for stage in pipeline.stages
        replace_buffer!(stage, old, new)
    end
    return
end

function Base.show(io::IO, ::MIME"text/plain", pipeline::GLRenderGraph)
    print(io, "GLRenderGraph(", length(pipeline.stages), " stages)")
end

################################################################################
# Pipeline creation/lowering
################################################################################

Makie.@noconstprop function format_to_texture(context, size, format::Makie.BufferFormat)
    return format_to_texture(context, size, Makie.format_to_type(format), format)
end

Makie.@noconstprop function format_to_texture(context, size, T::Type, format::Makie.BufferFormat)
    to_internalformat(::Type{<:Makie.BFT.Depth{16}}) = GL_DEPTH_COMPONENT16
    to_internalformat(::Type{<:Makie.BFT.Depth{24}}) = GL_DEPTH_COMPONENT24
    to_internalformat(::Type{<:Makie.BFT.Depth{32}}) = GL_DEPTH_COMPONENT32F

    is_depth_buffer = Makie.is_depth_format(format)
    is_stencil_buffer = Makie.is_stencil_format(format)
    is_depth_stencil_buffer = Makie.is_depth_stencil_format(format)

    if is_depth_buffer || is_stencil_buffer || is_depth_stencil_buffer
        # if is_depth_stencil_buffer
        #     # TODO: allow 32-8 depth stencil
        #     T === Makie.BFT.Depth24Stencil8 || error("$T not supported as a depth stencil buffer type.")
        #     return Texture(
        #         context, Ptr{GLAbstraction.DepthStencil_24_8}(C_NULL), size,
        #         minfilter = :nearest, x_repeat = :clamp_to_edge,
        #         internalformat = GL_DEPTH24_STENCIL8,
        #         format = GL_DEPTH_STENCIL, samples = format.samples
        #     )
        # elseif is_depth_buffer
        #     T === Nothing && error("Buffer element type is invalid.")
        #     return Texture(
        #         context, Ptr{Float32}(C_NULL), size,
        #         minfilter = :nearest, x_repeat = :clamp_to_edge,
        #         format = GL_DEPTH_COMPONENT, internalformat = to_internalformat(T),
        #         samples = format.samples
        #     )
        # else
        #     # untested
        #     T === Nothing && error("Buffer element type is invalid.")
        #     return Texture(
        #         context, T, size,
        #         minfilter = :nearest, x_repeat = :clamp_to_edge,
        #         format = GL_STENCIL, samples = format.samples
        #     )
        # end
        return Texture(
            context, Ptr{GLAbstraction.DepthStencil_24_8}(C_NULL), size,
            minfilter = :nearest, x_repeat = :clamp_to_edge,
            internalformat = GL_DEPTH24_STENCIL8,
            format = GL_DEPTH_STENCIL, samples = format.samples
        )
    end

    is_float_format = eltype(T) == N0f8 || eltype(T) <: AbstractFloat
    default_filter = ifelse(is_float_format, :linear, :nearest)
    minfilter = ifelse(format.minfilter === :any, ifelse(format.mipmap, :linear_mipmap_linear, default_filter), format.minfilter)
    magfilter = ifelse(format.magfilter === :any, default_filter, format.magfilter)

    if !is_float_format && (format.mipmap || minfilter != :nearest || magfilter != :nearest)
        error("Cannot use :linear interpolation or mipmaps with non float buffers.")
    end

    # TODO: Figure out what we need to do for mipmaps. Do we need to call
    #       glGenerateMipmap before every stage using the buffer? Should
    #       Stages do that? Do we need anything extra for setup?
    format.mipmap && error("Mipmaps not yet implemented for Pipeline buffers")

    return Texture(
        context, T, size, minfilter = minfilter, magfilter = magfilter,
        x_repeat = format.repeat[1], y_repeat = format.repeat[2],
        samples = format.samples
    )
end

function set_render_pipeline!(screen, graph::Makie.RenderGraph)
    ctx = screen.render_context
    pipeline = ctx.render_pipeline
    lowered_graph = pipeline.parent
    must_recreate_scene_buffers = false

    # (re)create the lowered representation which optimizes buffer reuse
    if !isempty(lowered_graph.stages) || !isempty(lowered_graph.formats)
        empty!(lowered_graph.stages)
        empty!(lowered_graph.formats) # this affects lowered graphs from scenes
        must_recreate_scene_buffers = true
    end
    Makie.init_render_graph!(lowered_graph, graph)

    # Generate all the necessary attachments in the order given above so the
    # correct GLFramebuffers can be generated
    manager = screen.framebuffer_manager
    destroy!(manager)
    for format in lowered_graph.formats
        push!(manager.buffers, format_to_texture(manager.context, size(manager), format))
    end

    populate_render_stages!(pipeline, screen)

    if must_recreate_scene_buffers
        preserve = [x.id for x in manager.buffers]
        for glscene in screen.render_context.scenes
            destroy!(glscene.render_pipeline, preserve)
            set_scene_render_pipeline!(glscene.render_pipeline, screen, glscene.scene.render_graph)
        end
    end

    return
end

function GLRenderGraph(screen, graph::Makie.RenderGraph)
    # figure out mappings of scene proxy stage
    global_graph = screen.render_context.render_pipeline.parent
    idx = findfirst(stage -> stage.name === :SceneProxy, global_graph.stages)::Int
    input_format_indices = global_graph.stages[idx].inputs
    output_format_indices = global_graph.stages[idx].outputs # name => index array

    # Validation
    input_stage = graph.stages[1]
    input_stage.name === :InputStage || error("Scene render graph must start with an `InputStage")
    output_stage = graph.stages[end]
    output_stage.name === :OutputStage || error("Scene render graph must end with an `OutputStage")

    isempty(input_stage.inputs) || error("The InputStage must only contain outputs (which act as inputs for later stages).")
    for (name, idx) in input_stage.outputs
        any(x -> x[1] === name, input_format_indices) || error("InputStage $name does not correspond to an input of the SceneProxyStage.")
    end
    isempty(output_stage.outputs) || error("The OutputStage must only contain inputs (which act as outputs of earlier stages).")
    for (name, idx) in output_stage.inputs
        any(x -> x[1] === name, output_format_indices) || error("InputStage $name does not correspond to an input of the SceneProxyStage.")
    end

    # extract format -> buffer mapping, availability
    lowered_graph = Makie.LoweredRenderGraph(global_graph.formats)
    pipeline = GLRenderGraph(lowered_graph)
    set_scene_render_pipeline!(pipeline, screen, graph)
    return pipeline
end

function set_scene_render_pipeline!(pipeline::GLRenderGraph, screen, graph)
    global_graph = screen.render_context.render_pipeline.parent
    idx = findfirst(stage -> stage.name === :SceneProxy, global_graph.stages)::Int
    input_format_indices = global_graph.stages[idx].inputs
    output_format_indices = global_graph.stages[idx].outputs # name => index array
    input_stage = graph.stages[1]
    output_stage = graph.stages[end]

    # extract format -> buffer mapping, availability

    # Every buffer is available (bit 1) except the ones we remap here
    init = UInt64(2^length(global_graph.formats) - 1)
    mapping = fill(-1, length(graph.formats))
    Ns = length(graph.stages)

    for (name, buffer_idx) in input_format_indices
        if haskey(input_stage.outputs, name)
            idx = input_stage.outputs[name]
            if haskey(graph.stageio2idx, (1, idx))
                format_idx = graph.stageio2idx[(1, idx)]
                if graph.formats[format_idx] != global_graph.formats[buffer_idx]
                    error("InputStage $name format must be the same as the SceneProxyStages $name format. ($(graph.formats[format_idx]) != $(global_graph.formats[buffer_idx]))")
                end
                mapping[format_idx] = buffer_idx
                init = init & ~(UInt64(1) << (buffer_idx - 1))
            end
        end
    end

    for (name, buffer_idx) in output_format_indices
        if haskey(output_stage.inputs, name)
            idx = output_stage.inputs[name]
            if haskey(graph.stageio2idx, (Ns, -idx))
                format_idx = graph.stageio2idx[(Ns, -idx)]
                if graph.formats[format_idx] != global_graph.formats[buffer_idx]
                    error("OutputStage $name format must be the same as the SceneProxyStages $name format. ($(graph.formats[format_idx]) != $(global_graph.formats[buffer_idx]))")
                end
                mapping[format_idx] = buffer_idx
                init = init & ~(UInt64(1) << (buffer_idx - 1))
            end
        end
    end

    availability = fill(init, Ns - 1)

    # Generate lowered representation. This may add or change buffers that are
    # flagged as available. As a result we may need to add framebuffers. Since
    # a buffer can only change by getting bigger, we can do a simple checksum
    # to check if we need to update the framebuffer.
    before = Makie.format_complexity.(global_graph.formats)
    Makie.init_render_graph!(pipeline.parent, graph, mapping, availability)

    # Update modified buffers, create added buffers
    manager = screen.framebuffer_manager
    for (i, format) in enumerate(global_graph.formats)
        if i > length(before)
            tex = format_to_texture(manager.context, size(manager), format)
            push!(manager.buffers, tex)
        elseif Makie.format_complexity(format) != before[i]
            new_format = format_to_texture(manager.context, size(manager), format)
            old_buffer = manager.buffers[i]
            replace_buffer!(manager, i, new_format)
            replace_buffer!(screen.render_context, old_buffer, manager.buffers[i]) # repair broken render passes
        end
    end

    populate_render_stages!(pipeline, screen)
    return pipeline
end

function populate_render_stages!(pipeline::GLRenderGraph, screen)
    manager = screen.framebuffer_manager

    lowered_graph = pipeline.parent
    framebuffers = empty!(pipeline.framebuffers) # manager by framebuffer_manager
    stages = pipeline.stages
    destroy!.(stages, Ref([x.id for x in screen.framebuffer_manager.buffers]))
    empty!(stages)

    for stage in lowered_graph.stages
        pass = construct(Val(stage.name), screen, stage)
        framebuffer = generate_framebuffer(manager, stage.outputs)
        push!(stages, pass)
        push!(framebuffers, framebuffer)
    end

    return stages
end


function construct(name::Val, screen, stage)
    manager = screen.framebuffer_manager
    inputs = collect_buffers(manager, stage.inputs)
    return construct(name, screen, inputs, stage)
end

function reconstruct(name::Val, screen, stage)
    manager = screen.framebuffer_manager
    inputs = collect_buffers(manager, stage.inputs)
    return reconstruct(name, screen, inputs, stage)
end

"""
    collect_buffer(manager::FramebufferManager, sources)

This function is used to collect all the buffers listed in the `stage.inputs` or
`stage.outputs` of a `stage::Makie.LoweredStage`. They are returned in a
`Dict{Symbol, Any}` mapping the input/output name to the respective buffer.

To get an individual buffer `get_buffer(manager, stages.inputs[1][1])` can be used.
"""
function collect_buffers(manager::FramebufferManager, sources::Vector{Pair{Symbol, Int64}})
    d = Dict{Symbol, Any}()
    for (name, idx) in sources
        d[Symbol(name, :_buffer)] = get_buffer(manager, idx)
    end
    return d
end
