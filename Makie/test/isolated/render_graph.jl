using Makie
using Makie: BufferFormat, N0f8, is_compatible, BFT
using Makie: RenderStage, get_input_format, get_output_format
using Makie: RenderGraph, connect!
using Makie: generate_buffers, default_render_graph

@testset "Render graph stage lookup and postprocessors" begin
    empty_graph = RenderGraph()
    @test_throws KeyError empty_graph[:SSAO1]
    duplicate = RenderStage(:Duplicate)
    push!(empty_graph, duplicate, duplicate)
    @test_throws ArgumentError empty_graph[:Duplicate]

    @test Scene().render_graph[Symbol("OIT Render")].attributes[:transparency_weight_scale] == 1000.0f0
    @test_throws KeyError Scene().render_graph[:SSAO1]

    scene = Scene()
    @test getfield(scene, :render_graph, :acquire) isa Makie.SceneRenderGraphDefaults
    @test scene.render_graph === scene.render_graph
    @test scene.render_graph !== Scene().render_graph

    with_theme(ssao = true, oit = false) do
        scene = Scene()
        @test scene.render_graph[:SSAO1].attributes[:radius] == 0.5f0
        @test Scene(scene).render_graph[:SSAO2].attributes[:blur] == 2
        @test_throws KeyError scene.render_graph[:OIT]

        graph = default_render_graph(ssao = false, oit = true)
        scene = Scene(; render_graph = graph)
        @test scene.render_graph === graph
        nothing
    end

    with_theme(
        ssao = true,
        ssao_attributes = (; radius = 4.0f0, blur = 3, N_samples = 8),
        oit_attributes = (; transparency_weight_scale = 250.0f0)
    ) do
        scene = Scene()
        graph = scene.render_graph
        @test graph[:SSAO1][:bias] == 0.025f0
        @test graph[:SSAO1][:radius] == 4.0f0
        @test length(graph[:SSAO1][:kernel]) == 8
        @test graph[:SSAO2][:blur] == 3
        @test Scene(scene).render_graph[Symbol("OIT Render")][:transparency_weight_scale] == 250.0f0

        custom = default_render_graph(; ssao = true)
        @test Scene(; render_graph = custom).render_graph === custom
        @test custom[:SSAO1][:radius] == 0.5f0
        @test custom[:SSAO2][:blur] == 2
        @test custom[Symbol("OIT Render")][:transparency_weight_scale] == 1000.0f0
        nothing
    end
end


@testset "BufferFormat" begin
    @testset "Constructors" begin
        f = BufferFormat()
        @test f.dims == 4
        @test f.type == BFT.float8
        @test f.minfilter == :any
        @test f.magfilter == :any
        @test f.repeat == (:clamp_to_edge, :clamp_to_edge)
        @test f.mipmap == false
        @test f.samples == 1

        f = BufferFormat(
            1, Float16, minfilter = :linear, magfilter = :nearest,
            mipmap = true, repeat = :repeat, samples = 4
        )
        @test f.dims == 1
        @test f.type == BFT.float16
        @test f.minfilter == :linear
        @test f.magfilter == :nearest
        @test f.repeat == (:repeat, :repeat)
        @test f.mipmap == true
        @test f.samples == 4
    end

    stencil_types = (BFT.stencil, BFT.depth24_stencil, BFT.depth32_stencil)
    depth_types = (BFT.depth16, BFT.depth24, BFT.depth32, BFT.depth24_stencil, BFT.depth32_stencil)
    types = [
        (N0f8, Float16, Float32),
        (Int8, Int16, Int32),
        (UInt8, UInt16, UInt32),
        depth_types,
    ]

    groups = [[BufferFormat(rand(1:4), T) for T in types[i]] for i in 1:3]
    # more than 1D makes no sense for these
    for i in 4:length(types)
        push!(groups, [BufferFormat(1, T) for T in types[i]])
    end
    stencil_group = [BufferFormat(1, T) for T in stencil_types]

    @testset "is_compatible" begin
        # All types that should or should not be compatible
        for i in eachindex(groups), j in eachindex(groups)
            for a in groups[i], b in groups[j]
                @test (i == j) == is_compatible(a, b)
                @test (i == j) == is_compatible(b, a)
            end
        end

        for i in 1:3
            for a in groups[i], b in stencil_group
                @test !is_compatible(a, b)
                @test !is_compatible(b, a)
            end
        end
        for a in groups[end][1:3]
            b = BufferFormat(1, BFT.stencil)
            @test !is_compatible(a, b)
            @test !is_compatible(b, a)
        end

        for a in stencil_group, b in stencil_group
            @test is_compatible(a, b)
            @test is_compatible(b, a)
        end

        # extras
        @test is_compatible(BufferFormat(mipmap = true), BufferFormat(mipmap = false))
        @test !is_compatible(BufferFormat(samples = 1), BufferFormat(samples = 4))

        @test is_compatible(BufferFormat(repeat = :repeat), BufferFormat(repeat = :repeat))
        @test !is_compatible(BufferFormat(repeat = :repeat), BufferFormat(repeat = :clamp_to_egde))

        @test is_compatible(BufferFormat(minfilter = :any), BufferFormat(minfilter = :any))
        @test is_compatible(BufferFormat(minfilter = :any), BufferFormat(minfilter = :linear))
        @test is_compatible(BufferFormat(minfilter = :linear), BufferFormat(minfilter = :linear))
        @test !is_compatible(BufferFormat(minfilter = :nearest), BufferFormat(minfilter = :linear))

        @test is_compatible(BufferFormat(magfilter = :any), BufferFormat(magfilter = :any))
        @test is_compatible(BufferFormat(magfilter = :any), BufferFormat(magfilter = :linear))
        @test is_compatible(BufferFormat(magfilter = :linear), BufferFormat(magfilter = :linear))
        @test !is_compatible(BufferFormat(magfilter = :nearest), BufferFormat(magfilter = :linear))

        @test is_compatible(BufferFormat(2, Int8, minfilter = :any, magfilter = :linear), BufferFormat(1, Int32, minfilter = :nearest))
    end

    @testset "BufferFormat merging" begin
        for i in 1:3, j in 1:3
            for m in 1:3, n in 1:3
                a = groups[i][m]
                b = groups[j][n]
                if i == j
                    expected = BufferFormat(max(a.dims, b.dims), types[i][max(m, n)])
                    @test BufferFormat(a, b) == expected
                    @test BufferFormat(b, a) == expected
                else
                    @test_throws ErrorException BufferFormat(a, b)
                    @test_throws ErrorException BufferFormat(b, a)
                end
            end
        end

        # No merging base type with stencil or depth types
        for i in 1:3
            # base types - stencil types
            for a in groups[i], b in stencil_group
                @test_throws ErrorException BufferFormat(a, b)
                @test_throws ErrorException BufferFormat(b, a)
            end
            # base types - depth types
            for a in groups[i], b in groups[end]
                @test_throws ErrorException BufferFormat(a, b)
                @test_throws ErrorException BufferFormat(b, a)
            end
        end
        # depth types - stencil types
        for a in groups[end][1:3]
            b = stencil_group[1]
            @test_throws ErrorException BufferFormat(a, b)
            @test_throws ErrorException BufferFormat(b, a)
        end

        # stencil is allowed to become depth_stencil
        for (m, a) in enumerate(stencil_group), (n, b) in enumerate(stencil_group)
            expected = BufferFormat(1, stencil_types[max(m, n)])
            @test BufferFormat(a, b) == expected
            @test BufferFormat(b, a) == expected
        end

        # depth is allowed to become depth_stencil (right types win)
        depth_types = [
            (BFT.depth16, BFT.depth24, BFT.depth24_stencil),
            (BFT.depth16, BFT.depth24, BFT.depth32, BFT.depth32_stencil),
            (BFT.depth24_stencil, BFT.depth32_stencil),
        ]
        depth_groups = [[BufferFormat(1, T) for T in group] for group in depth_types]

        for (i, group) in enumerate(depth_groups)
            for (m, a) in enumerate(group), (n, b) in enumerate(group)
                expected = BufferFormat(1, depth_types[i][max(m, n)])
                @test BufferFormat(a, b) == expected
                @test BufferFormat(b, a) == expected
            end
        end

        a = BufferFormat(minfilter = :any, magfilter = :any, mipmap = false)
        b = BufferFormat(minfilter = :linear, magfilter = :nearest, mipmap = true)
        B = BufferFormat(a, b)
        @test B.minfilter == :linear
        @test B.magfilter == :nearest
        @test B.mipmap

        B = BufferFormat(b, a)
        @test B.minfilter == :linear
        @test B.magfilter == :nearest
        @test B.mipmap

        a = BufferFormat(minfilter = :nearest, magfilter = :linear, mipmap = true, repeat = :repeat)
        b = BufferFormat(minfilter = :nearest, magfilter = :linear, mipmap = true, repeat = :repeat)
        B = BufferFormat(a, b)
        @test B.minfilter == :nearest
        @test B.magfilter == :linear
        @test B.mipmap
        @test B.repeat == (:repeat, :repeat)

        @test_throws ErrorException BufferFormat(BufferFormat(repeat = :a), BufferFormat(repeat = :b))
        @test_throws ErrorException BufferFormat(BufferFormat(minfilter = :a), BufferFormat(minfilter = :b))
        @test_throws ErrorException BufferFormat(BufferFormat(magfilter = :a), BufferFormat(magfilter = :b))
    end
