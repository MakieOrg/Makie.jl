# This defines the RenderStages available in base GLMakie as well as the default
# render pipeline

"""
    ScreenClearStage()

Stage that represents the screen clearing done at the start of the global render graph.
"""
function ScreenClearStage()
    return RenderStage(
        :ScreenClear,
        outputs = [
            :depth => BufferFormat(1, BFT.depth24),
            :color => BufferFormat(4, N0f8),
            :objectid => BufferFormat(2, UInt32),
        ]
    )
end

"""
    SceneProxyStage([; inputs, outputs])

Acts as a proxy for scene render graphs within the global render graph.

Defines the inputs and outputs each scene render graph may have. By default both
contain an RGBA8 :color, a Vec2{UInt32} :objectid and a depth24 depth buffer.

Also defines how scenes are iterated in the backend.
"""
function SceneProxyStage(;
        inputs = [
            :depth => BufferFormat(1, BFT.depth24),
            :color => BufferFormat(4, N0f8),
            :objectid => BufferFormat(2, UInt32),
        ],
        outputs = [
            :depth => BufferFormat(1, BFT.depth24),
            :color => BufferFormat(4, N0f8),
            :objectid => BufferFormat(2, UInt32),
        ]
    )

    return RenderStage(:SceneProxy, inputs, outputs)
end

"""
    InputStage([inputs])

A Stage that represents the inputs of a RenderGraph.

If no `inputs` are passed they remain empty.

This stage is removed during the lowering process. It's purpose is to act as an
interface with the SceneProxyStage in the global render graph. I.e. the inputs
set here will define which inputs from the SceneProxyStage are forwarded to the
parent RenderGraph
"""
function InputStage(
        outputs = [
            :depth => BufferFormat(1, BFT.depth24),
            :color => BufferFormat(4, N0f8),
            :objectid => BufferFormat(2, UInt32),
        ]
    )
    return RenderStage(:InputStage, outputs = outputs)
end

"""
    OutputStage([outputs])

A Stage that represents the outputs of a RenderGraph.

If no `outputs` are passed, the `OutputStage` adds a default color and
objectid buffer.

This stage is removed during the lowering process. It's purpose is to act as an
interface with the SceneProxyStage in the global render graph. I.e. the outputs
set here will define which outputs from the SceneProxyStage are connected to the
parent RenderGraph.
"""
function OutputStage(
        inputs = [
            :depth => BufferFormat(1, BFT.depth24),
            :color => BufferFormat(4, N0f8),
            :objectid => BufferFormat(2, UInt32),
        ]
    )
    return RenderStage(:OutputStage, inputs = inputs)
end

"""
    SortStage()

Sorts plots based on the z translation of their model matrix.
"""
SortStage() = RenderStage(:ZSort)

"""
    SceneClearStage()

Clears depth and, if `scene.clear = true`, color and picking IDs.
"""
function SceneClearStage()
    return RenderStage(
        :SceneClear,
        outputs = [
            :depth => BufferFormat(1, BFT.depth24), :color => BufferFormat(4, N0f8),
            :objectid => BufferFormat(2, UInt32),
        ]
    )
end

"""
    PlotRenderStage([; fxaa, ssao, oit])

Renders plots with depth, color and objectid outputs.

Optionally `fxaa`, `ssao` and `oit` can be set to true or false to filter plots
with the respective `fxaa`, `ssao` and `transparency` attribute values. By
default any value passes.
"""
function PlotRenderStage(; kwargs...)
    outputs = [
        :depth => BufferFormat(1, BFT.depth24),
        :color => BufferFormat(4, N0f8),
        :objectid => BufferFormat(2, UInt32),
    ]
    return RenderStage(:Render; outputs, kwargs...)
end

"""
    SSAOPlotRenderStage([; fxaa, ssao, oit])

Renders plots with depth, color, objectid, position and normal outputs.

Optionally `fxaa`, `ssao` and `oit` can be set to true or false to filter plots
with the respective `fxaa`, `ssao` and `transparency` attribute values. By
default any value passes.
"""
function SSAOPlotRenderStage(; ssao = true, kwargs...)
    outputs = [
        :depth => BufferFormat(1, BFT.depth24),
        :color => BufferFormat(4, N0f8),
        :objectid => BufferFormat(2, UInt32),
        :position => BufferFormat(3, Float16),
        :normal => BufferFormat(3, Float16),
    ]
    return RenderStage(Symbol("SSAO Render"); outputs, ssao, kwargs...)
