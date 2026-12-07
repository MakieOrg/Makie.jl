# This defines the RenderStages available in base GLMakie as well as the default
# render graph

"""
    ScreenClearStage()

Stage that represents the screen clearing done at the start of the screen render graph.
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

Acts as a proxy for scene render graphs within the screen render graph.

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
interface with the SceneProxyStage in the screen render graph. I.e. the inputs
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
interface with the SceneProxyStage in the screen render graph. I.e. the outputs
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

@enum FilterOptions begin
    FilterFalse = 0
    FilterTrue = 1
    FilterAny = 2
end

to_filter_option(x::Integer) = FilterOptions(x)
to_filter_option(x::FilterOptions) = x

compare(val::Bool, filter::FilterOptions) = (filter == FilterAny) || (val == Int(filter))
compare(val::Integer, filter::FilterOptions) = (filter == FilterAny) || (val == Int(filter))

"""
    PlotRenderStage([; fxaa, ssao, oit])

Renders plots with depth, color and objectid outputs.

Optionally `fxaa`, `ssao` and `oit` can be set to true or false to filter plots
with the respective `fxaa`, `ssao` and `transparency` attribute values. By
default any value passes. They can also be set to `FilterTrue, FilterFalse` or
`FilterAny`, the later of which explicitly passes any value.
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
    TransparentPlotRenderStage(; transparency = true, transparency_weight_scale = 1000f0)

Renders plots with depth, color_sum, objectid, transmittance outputs.

The weight scale controls how strongly nearby transparent fragments contribute
to the final color.
"""
function TransparentPlotRenderStage(; transparency = true, transparency_weight_scale = 1000.0f0)
    outputs = [
        :depth => BufferFormat(1, BFT.depth24),
        :color_sum => BufferFormat(4, Float16),
        :objectid => BufferFormat(2, UInt32),
        :transmittance => BufferFormat(1, N0f8),
    ]
    return RenderStage(Symbol("OIT Render"); outputs, transparency, transparency_weight_scale)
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
    SSAOStage(; bias = 0.025f0, radius = 0.5f0, blur = 2)

Applies Screen Space Ambient Occlusion to the color buffer using position and
normal inputs.
"""
function SSAOStage(; bias = 0.025f0, radius = 0.5f0, blur = 2, kwargs...)
    inputs = [
        :position => BufferFormat(3, Float32),
        :normal => BufferFormat(3, Float16),
    ]

    N_samples = to_value(get(kwargs, :N_samples, 64))
    lerp_min = to_value(get(kwargs, :lerp_min, 0.1f0))
    lerp_max = to_value(get(kwargs, :lerp_max, 1.0f0))
    kernel = get(kwargs, :kernel) do
        generate_ssao_kernel(N_samples, lerp_min, lerp_max)
    end
    noise = map([(x, y) for x in 1:4, y in 1:4]) do (x, y)
        s, c = sincos(2pi * rand())
        return Vec2f(c, s)
    end

    stage1 = RenderStage(
        :SSAO1, inputs, [:occlusion => BufferFormat(1, N0f8)];
        kernel = to_value(kernel), noise, bias, radius,
    )

    inputs = [
        :occlusion => BufferFormat(1, N0f8),
        :objectid => BufferFormat(2, UInt32),
    ]
    stage2 = RenderStage(:SSAO2, inputs, [:color => BufferFormat()]; blur, kwargs...)

    graph = RenderGraph(stage1, stage2)
    connect!(graph, stage1, 1, stage2, 1)

    return graph
end

"""
    OITStage()

Resolves Order Independent Transparency by blending the color_sum and
transmittance inputs of OIT into the color buffer.
"""
function OITStage(; transparency = true)
    inputs = [:color_sum => BufferFormat(4, Float16), :transmittance => BufferFormat(1, N0f8)]
    outputs = [:color => BufferFormat(4, N0f8)]
    return RenderStage(:OIT, inputs, outputs; transparency = transparency)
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

    graph = RenderGraph(stage1, stage2)
    connect!(graph, stage1, 1, stage2, 1)

    return graph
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


function default_screen_render_graph(; fxaa = true)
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
    default_render_graph(; ssao = false, oit = true, ssao_attributes = (;), oit_attributes = (;))

Sets up the default scene render graph. SSAO and OIT post-processors can be enabled
or disabled with the `ssao` and `oit` kwargs. `ssao_attributes` and `oit_attributes`
are forwarded to the `SSAOStage` and `TransparentPlotRenderStage` respectively, if
they are enabled.
"""
function default_render_graph(; ssao = false, oit = true, ssao_attributes = (;), oit_attributes = (;))
    graph = RenderGraph()

    # Note - order of stages is important!
    # TODO: maybe add insert!()?
    input = push!(graph, InputStage())
    push!(graph, SortStage())
    clear = push!(graph, SceneClearStage())

    if ssao
        render1 = push!(graph, SSAOPlotRenderStage(ssao = true, transparency = false))
        _ssao = push!(graph, SSAOStage(; ssao_attributes...))
    end
    # if we have a dedicated ssao stage, only render non-ssao here
    # if we have a dedicated oit stage, skip transparency = true plots, otherwise include them
    render2 = push!(
        graph, PlotRenderStage(
            ssao = ssao ? FilterFalse : FilterAny,
            transparency = oit ? FilterFalse : FilterAny
        )
    )
    if oit
        render3 = push!(graph, TransparentPlotRenderStage(; oit_attributes...))
        _oit = push!(graph, OITStage())
    end
    # Note for future:
    # For scene clipping, transformation, etc a stage could be added before
    # OutputStage that applies those things. Anything that currently connects
    # to output would connect to it instead, and it would connect to output
    # instead.
    # We could also do blending in that stage to make translucent
    # scene background colors useful
    output = push!(graph, OutputStage())


    if ssao
        connect!(graph, render1, _ssao)
        connect!(graph, render1, output)
        connect!(graph, _ssao, output, :color)
    end
    connect!(graph, clear, output)
    connect!(graph, render2, output)
    if oit
        connect!(graph, render3, _oit)
        connect!(graph, _oit, output, :color)
    end
    connect!(graph, :objectid)
    connect!(graph, :depth)

    # Protect the accumulation buffers from being reused/overwritten/cleared.
    # Is this a must?
    connect!(graph, input, output)

    return graph
end

"""
    minimal_render_graph()

Constructs a minimal scene render graph which includes only scene clearing and plot drawing.
"""
function minimal_render_graph()
    graph = RenderGraph()
    input = push!(graph, InputStage())
    clear = push!(graph, SceneClearStage())
    render = push!(graph, PlotRenderStage())
    output = push!(graph, OutputStage())
    connect!(graph, input, output)
    connect!(graph, clear, output)
    connect!(graph, render, output)
    return graph
end
