# COV_EXCL_START
ENV["ENABLE_COMPUTE_CHECKS"] = "true"
using Test
using LinearAlgebra
using Markdown
using Compat # allequal(f, itr) on Julia < 1.11

using Makie
using Makie.Observables
using Makie.GeometryBasics
using Makie.PlotUtils
using Makie.FileIO
using Makie.IntervalSets
using GeometryBasics: Pyramid
using Makie.ComputePipeline: ResolveException
using Makie: volume

# for texting bounding boxes
function Base.isapprox(r1::Rect{D}, r2::Rect{D}; kwargs...) where {D}
    left = vcat(minimum(r1), widths(r1))
    right = vcat(minimum(r2), widths(r2))
    return all((isnan.(left) .& isnan.(right)) .| (left .≈ right))
end

function collect_files_rec(path = @__DIR__)
    filepaths = String[]
    for path_or_file in readdir(path)
        if isfile(joinpath(path, path_or_file))
            push!(filepaths, path_or_file)
        else
            result = collect_files_rec(joinpath(path, path_or_file))
            append!(filepaths, joinpath.(path_or_file, result))
        end
    end
    return filepaths
end

# Sanity check - are we including all test files?
all_files = collect_files_rec()
included = open(@__FILE__) do io
    output = Set{String}()
    for line in eachline(io)
        m = match(r"include\(\"(.+)\"\)", line)
        if !isnothing(m)
            push!(output, only(m.captures))
        end
    end
    return output
end

missing_includes = String[]
for filepath in all_files
    if endswith(filepath, ".jl") && filepath !== "runtests.jl"
        if !in(filepath, included)
            push!(missing_includes, filepath)
        end
    end
end

@test isempty(missing_includes)

# COV_EXCL_STOP

