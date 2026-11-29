# GLMakie representation of Makie scenes
struct GLScene
    scene::Scene
    obsfuncs::Vector{ObserverFunction} # for cleanup
    renderobjects::Vector{RenderObject} # lowered plots
    render_pipeline::GLRenderGraph
end

function GLScene(scene, obsfuncs, pipeline)
    return GLScene(scene, obsfuncs, Vector{RenderObject}(), pipeline)
end

function Base.show(io::IO, s::GLScene)
    print(io, "GLScene(", length(s.renderobjects), " render objects)")
end

"""
    unsafe_empty!(glscene::GLScene)

Just deletes tracking. OpenGL destruction happens up the call stack.
"""
function unsafe_empty!(glscene::GLScene)
    foreach(off, glscene.obsfuncs)
    empty!(glscene.obsfuncs)
    empty!(glscene.renderobjects)
    return
end

"""
    RenderContext(scene_to_gl_scene, scenes)

The RenderContext holds references to all GLScenes and tracks which scene maps
to which GLScene index.
"""
struct RenderContext
    # Maps objectid of a Scene to its 1-based index in `scenes`.
    scene_to_gl_scene::Dict{UInt64, Int}

    # flattened scene tree represented as GLScenes containing renderobjects
    # sorted back (root scene) to front
    scenes::Vector{GLScene}

    # This is the "global" render pipeline, which takes care of the frame setup
    # and completion.
    render_pipeline::GLRenderGraph
end

function Base.show(io::IO, ctx::RenderContext)
    print(io, "RenderContext($(length(ctx.scenes)) Scene(s))")
    return io
end

function Base.show(io::IO, ::MIME"text/plain", ctx::RenderContext)
    print(io, "RenderContext")
    for gl_scene in ctx.scenes
        print(io, "\n  ", gl_scene.scene)
    end
    return io
end

# Create an empty render context.
RenderContext() = RenderContext(Dict{UInt64, Int}(), Vector{GLScene}(), GLRenderGraph())

function destroy!(ctx::RenderContext, preserve = UInt32[])
    destroy!(ctx.render_pipeline, preserve)
    foreach(glscene -> destroy!(glscene.render_pipeline, preserve), ctx.scenes)
end

# We don't take care of cleaning up render objects here!
function unsafe_empty!(ctx::RenderContext)
    empty!(ctx.scene_to_gl_scene)
    foreach(unsafe_empty!, ctx.scenes)
    empty!(ctx.scenes)
    return
end

Base.isempty(ctx::RenderContext) = isempty(ctx.scenes)

"""
    recreate!(render_context, root_scene)

Empties the render context and refills it according to the given scene tree.
"""
function recreate!(ctx::RenderContext, screen, root::Scene)
    preserve = [tex.id for tex in screen.framebuffer_manager.buffers]
    for glscene in ctx.scenes
        destroy!(glscene.render_pipeline, preserve)
    end
    unsafe_empty!(ctx)
    default_graph = default_scene_graph(screen.config)

    Makie.collect_scenes!(ctx, root) do ctx, scene
        # Map scene to its index in the scenes array (1-based)
        idx = length(ctx.scenes) + 1
        ctx.scene_to_gl_scene[objectid(scene)] = idx

        obsfuncs = onany(
            (args...) -> screen.requires_update = true,
            scene,
            scene.visible, scene.backgroundcolor, scene.clear,
            scene.ssao.bias, scene.ssao.blur, scene.ssao.radius,
        )

        render_pipeline = GLRenderGraph(screen, something(scene.render_graph, default_graph))
        gl_scene = GLScene(scene, obsfuncs, render_pipeline)
        push!(ctx.scenes, gl_scene)
    end

    screen.requires_update = true
    return
end

function Makie.insert_scene!(ctx::RenderContext, screen, scene)
    # verify that scenes don't get added multiple times
    if haskey(ctx.scene_to_gl_scene, objectid(scene))
        error("Duplicate scene insertion is not allowed")
    end

    # The given scene renders after "previous" in back to front render order.
    previous = Makie.find_previous_scene(scene)
    if !haskey(ctx.scene_to_gl_scene, objectid(previous))
        error("Cannot insert scene that is not part of the tracked scene tree")
    end

    # Find index of previous GLScene
    prev_idx = ctx.scene_to_gl_scene[objectid(previous)]
    graph = isnothing(scene.render_graph) ? default_scene_graph(screen.config) : scene.render_graph
    render_pipeline = GLRenderGraph(screen, graph)

    # Update all scene-to-GLScene indices that are after the insertion point
    map!(v -> ifelse(v > prev_idx, v + 1, v), values(ctx.scene_to_gl_scene))

    screen.requires_update = true

    obsfuncs = onany(
        (args...) -> screen.requires_update = true,
        scene,
        scene.visible, scene.backgroundcolor, scene.clear,
        scene.ssao.bias, scene.ssao.blur, scene.ssao.radius,
    )

    # Create new GLScene and insert after previous
    new_gl_scene = GLScene(scene, obsfuncs, render_pipeline)
    insert!(ctx.scenes, prev_idx + 1, new_gl_scene)
    ctx.scene_to_gl_scene[objectid(scene)] = prev_idx + 1

    return
end

function delete_scene!(screen, ctx::RenderContext, scene::Scene)
    if !haskey(ctx.scene_to_gl_scene, objectid(scene))
        # @warn "delete_scene! called on untracked scene"
        return
    end

    scene_idx = ctx.scene_to_gl_scene[objectid(scene)]

    # Disconnect scene and clean up render pipeline objects
    foreach(off, ctx.scenes[scene_idx].obsfuncs)
    destroy!(ctx.scenes[scene_idx].render_pipeline, [x.id for x in screen.framebuffer_manager.buffers])

    # Remove the GLScene from the scenes array
    deleteat!(ctx.scenes, scene_idx)
    delete!(ctx.scene_to_gl_scene, objectid(scene))

    # Update all scene-to-GLScene indices that were after this one
    map!(v -> ifelse(v > scene_idx, v - 1, v), values(ctx.scene_to_gl_scene))

    return
end

function insert_robj!(screen, ctx::RenderContext, scene::Scene, robj::RenderObject, plot)
    scene_idx = get(ctx.scene_to_gl_scene, objectid(scene)) do
        error("Failed to insert render object because its scene is not tracked")
    end
    glscene = ctx.scenes[scene_idx]
    push!(glscene.renderobjects, robj)
    initialize_renderobject!(screen, glscene, robj, plot)

    return
end

function delete_robj!(ctx::RenderContext, scene::Scene, robj::RenderObject)
    if !haskey(ctx.scene_to_gl_scene, objectid(scene))
        return
    end

    scene_idx = ctx.scene_to_gl_scene[objectid(scene)]
    filter!(x -> x !== robj, ctx.scenes[scene_idx].renderobjects)
    return
end

function Base.resize!(ctx::RenderContext, w, h)
    resize!(ctx.render_pipeline, w, h)
    foreach(gls -> resize!(gls.render_pipeline, w, h), ctx.scenes)
    return
end

function replace_buffer!(ctx::RenderContext, old, new)
    replace_buffer!(ctx.render_pipeline, old, new)
    for glscene in ctx.scenes
        replace_buffer!(glscene.render_pipeline, old, new)
    end
    return
end
