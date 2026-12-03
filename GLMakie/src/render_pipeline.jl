# or maybe Task? Stage?
"""
    GLRenderStage

Represents a task or stage that needs to run when rendering a frame. These
tasks are collected in the RenderGraph.

Each task may implement:
- `run_stage(screen, framebuffer, glscene, stage, parent)`: Run the task. The third
    argument is a GLScene for a scene stage or a Vector of them for a screen stage.
- `destroy!(stage, preserve)`: Clean up the stage. Preserve is a vector of texture ids
    used by framebuffers that should be preserved when destroying a RenderObject.
- `on_resize(stage, width, height)`: Called when the screen resizes. Framebuffers
    and associated buffers are resized externally.

A render stage is constructed from a `Makie.RenderStage` using
`construct(::Val{stage.name}, screen, inputs, parent)`. The `inputs`
are the buffers/textures that feed into this stage according to the render graph.
The `parent` is the `Makie.LoweredStage` which may contain additional settings/uniforms.
A framebuffer gets created for this stage externally, containing the outputs
specified in the render graph stage in the same order and with the same names.

Before `run_stage`, the framebuffer will be bound with all its render targets
active. If `run_stage` represents a stage of the scene render graph, the viewport
and scissor will be set to the size of the scene. Otherwise they will be set to
the size of the framebuffer.
"""
abstract type GLRenderStage end

function run_stage end

function destroy!(stage::T, preserve) where {T <: GLRenderStage}
    @debug "Default destructor of $T"
    hasfield(T, :robj) && destroy!(stage.robj, preserve)
    return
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
    GLRenderPlan(parent::Makie.LoweredRenderGraph)