@testset "Unit tests" begin

    # Tests that don't or barely rely on other components. I.e. they don't create
    # scenes, plots etc or only use them to get auxiliary data, e.g. a projection matrix
    @testset "Isolated Tests" begin
        @info "isolated/bezier.jl"
        include("isolated/bezier.jl")
        @info "isolated/quaternions.jl"
        include("isolated/quaternions.jl")
        @info "isolated/observables.jl"
        include("isolated/observables.jl")
        @info "isolated/timing.jl"
        include("isolated/timing.jl")
        @info "isolated/Plane.jl"
        include("isolated/Plane.jl")
        @info "isolated/render_graph.jl"
        include("isolated/render_graph.jl")
        @info "isolated/texture_atlas.jl"
        include("isolated/texture_atlas.jl")
        @info "isolated/datetime_ticks.jl"
        include("isolated/datetime_ticks.jl")
        @info "isolated/argument_docs.jl"
        include("isolated/argument_docs.jl")
        @info "isolated/recipes.jl"
        include("isolated/recipes.jl") # @recipe, @Block generated code
        @info "isolated/showoff.jl"
        include("isolated/showoff.jl")
        @info "isolated/derive_colors.jl"
        include("isolated/derive_colors.jl")
        @info "isolated/patterns.jl"
        include("isolated/patterns.jl")
    end

    @testset "Plots" begin
        @info "plots/primitives.jl"
        include("plots/primitives.jl")
        @info "plots/generic_attributes.jl"
        include("plots/generic_attributes.jl")
        @info "plots/text.jl"
        include("plots/text.jl")
        @info "plots/barplot.jl"
        include("plots/barplot.jl")
        @info "plots/bracket.jl"
        include("plots/bracket.jl")
        @info "plots/hist.jl"
        include("plots/hist.jl")
        @info "plots/poly.jl"
        include("plots/poly.jl")
        @info "plots/mesh_stroke.jl"
        include("plots/mesh_stroke.jl")
        @info "plots/arrows.jl"
        include("plots/arrows.jl")
        @info "plots/contour.jl"
        include("plots/contour.jl")
        @info "plots/contourf.jl"
        include("plots/contourf.jl")
        @info "plots/tricontour.jl"
        include("plots/tricontour.jl")
        @info "plots/voronoiplot.jl"
        include("plots/voronoiplot.jl")
        @info "plots/datashader.jl"
        include("plots/datashader.jl")
        @info "plots/deterministic_order.jl"
        include("plots/deterministic_order.jl")
        @info "plots/volumeslices.jl"
        include("plots/volumeslices.jl")
        @info "plots/statistical_tests.jl"
        include("plots/statistical_tests.jl")
        @info "plots/recipes.jl"
        include("plots/recipes.jl")
        @info "plots/inherited_attributes.jl"
        include("plots/inherited_attributes.jl")
        @info "plots/deprecations.jl"
        include("plots/deprecations.jl")
    end

    @testset "Scenes, Blocks & Figures" begin
        @info "SceneLike/scenes.jl"
        include("SceneLike/scenes.jl")
        @info "SceneLike/figures.jl"
        include("SceneLike/figures.jl")
        @info "SceneLike/makielayout.jl"
        include("SceneLike/makielayout.jl")
        @info "SceneLike/card.jl"
        include("SceneLike/card.jl")
        @info "SceneLike/scrollarea.jl"
        include("SceneLike/scrollarea.jl")
        @info "SceneLike/rebuild_content.jl"
        include("SceneLike/rebuild_content.jl")
        @info "SceneLike/Colorbar.jl"
        include("SceneLike/Colorbar.jl")
        @info "SceneLike/PolarAxis.jl"
        include("SceneLike/PolarAxis.jl")
        @info "events_isolation.jl"
        include("events_isolation.jl")
    end

    @testset "GUI" begin
        @info "gui.jl"
        include("gui.jl")
    end

    @testset "Conversion & Projection Pipeline" begin
        # TODO: move some things in here
        @info "conversions/convert_arguments.jl"
        include("conversions/convert_arguments.jl")
        # from here
        @info "conversions/conversions.jl"
        include("conversions/conversions.jl")
        @info "conversions/convert_attributes.jl"
        include("conversions/convert_attributes.jl")

        @info "conversions/dim-converts.jl"
        include("conversions/dim-converts.jl")
        @info "conversions/transformations.jl"
        include("conversions/transformations.jl")
        @info "conversions/float32convert.jl"
        include("conversions/float32convert.jl")
        @info "conversions/cameras.jl"
        include("conversions/cameras.jl")
        @info "conversions/projection_math.jl"
        include("conversions/projection_math.jl")

        @info "conversions/recipe_projections.jl"
        include("conversions/recipe_projections.jl")
    end

    @testset "Interactivity" begin
        @info "interactivity/events.jl"
        include("interactivity/events.jl")
        @info "interactivity/MouseStateMachine.jl"
        include("interactivity/MouseStateMachine.jl")
        @info "interactivity/camera_controls.jl"
        include("interactivity/camera_controls.jl")
        @info "interactivity/Axis.jl"
        include("interactivity/Axis.jl")
        @info "interactivity/Axis3.jl"
        include("interactivity/Axis3.jl")
        @info "interactivity/DataInspector.jl"
        include("interactivity/DataInspector.jl")
        @info "interactivity/EditableText.jl"
        include("interactivity/EditableText.jl")
        @info "interactivity/pick_tracking.jl"
        include("interactivity/pick_tracking.jl")
    end

    @info "boundingboxes.jl"
    include("boundingboxes.jl")
    @info "updating.jl"
    include("updating.jl")
    @info "deprecated.jl"
    include("deprecated.jl")
    @info "specapi.jl"
    include("specapi.jl")
    @info "pipeline.jl"
    include("pipeline.jl")
    @info "record.jl"
    include("record.jl")
    @info "ray_casting.jl"
    include("ray_casting.jl")

    # for short tests of resolved issues
    @info "issues.jl"
    include("issues.jl")
end
