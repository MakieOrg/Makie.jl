# GLMakie representation of Makie scenes
struct GLScene
    scene::Scene
    obsfuncs::Vector{ObserverFunction} # for cleanup
    renderobjects::Vector{RenderObject} # lowered plots
    render_plan::GLRenderPlan
end

function GLScene(scene, obsfuncs, render_plan)
    return GLScene(scene, obsfuncs, Vector{RenderObject}(), render_plan)
end

function Base.show(io::IO, s::GLScene)
    return print(io, "GLScene(", length(s.renderobjects), " render objects)")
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

    # Frame setup and final presentation on the screen.
    render_plan::GLRenderPlan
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
RenderContext() = RenderContext(Dict{UInt64, Int}(), Vector{GLScene}(), GLRenderPlan())

function destroy!(ctx::RenderContext, preserve = UInt32[])
    destroy!(ctx.render_plan, preserve)
    foreach(glscene -> destroy!(glscene.render_plan, preserve), ctx.scenes)
    return
end

# We don't take care of cleaning up render objects here!
function unsafe_empty!(ctx::RenderContext)
    empty!(ctx.scene_to_gl_scene)
    foreach(unsafe_empty!, ctx.scenes)
    empty!(ctx.scenes)
    return
end

Base.isempty(ctx::RenderContext) = isempty(ctx.scenes)

function track_scene_attributes!(screen, scene)
    return onany(
        (args...) -> screen.requires_update = true,
        scene,
        scene.visible, scene.backgroundcolor, scene.clear,
        scene.frame_transform, scene.clip, scene.alpha,
    )
end

"""
    recreate!(render_context, root_scene)

Empties the render context and refills it according to the given scene tree.
"""
function recreate!(ctx::RenderContext, screen, root::Scene)
    # TODO: Can we do this more cleanly?
    preserve = [tex.id for tex in screen.framebuffer_manager.buffers]
    for glscene in ctx.scenes
        destroy!(glscene.render_plan, preserve)
    end
    unsafe_empty!(ctx)

    Makie.collect_scenes!(ctx, root) do ctx, scene
        # Map scene to its index in the scenes array (1-based)
        idx = length(ctx.scenes) + 1
        ctx.scene_to_gl_scene[objectid(scene)] = idx

        obsfuncs = track_scene_attributes!(screen, scene)

        render_plan = GLRenderPlan(screen, scene.render_graph)
        gl_scene = GLScene(scene, obsfuncs, render_plan)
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

    # Building the plan validates the scene's render graph and can fail. It comes
    # before any change to the tracking, so that a failed insertion leaves `ctx`
    # as it was.
    render_plan = GLRenderPlan(screen, scene.render_graph)

    obsfuncs = track_scene_attributes!(screen, scene)

    # Find index of previous GLScene
    prev_idx = ctx.scene_to_gl_scene[objectid(previous)]

    # Update all scene-to-GLScene indices that are after the insertion point
    map!(v -> ifelse(v > prev_idx, v + 1, v), values(ctx.scene_to_gl_scene))

    # Create new GLScene and insert after previous
    new_gl_scene = GLScene(scene, obsfuncs, render_plan)
    insert!(ctx.scenes, prev_idx + 1, new_gl_scene)
    ctx.scene_to_gl_scene[objectid(scene)] = prev_idx + 1

    screen.requires_update = true

    return
end

function delete_scene!(screen, ctx::RenderContext, scene::Scene)
    if !haskey(ctx.scene_to_gl_scene, objectid(scene))
        # @warn "delete_scene! called on untracked scene"
        return
    end

    scene_idx = ctx.scene_to_gl_scene[objectid(scene)]

    # Disconnect scene and free its render plan
    foreach(off, ctx.scenes[scene_idx].obsfuncs)
    destroy!(ctx.scenes[scene_idx].render_plan, [x.id for x in screen.framebuffer_manager.buffers])

    # Remove the GLScene from the scenes array
    deleteat!(ctx.scenes, scene_idx)
    delete!(ctx.scene_to_gl_scene, objectid(scene))

    # Update all scene-to-GLScene indices that were after this one
    map!(v -> ifelse(v > scene_idx, v - 1, v), values(ctx.scene_to_gl_scene))

    return
end

function insert_robj!(screen, ctx::RenderContext, scene::Scene, robj::RenderObject, plot)
    if !haskey(ctx.scene_to_gl_scene, objectid(scene))
        @error "Failed to insert robj because parent scene is missing"
    end

    scene_idx = ctx.scene_to_gl_scene[objectid(scene)]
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
    resize!(ctx.render_plan, w, h)
    foreach(gls -> resize!(gls.render_plan, w, h), ctx.scenes)
    return
end

function replace_buffer!(ctx::RenderContext, old, new)
    replace_buffer!(ctx.render_plan, old, new)
    for glscene in ctx.scenes
        replace_buffer!(glscene.render_plan, old, new)
    end
    return
end