Stores the executable stages and framebuffers of a lowered render graph.
"""
struct GLRenderPlan
    parent::Makie.LoweredRenderGraph
    stages::Vector{GLRenderStage}
    framebuffers::Vector{GLFramebuffer}
end

GLRenderPlan() = GLRenderPlan(Makie.LoweredRenderGraph(), GLRenderStage[], GLFramebuffer[])
GLRenderPlan(parent::Makie.LoweredRenderGraph) = GLRenderPlan(parent, GLRenderStage[], GLFramebuffer[])

# Allow iteration
function Base.iterate(render_plan::GLRenderPlan, idx = 1)
    idx > length(render_plan) && return nothing
    output = (render_plan.stages[idx], render_plan.framebuffers[idx], render_plan.parent.stages[idx])
    return (output, idx + 1)
end
Base.length(render_plan::GLRenderPlan) = length(render_plan.stages)
Base.eltype(::Type{GLRenderPlan}) = Tuple{GLRenderStage, GLFramebuffer, Makie.LoweredStage}

# render each stage
function render_frame(screen, glscenes::Vector, render_plan::GLRenderPlan, capture = Returns(nothing))
    # Run the screen render plan once per frame.
    # No Scissor, fullscreen viewport
    for (index, (stage, framebuffer, parent)) in enumerate(render_plan)
        require_context(screen.glscreen)

        set_draw_buffers(framebuffer)
        w, h = size(framebuffer)
        glViewport(0, 0, w, h)

        run_stage(screen, framebuffer, glscenes, stage, parent, capture)
        capture(index)
    end
    return
end
run_stage(screen, fb, glscenes, stage, parent, capture) = run_stage(screen, fb, glscenes, stage, parent)

# map framebuffer resize to each stage
# bundled with framebuffer_manager resizes
function Base.resize!(render_plan::GLRenderPlan, w, h)
    for (stage, fb) in render_plan
        on_resize(stage, w, h)
        resize!(fb, w, h)
    end
    return
end

function destroy!(render_plan::GLRenderPlan, preserve)
    # does not manage framebuffers
    destroy!.(render_plan.stages, Ref(preserve))
    empty!(render_plan.stages)
    empty!(render_plan.framebuffers)
    return
end

function replace_buffer!(render_plan::GLRenderPlan, old, new)
    for stage in render_plan.stages
        replace_buffer!(stage, old, new)
    end
    return
end

function Base.show(io::IO, ::MIME"text/plain", render_plan::GLRenderPlan)
    print(io, "$(length(render_plan)) stage GLRenderPlan:")
    for stage in render_plan.stages
        print(io, "\n  ", typeof(stage), "()")
    end
    return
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
    format.mipmap && error("Mipmaps not yet implemented for render graph buffers")

    return Texture(
        context, T, size, minfilter = minfilter, magfilter = magfilter,
        x_repeat = format.repeat[1], y_repeat = format.repeat[2],
        samples = format.samples
    )
end

function set_screen_render_graph!(screen, graph::Makie.RenderGraph)
    ctx = screen.render_context
    render_plan = ctx.screen_render_plan
    lowered_graph = render_plan.parent
    manager = screen.framebuffer_manager
    destroy!(ctx, [tex.id for tex in manager.buffers])
    empty!(lowered_graph.stages)
    empty!(lowered_graph.formats)
    Makie.init_render_graph!(lowered_graph, graph)

    # Generate all the necessary attachments in the order given above so the
    # correct GLFramebuffers can be generated
    destroy!(manager)
    for format in lowered_graph.formats
        push!(manager.buffers, format_to_texture(manager.context, size(manager), format))
    end

    populate_render_stages!(render_plan, screen)

    for glscene in ctx.scenes
        set_scene_render_plan!(glscene.render_plan, screen, glscene.scene.render_graph)
    end
    reinitialize_renderobjects!(screen)

    return
end

function GLRenderPlan(screen, graph::Makie.RenderGraph)
    # figure out mappings of scene proxy stage
    screen_render_graph = screen.render_context.screen_render_plan.parent
    idx = findfirst(stage -> stage.name === :SceneProxy, screen_render_graph.stages)::Int
    input_format_indices = screen_render_graph.stages[idx].inputs
    output_format_indices = screen_render_graph.stages[idx].outputs # name => index array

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
    lowered_graph = Makie.LoweredRenderGraph(screen_render_graph.formats)
    render_plan = GLRenderPlan(lowered_graph)
    set_scene_render_plan!(render_plan, screen, graph)
    return render_plan
end

function set_scene_render_plan!(render_plan::GLRenderPlan, screen, graph)
    screen_render_graph = screen.render_context.screen_render_plan.parent
    idx = findfirst(stage -> stage.name === :SceneProxy, screen_render_graph.stages)::Int
    input_format_indices = screen_render_graph.stages[idx].inputs
    output_format_indices = screen_render_graph.stages[idx].outputs # name => index array
    input_stage = graph.stages[1]
    output_stage = graph.stages[end]

    # extract format -> buffer mapping, availability

    # Only reuse scene scratch buffers. Screen stages can hold buffers live
    # across the SceneProxy without passing them as scene inputs or outputs.
    # TODO: Buffers that are used only before or after the SceneProxy can be
    # reused. So reuse them. (This probably requires extra information in the
    # LoweredRenderGraph. Otherwise we won't know if a buffer is persistent
    # across the SceneProxy or if it can be written to.)
    init = (UInt64(1) << length(screen_render_graph.formats)) - 1
    for stage in screen_render_graph.stages
        for (_, buffer_idx) in Iterators.flatten((stage.inputs, stage.outputs))
            init &= ~(UInt64(1) << (buffer_idx - 1))
        end
    end
    mapping = fill(-1, length(graph.formats))
    Ns = length(graph.stages)

    for (stage_idx, name2idx, ports, sign) in (
            (1, input_stage.outputs, input_format_indices, 1),
            (Ns, output_stage.inputs, output_format_indices, -1),
        )
        for (name, buffer_idx) in ports
            slot = get(name2idx, name, 0)
            format_idx = get(graph.stageio2idx, (stage_idx, sign * slot), 0)
            iszero(format_idx) && continue
            available = screen_render_graph.formats[buffer_idx]
            required = graph.formats[format_idx]
            if required != available
                error("SceneProxy $(sign > 0 ? "output" : "input") buffer $name does not match the scene graph's format requirements.")
            end
            mapping[format_idx] = buffer_idx
        end
    end

    availability = fill(init, Ns - 1)

    # Generate lowered representation. This may add or change buffers that are
    # flagged as available. As a result we may need to replace buffers in the
    # framebuffer manager and in GLRenderPlan steps.
    before = copy(screen_render_graph.formats)
    Makie.init_render_graph!(render_plan.parent, graph, mapping, availability)

    # Update modified buffers, create added buffers
    manager = screen.framebuffer_manager
    for (i, format) in enumerate(screen_render_graph.formats)
        if i > length(before)
            tex = format_to_texture(manager.context, size(manager), format)
            push!(manager.buffers, tex)
        elseif format != before[i]
            new_format = format_to_texture(manager.context, size(manager), format)
            old_buffer = manager.buffers[i]
            replace_buffer!(manager, i, new_format)
            replace_buffer!(screen.render_context, old_buffer, manager.buffers[i]) # repair broken render passes
        end
    end

    populate_render_stages!(render_plan, screen)
    return render_plan
end

function populate_render_stages!(render_plan::GLRenderPlan, screen)
    manager = screen.framebuffer_manager

    lowered_graph = render_plan.parent
    framebuffers = empty!(render_plan.framebuffers) # manager by framebuffer_manager
    stages = render_plan.stages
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