end

"""
    TransparentPlotRenderStage([; fxaa, ssao, oit])

Renders plots with depth, color_sum, objectid, transmittance outputs.

Optionally `fxaa`, `ssao` and `oit` can be set to true or false to filter plots
with the respective `fxaa`, `ssao` and `transparency` attribute values. By
default any value passes.
"""
function TransparentPlotRenderStage(; oit = true)
    outputs = [
        :depth => BufferFormat(1, BFT.depth24),
        :color_sum => BufferFormat(4, Float16),
        :objectid => BufferFormat(2, UInt32),
        :transmittance => BufferFormat(1, N0f8),
    ]
    return RenderStage(Symbol("OIT Render"); oit, outputs)
end

# for testing with a consistent kernel we want to be able to generate it from
# a StableRNG
function generate_ssao_kernel(N_samples = 64, lerp_min = 0.1f0, lerp_max = 1.0f0, RNG = Random.default_rng())
    return map(1:N_samples) do i
        n = normalize(Vec3f(2.0f0, 2.0f0, 1.0f0) .* rand(RNG, Vec3f) .- Vec3f(1.0f0, 1.0f0, 0.0f0))
        scale = lerp_min + (lerp_max - lerp_min) * Float32(i / N_samples)^2
        return Vec3f(scale * rand(RNG) * n)
    end
end

"""
    SSAOStage()

Applies Screen Space Ambient Occlusion to the color buffer using a position and
normal inputs.
"""
function SSAOStage(; kwargs...)
    inputs = [
        :position => BufferFormat(3, Float32),
        :normal => BufferFormat(3, Float16),
    ]

    N_samples = get(kwargs, :N_samples, 64)
    lerp_min = get(kwargs, :lerp_min, 0.1f0)
    lerp_max = get(kwargs, :lerp_max, 1.0f0)
    kernel = get(kwargs, :kernel) do
        generate_ssao_kernel(N_samples, lerp_min, lerp_max)
    end
    noise = map([(x, y) for x in 1:4, y in 1:4]) do (x, y)
        s, c = sincos(2pi * rand())
        return Vec2f(c, s)
    end

    stage1 = RenderStage(
        :SSAO1, inputs, [:occlusion => BufferFormat(1, N0f8)];
        N_samples, lerp_min, lerp_max, kernel = kernel, noise = noise,
    )

    inputs = [
        :occlusion => BufferFormat(1, N0f8),
        :objectid => BufferFormat(2, UInt32),
    ]
    stage2 = RenderStage(:SSAO2, inputs, [:color => BufferFormat()]; kwargs...)

    pipeline = RenderGraph(stage1, stage2)
    connect!(pipeline, stage1, 1, stage2, 1)

    return pipeline
end

"""
    OITStage()

Resolves Order Independent Transparency by blending the color_sum and
transmittance inputs of OIT into the color buffer.
"""
function OITStage(; kwargs...)
    inputs = [:color_sum => BufferFormat(4, Float16), :transmittance => BufferFormat(1, N0f8)]
    outputs = [:color => BufferFormat(4, N0f8)]
    return RenderStage(:OIT, inputs, outputs; kwargs...)
end

"""
    FXAAStage()

Applies Fast approximate Anti Aliasing to the color buffer.
"""
function FXAAStage(; kwargs...)
    stage1 = RenderStage(
        :FXAA1,
        [:color => BufferFormat(4, N0f8), :objectid => BufferFormat(2, UInt32)],
        [:color_luma => BufferFormat(4, N0f8)];
        kwargs...
    )

    stage2 = RenderStage(
        :FXAA2,
        [:color_luma => BufferFormat(4, N0f8, minfilter = :linear)],
        [:color => BufferFormat(4, N0f8)];
        kwargs...
    )

    pipeline = RenderGraph(stage1, stage2)
    connect!(pipeline, stage1, 1, stage2, 1)

    return pipeline
end

"""
    DisplayStage()

Displays the color buffer by blitting it to the screen. Also includes the depth
and objectid buffers as inputs for `depthbuffer()` and picking functions.
"""
function DisplayStage()
    return RenderStage(
        :Display,
        inputs = [
            :depth => BufferFormat(1, BFT.depth24),
            :color => BufferFormat(4, N0f8),
            :objectid => BufferFormat(2, UInt32),
        ],
    )