end

@testset "RenderGraph Nodes" begin

    @testset "Consistent stage sample counts" begin
        stage(counts) = RenderStage(
            :samples; outputs = [Symbol(:buffer_, i) => BufferFormat(samples = n) for (i, n) in enumerate(counts)]
        )
        for counts in ((), (1,), (2,), (4,), (8,), (1, 1), (4, 4), (4, 4, 4))
            @test Makie.validate_render_graph(RenderGraph(stage(counts))) === nothing
        end
        for counts in ((1, 4), (4, 1), (4, 4, 8), (2, 4, 2))
            @test_throws ErrorException Makie.validate_render_graph(RenderGraph(stage(counts)))
        end
    end

    @testset "RenderStage" begin
        @test_throws MethodError RenderStage()
        @test RenderStage(:name) == RenderStage("name")
        stage = RenderStage(:test)
        @test stage.name == :test
        @test stage.inputs == Dict{Symbol, Int}()
        @test stage.outputs == Dict{Symbol, Int}()
        @test stage.input_formats == BufferFormat[]
        @test stage.output_formats == BufferFormat[]
        @test stage.attributes == Dict{Symbol, Any}()

        stage = RenderStage(
            :test,
            inputs = [:a => BufferFormat(), :b => BufferFormat(2)],
            outputs = [:c => BufferFormat(1, Int8)],
            attr = 17.0f0, samples = 4
        )
        @test stage.name == :test
        @test stage.inputs == Dict(:a => 1, :b => 2)
        @test stage.outputs == Dict(:c => 1)
        @test stage.input_formats == [BufferFormat(), BufferFormat(2)]
        @test stage.output_formats == [BufferFormat(1, Int8, samples = 4)]
        @test stage.attributes == Dict{Symbol, Any}(:attr => 17.0f0)

        @test get_input_format(stage, :a) == stage.input_formats[stage.inputs[:a]]
        @test get_output_format(stage, :c) == stage.output_formats[stage.outputs[:c]]
    end
end

function check_lowered_representation(graph, buffers, mapping, availability)
    # lowered representation applies the mapping so that backends don't
    # have to deal with it
    lp = Makie.LoweredRenderGraph(graph)
    @test lp.formats == buffers
    @test length(lp.stages) == length(graph.stages)

    for (stage_idx, old_stage) in enumerate(graph.stages)
        new_stage = lp.stages[stage_idx]

        # Every input and output that is connected should continue to exist
        # in the lowered graph. It is connected if it has a format in
        # `graph.formats` associated to it via `graph.stageio2idx`
        input_names = first.(
            sort!(
                filter!(collect(pairs(old_stage.inputs))) do (name, idx)
                    haskey(graph.stageio2idx, (stage_idx, -idx))
                end, by = last
            )
        )

        @test length(input_names) == length(new_stage.inputs)

        for (j, (name, new_idx)) in enumerate(new_stage.inputs)
            # `graph.stageio2idx[(stage_idx, -j)]` is the index into the
            # unoptimized `graph.formats`. `mapping` converts that to an
            # index into the optimized `buffers`, which mirrors the index
            # in the lowered graph pointing into `lp.formats`
            @test new_idx == mapping[graph.stageio2idx[(stage_idx, -j)]]
            @test name == input_names[j]
        end

        output_names = first.(
            sort!(
                filter!(collect(pairs(old_stage.outputs))) do (name, idx)
                    haskey(graph.stageio2idx, (stage_idx, idx))
                end, by = last
            )
        )

        @test length(output_names) == length(new_stage.outputs)

        for (j, (name, new_idx)) in enumerate(new_stage.outputs)
            @test new_idx == mapping[graph.stageio2idx[(stage_idx, j)]]
            @test name == output_names[j]
        end
    end
    return
end

function blocked(remap, blocked_buffer_idxs...)
    mask = typemax(UInt64)
    for i in blocked_buffer_idxs
        mask = mask & ~(UInt64(1) << (remap[i] - 1))
    end
    return mask
end

@testset "RenderGraph & Connections" begin
    graph = RenderGraph()

    @test isempty(graph.stages)
    @test isempty(graph.stageio2idx)
    @test isempty(graph.formats)

    stage1 = RenderStage(:stage1, outputs = [:a => BufferFormat(), :b => BufferFormat(2)])
    stage2 = RenderStage(
        :stage2,
        inputs = [:b => BufferFormat(2)],
        outputs = [:c => BufferFormat(1, Int16)],
        attr = 17.0f0
    )
    stage3 = RenderStage(:stage3, inputs = [:b => BufferFormat(4, Float16), :c => BufferFormat(2, Int8)])
    stage4 = RenderStage(:stage4, inputs = [:x => BufferFormat()], outputs = [:y => BufferFormat()])
    stage5 = RenderStage(:stage5, inputs = [:z => BufferFormat()])

    push!(graph, stage1)
    push!(graph, stage2)
    push!(graph, stage3)
    push!(graph, stage4)
    push!(graph, stage5)

    @test all(graph.stages .== [stage1, stage2, stage3, stage4, stage5])
    @test isempty(graph.stageio2idx)
    @test isempty(graph.formats)

    for _ in 1:2 # also verify that double-connect doesn't ruin things
        connect!(graph, stage1, stage2)

        @test length(graph.formats) == 1
        @test length(graph.stageio2idx) == 2
        @test graph.formats[end] == BufferFormat(2)
        @test graph.stageio2idx[(1, 2)] == 1
        @test graph.stageio2idx[(2, -1)] == 1
    end

    connect!(graph, stage2, stage3, :c)

    @test length(graph.formats) == 2
    @test length(graph.stageio2idx) == 4
    @test graph.formats[end] == BufferFormat(2, Int16)
    @test graph.stageio2idx[(2, 1)] == 2
    @test graph.stageio2idx[(3, -2)] == 2

    connect!(graph, stage1, stage3, :b)

    @test length(graph.formats) == 2
    @test length(graph.stageio2idx) == 5
    @test graph.formats[graph.stageio2idx[(1, 2)]] == BufferFormat(4, Float16)
    @test graph.stageio2idx[(1, 2)] == 1
    @test graph.stageio2idx[(2, -1)] == 1
    @test graph.stageio2idx[(3, -1)] == 1

    # RenderStage 1 incomplete - if output 2 is connected all previous outputs must be connected too
    @test_throws Exception generate_buffers(graph)

    connect!(graph, stage1, :a, stage4, :x)

    @test length(graph.formats) == 3
    @test length(graph.stageio2idx) == 7
    @test graph.formats[end] == BufferFormat()
    @test graph.stageio2idx[(1, 1)] == 3
    @test graph.stageio2idx[(4, -1)] == 3

    connect!(graph, stage4, :y, stage5, :z)

    @test length(graph.formats) == 4
    @test length(graph.stageio2idx) == 9
    @test graph.formats[end] == BufferFormat()
    @test graph.stageio2idx[(4, 1)] == 4
    @test graph.stageio2idx[(5, -1)] == 4

    #=
        1       2       3    4      5  (stages)
        a -----------------> x ---> z  (inputs outputs)
        b -+----------> b
           '-> b c ---> c
        =#
    buffers, remap, availability = generate_buffers(graph)
    @test length(buffers) == 3 # 3 buffer textures are needed for transfers
    @test length(remap) == 4 # 4 connections map to them
    @test buffers[remap[1]] == graph.formats[1]
    @test buffers[remap[2]] == graph.formats[2]
    @test buffers[remap[3]] == graph.formats[3]
    # reuse from (4 x --> 5 z):
    # (1 a --> 4 x)     not yet available for reuse
    # (1 b --> 2 b, 3b) available, upgrades
    # (2 c --> 3 c)     not allowed, incompatible types (int16)
    @test buffers[remap[4]] == graph.formats[1]

    # between 1 -> 2: 1, 3 in use, 2 blocked by next transition
    @test availability[1] == blocked(remap, 1, 2, 3)
    @test availability[2] == blocked(remap, 1, 2, 3)
    @test availability[3] == blocked(remap, 1, 2, 3, 4)
    @test availability[4] == blocked(remap, 3, 4)

    # text connecting two nodes that each have connections
    connect!(graph, stage1, :b, stage5, :z)

    @test length(graph.formats) == 3
    @test length(graph.stageio2idx) == 9
    @test graph.formats == [BufferFormat(4, Float16), BufferFormat(2, Int16), BufferFormat(4, N0f8)]
    for (k, v) in [(3, -1) => 1, (1, 2) => 1, (1, 1) => 3, (4, -1) => 3, (5, -1) => 1, (4, 1) => 1, (2, -1) => 1, (2, 1) => 2, (3, -2) => 2]
        @test graph.stageio2idx[k] == v
    end

    buffers, remap, availability = generate_buffers(graph)
    @test length(buffers) == 3
    @test length(remap) == 3
    @test buffers[remap[1]] == graph.formats[1]
    @test buffers[remap[2]] == graph.formats[2]
    @test buffers[remap[3]] == graph.formats[3]

    @test availability[1] == blocked(remap, 1, 2, 3)
    @test availability[2] == blocked(remap, 1, 2, 3)
    @test availability[3] == blocked(remap, 1, 2, 3)
    @test availability[4] == blocked(remap, 1, 3)

    check_lowered_representation(graph, buffers, remap, availability)