end

"""
    MSAAResolveStage(source_stage)

Resolves multi sampling of all buffers in `source_stage` by blitting them into
single sample buffers. This is required for Multi Sample Anti Aliasing.
"""
function MSAAResolveStage(source_stage::RenderStage)
    # TODO: Should this generate multiple independent stages?
    inputs = Vector{Pair{Symbol, BufferFormat}}(undef, length(source_stage.outputs))
    outputs = Vector{Pair{Symbol, BufferFormat}}(undef, length(source_stage.outputs))
    for (name, idx) in source_stage.outputs
        format = source_stage.output_formats[idx]
        inputs[idx] = name => format
        outputs[idx] = name => BufferFormat(format, samples = 1)
    end

    return RenderStage(:MSAAResolve; inputs, outputs)
end

################################################################################
# Default RenderGraphs
################################################################################


function default_global_render_graph(; fxaa = true)
    graph = RenderGraph()

    clear = push!(graph, ScreenClearStage())
    proxy = push!(graph, SceneProxyStage())
    if fxaa
        _fxaa = push!(graph, FXAAStage(filter_in_shader = true))
    end
    display = push!(graph, DisplayStage())


    connect!(graph, clear, proxy, :color)
    if fxaa
        connect!(graph, clear, _fxaa, :color)
        connect!(graph, proxy, _fxaa, :color)
        connect!(graph, _fxaa, display, :color)
    else
        connect!(graph, clear, display, :color)
        connect!(graph, proxy, display, :color)
    end
    connect!(graph, :objectid)
    connect!(graph, :depth)

    return graph
end


"""
    default_render_graph([; ssao = false, oit = true])

Sets up the default scene render graph. Keyword arguments can be used to turn
on different postprocessing effects.
"""
function default_render_graph(; ssao = false, oit = true)
    pipeline = RenderGraph()

    # Note - order of stages is important!
    # TODO: maybe add insert!()?
    input = push!(pipeline, InputStage())
    push!(pipeline, SortStage())
    clear = push!(pipeline, SceneClearStage())

    if ssao
        render1 = push!(pipeline, SSAOPlotRenderStage(ssao = true, transparency = false))
        _ssao = push!(pipeline, SSAOStage())
        render2 = push!(pipeline, PlotRenderStage(ssao = false, transparency = false))
    else
        render2 = push!(pipeline, PlotRenderStage(transparency = false))
    end
    if oit
        render3 = push!(pipeline, TransparentPlotRenderStage())
        _oit = push!(pipeline, OITStage())
    else
        render3 = push!(pipeline, PlotRenderStage(transparency = true))
    end
    # Note for future:
    # For scene clipping, transformation, etc a stage could be added before
    # OutputStage that applies those things. Anything that currently connects
    # to output would connect to it instead, and it would connect to output
    # instead.
    # We could also do blending in that stage to make translucent
    # scene background colors useful
    output = push!(pipeline, OutputStage())


    if ssao
        connect!(pipeline, render1, _ssao)
        connect!(pipeline, render1, output)
        connect!(pipeline, _ssao, output, :color)
    end
    connect!(pipeline, clear, output)
    connect!(pipeline, render2, output)
    if oit
        connect!(pipeline, render3, _oit)
        connect!(pipeline, _oit, output, :color)
    else
        connect!(pipeline, render3, output, :color)
    end
    connect!(pipeline, :objectid)
    connect!(pipeline, :depth)

    # Protect the accumulation buffers from being reused/overwritten/cleared.
    # Is this a must?
    connect!(pipeline, input, output)

    return pipeline
end

"""
    minimal_render_pipeline()

Constructs a minimal scene render graph which includes only scene clearing and plot drawing.
"""
function minimal_render_pipeline()
    pipeline = RenderGraph()
    input = push!(pipeline, InputStage())
    clear = push!(pipeline, SceneClearStage())
    render = push!(pipeline, PlotRenderStage())
    output = push!(pipeline, OutputStage())
    connect!(pipeline, input, output)
    connect!(pipeline, clear, output)
    connect!(pipeline, render, output)
    return pipeline
end