end

function build_pipeline(connections...)
    names = [Symbol(:stage, i) for i in 1:length(connections)+1]
    return build_pipeline(names, connections...)
end

function build_pipeline(names::Union{Makie.Automatic, Vector{Symbol}} = Makie.automatic, connections...; connect_globally = false)
    @assert length(names) == length(connections) + 1 "Must have one more name than connections. ($(length(names)) != $(length(connections) + 1))"
    graph = RenderGraph()

    stages = [Makie.RenderStage(names[1], outputs = first(connections))]
    for i in 2:length(connections)
        stage = Makie.RenderStage(
            names[i],
            inputs = connections[i - 1], outputs = connections[i]
        )
        push!(stages, stage)
    end
    push!(stages, Makie.RenderStage(names[end], inputs = last(connections)))
    push!(graph, stages...)

    if connect_globally
        Ns = length(graph.stages)
        for i in 1:(Ns - 1)
            stage1 = graph.stages[i]
            for j in (i + 1):Ns
                stage2 = graph.stages[j]
                connect!(graph, stage1, stage2)
            end
        end
    else
        for i in eachindex(connections)
            connect!(graph, stages[i], stages[i + 1])
        end
    end

    return graph
end

@testset "RenderGraph resolution" begin
    @testset "Consecutive passes use distinct input and output buffers" begin
        graph = RenderGraph()
        color = [:color => BufferFormat(4, N0f8)]
        source = push!(graph, RenderStage(:Source; outputs = color))
        for name in (:First, :Second, :Third)
            target = push!(graph, RenderStage(name; inputs = color, outputs = color))
            connect!(graph, source, target, :color)
            source = target
        end
        sink = push!(graph, RenderStage(:Sink; inputs = color))
        connect!(graph, source, sink, :color)
        lowered = Makie.LoweredRenderGraph(graph)
        @test length(lowered.formats) == 2
        @test all(stage -> only(stage.inputs).second != only(stage.outputs).second, lowered.stages[2:4])
    end

    @testset "sanity checks" begin
        # Nothing to generate in an empty graph
        graph = RenderGraph()
        buffers, mapping, availability = generate_buffers(graph)
        @test isempty(buffers)
        @test isempty(mapping)
        @test isempty(availability)

        # no connections means no buffer usage
        push!(graph, Makie.PlotRenderStage())
        push!(graph, Makie.DisplayStage())
        buffers, mapping, availability = generate_buffers(graph)
        @test isempty(buffers)
        @test isempty(mapping)
        @test only(availability) == typemax(UInt64)

        # direct connection between two stages without any type changes or reuse
        graph = RenderGraph()
        render = push!(graph, Makie.PlotRenderStage())
        display = push!(graph, Makie.DisplayStage())
        connect!(graph, render, display)
        buffers, mapping, availability = generate_buffers(graph)
        @test length(buffers) == 3
        @test length(mapping) == 3
        @test length(availability) == 1

        @test buffers[mapping[graph.stageio2idx[(1, 1)]]] == Makie.get_output_format(render, :depth)
        @test buffers[mapping[graph.stageio2idx[(1, 2)]]] == Makie.get_output_format(render, :color)
        @test buffers[mapping[graph.stageio2idx[(1, 3)]]] == Makie.get_output_format(render, :objectid)
        @test buffers[mapping[graph.stageio2idx[(2, -1)]]] == Makie.get_input_format(display, :depth)
        @test buffers[mapping[graph.stageio2idx[(2, -2)]]] == Makie.get_input_format(display, :color)
        @test buffers[mapping[graph.stageio2idx[(2, -3)]]] == Makie.get_input_format(display, :objectid)

        @test availability[1] == blocked(mapping, 1, 2, 3)

        check_lowered_representation(graph, buffers, mapping, availability)
    end

    @testset "Verify complete-output-usage check" begin
        graph = RenderGraph()
        stage1 = Makie.RenderStage(
            :first,
            outputs = [:dropped => BufferFormat(3, N0f8), :color => BufferFormat(3, N0f8)]
        )
        stage2 = Makie.RenderStage(
            :second,
            inputs = [:color => BufferFormat(3, N0f8)]
        )
        push!(graph, stage1, stage2)
        # connects color -> color, leaving dropped. This is not allowed to remain
        connect!(graph, stage1, stage2)
        @test_throws ErrorException generate_buffers(graph)
    end

    @testset "Exact type reuse" begin
        conn1 = [:f8 => BufferFormat(3, N0f8), :f16 => BufferFormat(3, Float16), :f32 => BufferFormat(3, Float32)]
        conn2 = [:trans => BufferFormat(3, N0f8)]
        conn3 = [:out => BufferFormat(3, Float16)]

        for _ in 1:2
            graph = build_pipeline(conn1, conn2, conn3)
            @test length(graph.formats) == 5 # no reuse here

            # trans is not allowed to reuse anything from conn1, but :out is and should
            buffers, mapping, availability = generate_buffers(graph)
            @test length(buffers) == 4
            @test length(availability) == 3

            # verify types (specifically the last one which should not pick Float32)
            for i in eachindex(conn1)
                @test buffers[mapping[graph.stageio2idx[(1, i)]]] == conn1[i][2]
            end
            @test buffers[mapping[graph.stageio2idx[(2, 1)]]] == conn2[1][2]
            @test buffers[mapping[graph.stageio2idx[(3, 1)]]] == conn3[1][2]

            # verify correct reuse
            unique_buffer_idxs = [
                mapping[graph.stageio2idx[(1, 1)]]
                mapping[graph.stageio2idx[(1, 2)]]
                mapping[graph.stageio2idx[(1, 3)]]
                mapping[graph.stageio2idx[(2, 1)]]
            ]
            @test allunique(unique_buffer_idxs) # these do not reuse
            @test mapping[graph.stageio2idx[(3, 1)]] in unique_buffer_idxs # :out does
            @test mapping[graph.stageio2idx[(3, 1)]] == unique_buffer_idxs[2] # reuses Float16 buffer

            @test availability[1] == blocked(mapping, 1, 2, 3, 4)
            @test availability[2] == blocked(mapping, 1, 2, 3, 4)
            @test availability[3] == blocked(mapping, 4, 5)

            check_lowered_representation(graph, buffers, mapping, availability)

            # retest with different buffer order in first stage
            reverse!(conn1)
        end
    end

    # Here the exact match Float16 does not exist, but a buffer with a larger
    # element type still exists (Float32). It should be picked
    @testset "Big type reuse" begin
        conn1 = [:f8 => BufferFormat(3, N0f8), :f32 => BufferFormat(3, Float32)]
        conn2 = [:trans => BufferFormat(3, N0f8)]
        conn3 = [:out => BufferFormat(3, Float16)]

        for picked_idx in (2, 1)
            graph = build_pipeline(conn1, conn2, conn3)
            @test length(graph.formats) == 4

            buffers, mapping, availability = generate_buffers(graph)
            @test length(buffers) == 3
            @test length(availability) == 3

            for i in eachindex(conn1)
                @test buffers[mapping[graph.stageio2idx[(1, i)]]] == conn1[i][2]
            end
            @test buffers[mapping[graph.stageio2idx[(2, 1)]]] == conn2[1][2]
            @test buffers[mapping[graph.stageio2idx[(3, 1)]]] == BufferFormat(3, Float32)
            # ^ type is now Float32

            unique_buffer_idxs = [
                mapping[graph.stageio2idx[(1, 1)]]
                mapping[graph.stageio2idx[(1, 2)]]
                mapping[graph.stageio2idx[(2, 1)]]
            ]
            @test allunique(unique_buffer_idxs)
            @test mapping[graph.stageio2idx[(3, 1)]] in unique_buffer_idxs
            @test mapping[graph.stageio2idx[(3, 1)]] == unique_buffer_idxs[picked_idx]
            # ^ reuses Float32 buffer from conn1 (last in iteration 1, first in iteration 2)

            @test availability[1] == blocked(mapping, 1, 2, 3)
            @test availability[2] == blocked(mapping, 1, 2, 3, 4)
            @test availability[3] == blocked(mapping, 3, 4)

            check_lowered_representation(graph, buffers, mapping, availability)

            reverse!(conn1)
        end
    end

    # Now we target Float32 without an existing Float32 buffer. It is cheaper
    # to expand 3x Float16 -> 3x Float32 (+48 bits per fragment) than to add
    # a new buffer (+96 bits per fragment) so that should happen
    @testset "Type widening reuse" begin
        conn1 = [:f8 => BufferFormat(3, N0f8), :f16 => BufferFormat(3, Float16)]
        conn2 = [:trans => BufferFormat(3, N0f8)]
        conn3 = [:out => BufferFormat(3, Float32)]

        for picked_idx in (2, 1)
            graph = build_pipeline(conn1, conn2, conn3)
            @test length(graph.formats) == 4

            buffers, mapping, availability = generate_buffers(graph)
            @test length(buffers) == 3
            @test length(availability) == 3

            @test buffers[mapping[graph.stageio2idx[(1, 3 - picked_idx)]]] == BufferFormat(3, N0f8)
            @test buffers[mapping[graph.stageio2idx[(1, picked_idx)]]] == BufferFormat(3, Float32)
            @test buffers[mapping[graph.stageio2idx[(2, 1)]]] == conn2[1][2]
            @test buffers[mapping[graph.stageio2idx[(3, 1)]]] == conn3[1][2]

            unique_buffer_idxs = [
                mapping[graph.stageio2idx[(1, 1)]]
                mapping[graph.stageio2idx[(1, 2)]]
                mapping[graph.stageio2idx[(2, 1)]]
            ]
            @test allunique(unique_buffer_idxs)
            @test mapping[graph.stageio2idx[(3, 1)]] in unique_buffer_idxs
            @test mapping[graph.stageio2idx[(3, 1)]] == unique_buffer_idxs[picked_idx]

            @test availability[1] == blocked(mapping, 1, 2, 3)
            @test availability[2] == blocked(mapping, 1, 2, 3, 4)
            @test availability[3] == blocked(mapping, 3, 4)

            check_lowered_representation(graph, buffers, mapping, availability)

            reverse!(conn1)
        end
    end

    # Right type but too few channels. Buffer should get another channel
    @testset "element widening reuse" begin
        conn1 = [:f8 => BufferFormat(3, N0f8), :f16 => BufferFormat(3, Float16), :f32 => BufferFormat(3, Float32)]
        conn2 = [:trans => BufferFormat(3, N0f8)]
        conn3 = [:out => BufferFormat(4, Float16)] # 4 channels

        for _ in 1:2
            graph = build_pipeline(conn1, conn2, conn3)
            @test length(graph.formats) == 5

            buffers, mapping, availability = generate_buffers(graph)
            @test length(buffers) == 4
            @test length(availability) == 3

            @test buffers[mapping[graph.stageio2idx[(1, 1)]]] == conn1[1][2]
            @test buffers[mapping[graph.stageio2idx[(1, 2)]]] == BufferFormat(4, Float16)
            @test buffers[mapping[graph.stageio2idx[(1, 3)]]] == conn1[3][2]
            @test buffers[mapping[graph.stageio2idx[(2, 1)]]] == conn2[1][2]
            @test buffers[mapping[graph.stageio2idx[(3, 1)]]] == conn3[1][2]

            unique_buffer_idxs = [
                mapping[graph.stageio2idx[(1, 1)]]
                mapping[graph.stageio2idx[(1, 2)]]
                mapping[graph.stageio2idx[(1, 3)]]
                mapping[graph.stageio2idx[(2, 1)]]
            ]
            @test allunique(unique_buffer_idxs)
            @test mapping[graph.stageio2idx[(3, 1)]] in unique_buffer_idxs
            @test mapping[graph.stageio2idx[(3, 1)]] == unique_buffer_idxs[2]

            @test availability[1] == blocked(mapping, 1, 2, 3, 4)
            @test availability[2] == blocked(mapping, 1, 2, 3, 4, 5)
            @test availability[3] == blocked(mapping, 4, 5)

            check_lowered_representation(graph, buffers, mapping, availability)

            reverse!(conn1)
        end
    end

    # Two Float16 buffers are needed here, but only one is available. The
    # other one will need to use the FLoat32 buffer
    @testset "no duplicate reuse" begin
        conn1 = [:f8 => BufferFormat(3, N0f8), :f16 => BufferFormat(3, Float16), :f32 => BufferFormat(3, Float32)]
        conn2 = [:trans => BufferFormat(3, N0f8)]
        conn3 = [:out1 => BufferFormat(3, Float16), :out2 => BufferFormat(3, Float16)]

        for picked_idx in (3, 1)
            for _ in 1:2
                graph = build_pipeline(conn1, conn2, conn3)
                @test length(graph.formats) == 6

                # 2 reused
                buffers, mapping, availability = generate_buffers(graph)
                @test length(buffers) == 4
                @test length(availability) == 3

                for i in 1:3
                    @test buffers[mapping[graph.stageio2idx[(1, i)]]] == conn1[i][2]
                end
                @test buffers[mapping[graph.stageio2idx[(2, 1)]]] == conn2[1][2]
                # Either :out1 must reuse :f32 or :out2 must do it. The other must use :f16
                out1_buffer = buffers[mapping[graph.stageio2idx[(3, 1)]]]
                out2_buffer = buffers[mapping[graph.stageio2idx[(3, 2)]]]
                @test (out1_buffer == conn1[2][2] && out2_buffer == conn1[picked_idx][2]) ||
                    (out2_buffer == conn1[2][2] && out1_buffer == conn1[picked_idx][2])

                unique_buffer_idxs = [
                    mapping[graph.stageio2idx[(1, 1)]]
                    mapping[graph.stageio2idx[(1, 2)]]
                    mapping[graph.stageio2idx[(1, 3)]]
                    mapping[graph.stageio2idx[(2, 1)]]
                ]
                @test allunique(unique_buffer_idxs)
                @test mapping[graph.stageio2idx[(3, 1)]] in unique_buffer_idxs
                @test mapping[graph.stageio2idx[(3, 2)]] in unique_buffer_idxs
                # Same as above
                out1_idx = mapping[graph.stageio2idx[(3, 1)]]
                out2_idx = mapping[graph.stageio2idx[(3, 2)]]
                @test (out1_idx == unique_buffer_idxs[2] && out2_idx == unique_buffer_idxs[picked_idx]) ||
                    (out2_idx == unique_buffer_idxs[2] && out1_idx == unique_buffer_idxs[picked_idx])

                @test availability[1] == blocked(mapping, 1, 2, 3, 4)
                @test availability[2] == blocked(mapping, 1, 2, 3, 4, 5, 6)
                @test availability[3] == blocked(mapping, 4, 5, 6)

                check_lowered_representation(graph, buffers, mapping, availability)

                reverse!(conn3)
            end

            reverse!(conn1)
        end
    end

    # A buffer does not stop being in use once it's used as input. That's
    # controlled by the connections of the graph. Here the :f8 and :f16
    # buffers are still in use and :trans is not yet free, so a new buffer is needed
    @testset "don't reuse what's in use" begin
        conn1 = [:f8 => BufferFormat(3, N0f8), :f16 => BufferFormat(3, Float16)]
        conn2 = [:trans => BufferFormat(3, N0f8)]
        conn3 = [:out1 => BufferFormat(3, Float16)]

        for picked_idx in (3, 1)
            graph = build_pipeline(conn1, conn2, conn3)
            stage1 = first(graph.stages)
            stage5 = push!(graph, RenderStage(:stage5, inputs = conn1))
            connect!(graph, stage1, stage5)
            # stage5 doesn't add anything new because it connects with stage1
            @test length(graph.formats) == 4

            buffers, mapping, availability = generate_buffers(graph)
            @test length(buffers) == 4
            @test length(availability) == 4

            @test buffers[mapping[graph.stageio2idx[(1, 1)]]] == conn1[1][2]
            @test buffers[mapping[graph.stageio2idx[(1, 2)]]] == conn1[2][2]
            @test buffers[mapping[graph.stageio2idx[(2, 1)]]] == conn2[1][2]
            @test buffers[mapping[graph.stageio2idx[(3, 1)]]] == conn3[1][2]

            # no buffer reuse, so every graph.format index maps to a
            # unique index in buffers
            @test allunique(mapping)

            @test availability[1] == blocked(mapping, 1, 2, 3)
            @test availability[2] == blocked(mapping, 1, 2, 3, 4)
            @test availability[3] == blocked(mapping, 1, 2, 3, 4)
            @test availability[4] == blocked(mapping, 1, 2, 4)

            check_lowered_representation(graph, buffers, mapping, availability)

            reverse!(conn1)
        end
    end

    @testset "Parent - Child Buffer Reuse and Blocking" begin

        # Parent Graph
        pcons = [
            [:f8 => BufferFormat(3, N0f8), :u16 => BufferFormat(2, UInt16)],
            [:input => BufferFormat(4, N0f8)],
            [:output => BufferFormat(4, N0f8)],
            [:f8 => BufferFormat(3, N0f8), :i16 => BufferFormat(2, Int16)],
        ]
        parent = build_pipeline(
            [:stage1, :stage2, :SceneProxy, :stage3, :stage4], pcons...;
            connect_globally = true
        )
        buffers, mapping, availability = generate_buffers(parent)
        _buffers = deepcopy(buffers)
        @test length(buffers) == 5
        @test length(availability) == 4
        for (i, con) in enumerate(pcons)
            for (j, (_, format)) in enumerate(con)
                @test buffers[mapping[parent.stageio2idx[(i, j)]]] == format
                @test buffers[mapping[parent.stageio2idx[(i+1, -j)]]] == format
            end
        end

        @test availability[1] == blocked(mapping, 1, 2, 3)
        @test availability[2] == blocked(mapping, 1, 2, 3, 4)
        @test availability[3] == blocked(mapping, 1, 3, 4, 5)
        @test availability[4] == blocked(mapping, 1, 4, 5)

        check_lowered_representation(parent, buffers, mapping, availability)

        plg = Makie.LoweredRenderGraph(parent)

        # Child graph
        # test name missmatch errors
        con = [
            :f8 => BufferFormat(4, N0f8),
            :u16 => BufferFormat(2, UInt16),
            :i16 => BufferFormat(2, Int16),
        ]
        ccons = [[:f8 => BufferFormat(4, N0f8)], con, [:f8 => BufferFormat(4, N0f8)]]
        child = build_pipeline(
            [:InputStage, :stage1, :stage2, :OutputStage], ccons...
        )
        @test_throws ErrorException Makie.mapping_in_scene_proxy(plg, child)

        ccons = [[:input => BufferFormat(4, N0f8)], con, [:f8 => BufferFormat(4, N0f8)]]
        child = build_pipeline(
            [:InputStage, :stage1, :stage2, :OutputStage], ccons...
        )

        @test_throws ErrorException Makie.mapping_in_scene_proxy(plg, child)

        # Now with correct names
        ccons = [[:input => BufferFormat(4, N0f8)], con, [:output => BufferFormat(4, N0f8)]]
        child = build_pipeline(
            [:InputStage, :stage1, :stage2, :OutputStage], ccons...
        )

        # Vaildate blocking:
        # :input (3) and :output (4) attach to SceneProxy -> fully blocked
        # f8 (1) connects nodes before to after the SceneProxy -> fully blocked
        # u16 (2) is only used before - available except for first transition
        # i16 (5) is only used after - available except for last transition
        availability = Makie.availability_in_scene_proxy(plg, child)

        @test availability[1] == blocked(mapping, 1, 2, 3, 4)
        @test availability[2] == blocked(mapping, 1, 3, 4)
        @test availability[3] == blocked(mapping, 1, 3, 4, 5)

        # first and last formats
        mapping = Makie.mapping_in_scene_proxy(plg, child)
        @test mapping[1] == plg.stages[3].inputs[1][2]
        @test mapping[end] == plg.stages[3].outputs[1][2]

        # test lowered child graph
        clg = Makie.LoweredRenderGraph(child, buffers, mapping, availability)

        @test length(clg.formats) == 6
        @test clg.formats[1:5] == _buffers

        for (j, (_, format)) in enumerate(pcons[2])
            @test buffers[mapping[child.stageio2idx[(2, j)]]] == format
            @test buffers[mapping[child.stageio2idx[(3, -j)]]] == format
        end

        # block buffers 1-6 manually because the child graph does not use all
        # buffers set up by the parent (i.e. mapping doesn't target all)
        @test availability[1] == typemax(UInt64) - 0b111111

    end
end

@testset "Default RenderGraph" begin
    parent = Makie.default_screen_render_graph()

    @testset "Shared part" begin
        # These directly check what the call should construct. (This indirectly
        # also checks that connect!() works for pipelines)
        @testset "Stages" begin
            @test length(parent.stages) == 5
            @test parent.stages[1] == RenderStage(
                :ScreenClear, Dict{Symbol, Int}(), BufferFormat[],
                Dict(:depth => 1, :color => 2, :objectid => 3),
                [BufferFormat(1, BFT.depth24), BufferFormat(4, N0f8), BufferFormat(2, UInt32)],
            )
            @test parent.stages[2] == RenderStage(
                :SceneProxy,
                Dict(:depth => 1, :color => 2, :objectid => 3),
                [BufferFormat(1, BFT.depth24), BufferFormat(4, N0f8), BufferFormat(2, UInt32)],
                Dict(:depth => 1, :color => 2, :objectid => 3),
                [BufferFormat(1, BFT.depth24), BufferFormat(4, N0f8), BufferFormat(2, UInt32)],
            )
            @test parent.stages[3] == RenderStage(
                :FXAA1,
                Dict(:color => 1, :objectid => 2), [BufferFormat(4, N0f8), BufferFormat(2, UInt32)],
                Dict(:color_luma => 1), [BufferFormat(4, N0f8)], filter_in_shader = true
            )
            @test parent.stages[4] == RenderStage(
                :FXAA2,
                Dict(:color_luma => 1), [BufferFormat(4, N0f8, minfilter = :linear)],
                Dict(:color => 1), [BufferFormat(4, N0f8)], filter_in_shader = true
            )
            @test parent.stages[5] == RenderStage(
                :Display,
                Dict(:depth => 1, :color => 2, :objectid => 3),
                [BufferFormat(1, BFT.depth24), BufferFormat(4, N0f8), BufferFormat(2, UInt32)],
                Dict{Symbol, Int}(), BufferFormat[]
            )
        end

        @testset "Connectivity" begin
            @test length(parent.formats) == 5
            @test length(parent.stageio2idx) == 17

            # (stage_idx, io_idx), positive io_idx is an output, negative is an input
            found = Int[]
            count = 0
            @testset "depth connections" begin
                format_idxs = [parent.stageio2idx[stageio] for stageio in [(1, 1), (2, -1), (2, 1), (5, -1)]]
                @test allequal(format_idxs)
                @test parent.formats[format_idxs[1]] == BufferFormat(1, BFT.depth24)
                push!(found, first(format_idxs))
                count += length(format_idxs)
            end
            @testset "color accumulation connections" begin
                format_idxs = [parent.stageio2idx[stageio] for stageio in [(1, 2), (2, -2), (2, 2), (3, -1)]]
                @test allequal(format_idxs)
                @test parent.formats[format_idxs[1]] == BufferFormat(4, N0f8)
                push!(found, first(format_idxs))
                count += length(format_idxs)
            end
            @testset "FXAA intermediate color connections" begin
                format_idxs = [parent.stageio2idx[stageio] for stageio in [(3, 1), (4, -1)]]
                @test allequal(format_idxs)
                @test parent.formats[format_idxs[1]] == BufferFormat(4, N0f8, minfilter = :linear)
                push!(found, first(format_idxs))
                count += length(format_idxs)
            end
            @testset "output color connections" begin
                format_idxs = [parent.stageio2idx[stageio] for stageio in [(4, 1), (5, -2)]]
                @test allequal(format_idxs)
                @test parent.formats[format_idxs[1]] == BufferFormat(4, N0f8)
                push!(found, first(format_idxs))
                count += length(format_idxs)
            end
            @testset "objectid connections" begin
                format_idxs = [parent.stageio2idx[stageio] for stageio in [(1, 3), (2, -3), (2, 3), (3, -2), (5, -3)]]
                @test allequal(format_idxs)
                @test parent.formats[format_idxs[1]] == BufferFormat(2, UInt32)
                push!(found, first(format_idxs))
                count += length(format_idxs)
            end
            @test allunique(found)
            @test length(parent.stageio2idx) == count
        end
    end

    child = Makie.default_render_graph()

    @testset "Scene local part" begin
        @testset "Stages" begin
            @test length(child.stages) == 7
            @test child.stages[1] == RenderStage(
                :InputStage, Dict{Symbol, Int}(), BufferFormat[],
                Dict(:depth => 1, :color => 2, :objectid => 3),
                [BufferFormat(1, BFT.depth24), BufferFormat(4, N0f8), BufferFormat(2, UInt32)],
            )
            @test child.stages[2] == RenderStage(:ZSort)
            @test child.stages[3] == RenderStage(
                :SceneClear, Dict{Symbol, Int}(), BufferFormat[],
                Dict(:depth => 1, :color => 2, :objectid => 3),
                [BufferFormat(1, BFT.depth24), BufferFormat(4, N0f8), BufferFormat(2, UInt32)],
            )
            @test child.stages[4] == RenderStage(
                :Render, Dict{Symbol, Int}(), BufferFormat[],
                Dict(:depth => 1, :color => 2, :objectid => 3),
                [BufferFormat(1, BFT.depth24), BufferFormat(4, N0f8), BufferFormat(2, UInt32)],
                transparency = false
            )
            @test child.stages[5] == RenderStage(
                Symbol("OIT Render"), Dict{Symbol, Int}(), BufferFormat[],
                Dict(:depth => 1, :color_sum => 2, :objectid => 3, :transmittance => 4),
                [BufferFormat(1, BFT.depth24), BufferFormat(4, Float16), BufferFormat(2, UInt32), BufferFormat(1, N0f8)],
                transparency = true, transparency_weight_scale = 1000.0
            )
            @test child.stages[6] == RenderStage(
                :OIT,
                Dict(:color_sum => 1, :transmittance => 2), [BufferFormat(4, Float16), BufferFormat(1, N0f8)],
                Dict(:color => 1), [BufferFormat(4, N0f8)]
            )
            @test child.stages[7] == RenderStage(
                :OutputStage,
                Dict(:depth => 1, :color => 2, :objectid => 3),
                [BufferFormat(1, BFT.depth24), BufferFormat(4, N0f8), BufferFormat(2, UInt32)],
                Dict{Symbol, Int}(), BufferFormat[]
            )
        end

        @testset "Connectivity" begin
            @test length(child.formats) == 5
            @test length(child.stageio2idx) == 19

            # (stage_idx, io_idx), positive io_idx is an output, negative is an input
            found = Int[]
            count = 0
            @testset "depth connections" begin
                format_idxs = [child.stageio2idx[stageio] for stageio in [(1, 1), (3, 1), (4, 1), (5, 1), (7, -1)]]
                @test allequal(format_idxs)
                @test child.formats[format_idxs[1]] == BufferFormat(1, BFT.depth24)
                push!(found, first(format_idxs))
                count += length(format_idxs)
            end
            @testset "color accumulation connections" begin
                format_idxs = [child.stageio2idx[stageio] for stageio in [(1, 2), (3, 2), (4, 2), (6, 1), (7, -2)]]
                @test allequal(format_idxs)
                @test child.formats[format_idxs[1]] == BufferFormat(4, N0f8)
                push!(found, first(format_idxs))
                count += length(format_idxs)
            end
            @testset "OIT color connections" begin
                format_idxs = [child.stageio2idx[stageio] for stageio in [(5, 2), (6, -1)]]
                @test allequal(format_idxs)
                @test child.formats[format_idxs[1]] == BufferFormat(4, Float16)
                push!(found, first(format_idxs))
                count += length(format_idxs)
            end
            @testset "OIT transmittance connections" begin
                format_idxs = [child.stageio2idx[stageio] for stageio in [(5, 4), (6, -2)]]
                @test allequal(format_idxs)
                @test child.formats[format_idxs[1]] == BufferFormat(1, N0f8)
                push!(found, first(format_idxs))
                count += length(format_idxs)
            end
            @testset "objectid connections" begin
                format_idxs = [child.stageio2idx[stageio] for stageio in [(1, 3), (3, 3), (4, 3), (5, 3), (7, -3)]]
                @test allequal(format_idxs)
                @test child.formats[format_idxs[1]] == BufferFormat(2, UInt32)
                push!(found, first(format_idxs))
                count += length(format_idxs)
            end
            @test allunique(found)
            @test length(child.stageio2idx) == count
        end
    end

    @testset "Lowering" begin
        # parent
        buffers, remap, availability = generate_buffers(parent)
        check_lowered_representation(parent, buffers, remap, availability)
        @test length(buffers) == 4
        expected = Set([BufferFormat(2, UInt32), BufferFormat(1, BFT.depth24), BufferFormat(4, N0f8), BufferFormat(4, N0f8, minfilter = :linear)])
        @test expected == Set(buffers)
        @test remap == [4, 3, 3, 1, 2]

        plg = Makie.LoweredRenderGraph(parent)
        _buffers = deepcopy(buffers)
        _remap = deepcopy(remap)

        # child
        availability = Makie.availability_in_scene_proxy(plg, child)
        remap = Makie.mapping_in_scene_proxy(plg, child)
        clg = Makie.LoweredRenderGraph(child, buffers, remap, availability)

        # Did not destroy things set up by parent
        for i in eachindex(_buffers)
            @test is_compatible(buffers[i], _buffers[i])
        end
        for i in 1:3
            @test remap[child.stageio2idx[(1, i)]] == _remap[parent.stageio2idx[(2, i)]]
        end

        @test length(clg.formats) == 5
        expected = Set([BufferFormat(2, UInt32), BufferFormat(1, BFT.depth24), BufferFormat(4, N0f8), BufferFormat(4, Float16, minfilter = :linear), BufferFormat(1, N0f8)])
        @test expected == Set(buffers)
        @test remap == [3, 2, 1, 5, 4]

        @test clg.availability[1] == blocked(remap, 1, 2, 3)
        @test clg.availability[2] == blocked(remap, 1, 2, 3)
        @test clg.availability[3] == blocked(remap, 1, 2, 3, 4, 5)
        @test clg.availability[4] == blocked(remap, 1, 2, 3, 4, 5)
    end
end
